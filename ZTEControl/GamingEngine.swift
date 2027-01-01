import Foundation
import Combine

/// Gaming Ping / Servers / Speedtest engine. Separate from RouterStore
/// so the router write paths stay untouched; it borrows only the
/// readiness gate, the radio context and the shared game history.
/// One activity at a time: a speed test saturates the link and would
/// corrupt any concurrent ping, and vice versa.
@MainActor
final class GamingStore: ObservableObject {
    enum Activity: Equatable {
        case idle, ping, speedtest, fetchingRelays, discovery
    }

    @Published private(set) var activity: Activity = .idle
    @Published private(set) var samples: [Double?] = []
    @Published private(set) var currentTarget: GamingTarget?
    @Published private(set) var currentMethod: ProbeKind = .icmp
    @Published private(set) var message = ""
    @Published private(set) var relays: [GamingGame: [ValveRelay]] = [:]
    @Published private(set) var relayMessage = ""
    @Published private(set) var speedPhase = ""
    @Published private(set) var speedProgress: Double = 0
    @Published private(set) var lastSpeed: SpeedRecord?
    @Published private(set) var speedRecords: [SpeedRecord] = []
    @Published private(set) var discoveryResults: [DiscoveryResult] = []
    @Published private(set) var discoveryProgress = ""
    /// System-resolver DNS resolution time of the current target;
    /// nil with a note when the target is an IP literal.
    @Published private(set) var dnsResolutionMS: Double?
    @Published private(set) var dnsNote = ""
    @Published private(set) var diagnosisLines: [String] = []
    @Published private(set) var radioLines: [String] = []

    private weak var router: RouterStore?
    private var task: Task<Void, Never>?
    private var token: ProbeCancellation?
    private var generation = 0
    private var capturedContext: GameContext?
    private var speedSession: URLSession?
    private var boundRouterID: UUID?

    var busy: Bool { activity != .idle }
    var summary: ProbeSummary { ProbeSummary(samples: samples) }

    func bind(_ router: RouterStore) {
        guard self.router !== router else { loadSpeedRecords(router); return }
        self.router = router
        router.gamingStop = { [weak self] in self?.stop(reason: "توقف القياس.") }
        router.gamingContextCheck = { [weak self] in self?.checkContext() }
        loadSpeedRecords(router)
    }

    private func checkContext() {
        guard busy, activity == .ping || activity == .speedtest || activity == .discovery,
              let router, capturedContext != router.currentGameContext else { return }
        stop(reason: "تغيّر الوضع أو الحامل أثناء القياس. لم تُحفظ النتيجة.")
    }

    func stop(reason: String = "أُوقف القياس.") {
        guard busy else { return }
        generation += 1
        token?.cancel()
        token = nil
        task?.cancel()
        task = nil
        speedSession?.invalidateAndCancel()
        speedSession = nil
        activity = .idle
        speedPhase = ""
        speedProgress = 0
        router?.gamingBusy = false
        if !reason.isEmpty { message = reason }
    }

    // MARK: - Valve relays (live)

    func fetchRelays(for game: GamingGame) {
        guard let appID = game.steamAppID, let url = ValveSDRConfig.url(appID: appID),
              activity == .idle else { return }
        activity = .fetchingRelays
        relayMessage = "جارٍ جلب عناوين Valve Relay حيًا…"
        generation += 1
        let gen = generation
        task = Task { [weak self] in
            let data = try? await Self.publicGET(url)
            guard let self, self.generation == gen else { return }
            self.activity = .idle
            self.task = nil
            let found = data.map(ValveSDRConfig.relays(from:)) ?? []
            if found.isEmpty {
                self.relayMessage = "تعذّر جلب عناوين Relay الآن؛ يبقى تقدير المنطقة متاحًا."
            } else {
                self.relays[game] = found
                self.relayMessage = "حُدّثت عناوين Relay من GetSDRConfig."
            }
        }
    }

    /// Public HTTPS GET on a throwaway session: no router cookies, no
    /// credentials, Wi-Fi only (cellular access disabled).
    private static func publicGET(_ url: URL) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    // MARK: - Ping measurement (30 samples)

    func runPing(target: GamingTarget, method: ProbeKind, label: String) {
        guard let router, router.ready, !router.probing, !busy,
              target.methods.contains(method) else {
            if !busy { message = "يلزم اتصال مؤكد بالراوتر وقراءة حديثة قبل القياس." }
            return
        }
        #if os(macOS)
        message = "القياس الحي على iPhone فقط."
        return
        #else
        capturedContext = router.currentGameContext
        samples = []
        currentTarget = target
        currentMethod = method
        message = ""
        dnsResolutionMS = nil
        dnsNote = ""
        diagnosisLines = []
        radioLines = GamingDiagnosis.snapshotLines(cells: MeasuredCell.current(router.fields))
        activity = .ping
        router.gamingBusy = true
        generation += 1
        let gen = generation
        let epoch = router.epoch
        let token = ProbeCancellation()
        self.token = token
        task = Task { [weak self] in
            let interface = method == .icmp ? await NetworkProbe.wifiInterface() : nil
            guard let self, self.generation == gen else { return }
            if method == .icmp && interface == nil {
                self.finishPing(gen, message: "لم تتوفر واجهة Wi-Fi لإرسال ICMP.")
                return
            }
            await self.measureDNS(target: target, gen: gen)
            guard self.generation == gen, !token.isCancelled else { return }
            let outcome = await self.measure(target: target, method: method,
                                             count: GamingCatalog.sampleCount,
                                             interface: interface, token: token, gen: gen)
            guard self.generation == gen else { return }
            switch outcome {
            case .cancelled: return
            case .unavailable:
                self.finishPing(gen, message: method == .icmp
                    ? "لم يتمكن الجهاز من إرسال أو استقبال ICMP لهذه الوجهة، أو حُجبت لأن عنوانها غير عام. لم تُحفظ النتيجة."
                    : "الوجهة غير متاحة بهذه الطريقة. لم تُحسب كفقد ولم تُحفظ النتيجة.")
                return
            case .samples(let collected):
                self.samples = collected
            }
            guard self.generation == gen, let router = self.router else { return }
            guard router.epoch == epoch, router.ready,
                  self.capturedContext == router.currentGameContext else {
                self.finishPing(gen, message: "تعذّر تأكيد الحالة النهائية. لم تُحفظ النتيجة.")
                return
            }
            self.radioLines = GamingDiagnosis.snapshotLines(cells: MeasuredCell.current(router.fields))
            self.diagnosisLines = GamingDiagnosis.lines(
                summary: self.summary, cells: MeasuredCell.current(router.fields))
            router.saveGame(GameRecord(target: target, kind: method,
                                       context: self.capturedContext,
                                       label: label, samples: self.samples))
            let done = self.samples.compactMap { $0 }.isEmpty
                ? "لم تصل أي ردود؛ قد يحجب المشغل أو الوجهة هذا النوع من القياس."
                : "اكتمل القياس وحُفظ في السجل."
            self.finishPing(gen, message: done)
        }
        #endif
    }

    private func finishPing(_ gen: Int, message: String) {
        guard generation == gen else { return }
        activity = .idle
        task = nil
        token = nil
        router?.gamingBusy = false
        self.message = message
    }

    private enum MeasureOutcome {
        case samples([Double?]), unavailable, cancelled
    }

    /// Shared sample loop for single-target ping and discovery.
    /// `unavailable` aborts without counting as loss; timeouts are
    /// nil samples. Beacon spacing respects the GameLift rate limit.
    private func measure(target: GamingTarget, method: ProbeKind, count: Int,
                         interface: UInt32?, token: ProbeCancellation,
                         gen: Int) async -> MeasureOutcome {
        var collected: [Double?] = []
        for sequence in 0..<count {
            guard generation == gen, !token.isCancelled else { return .cancelled }
            let result: EchoResult
            switch method {
            case .icmp:
                result = await NetworkProbe.echo(host: target.host, interface: interface ?? 0,
                                                 sequence: UInt16(sequence), token: token)
            case .tcp:
                result = await NetworkProbe.sampleTCP(host: target.host,
                                                      port: target.port ?? 443, token: token)
            case .udpDNS:
                result = await NetworkProbe.sampleDNS(host: target.host, token: token)
            case .udpBeacon:
                guard let beacon = target.beacon, let port = target.port else { return .unavailable }
                result = await NetworkProbe.sampleBeacon(host: target.host, port: port,
                                                         beacon: beacon, token: token)
            }
            guard generation == gen else { return .cancelled }
            switch result {
            case .reply(let ms): collected.append(ms)
            case .timeout: collected.append(nil)
            case .cancelled: return .cancelled
            case .unavailable: return .unavailable
            }
            if activity == .ping { samples = collected }
            if sequence + 1 < count {
                let interval = method == .udpBeacon
                    ? GamingCatalog.beaconIntervalMS : GamingCatalog.sampleIntervalMS
                try? await Task.sleep(for: .milliseconds(interval))
            }
        }
        return .samples(collected)
    }

    private func measureDNS(target: GamingTarget, gen: Int) async {
        if PublicIPv4.isPublic(target.host) {
            dnsResolutionMS = nil
            dnsNote = "الوجهة عنوان IP مباشر؛ لا حل DNS."
            return
        }
        let resolved = await NetworkProbe.resolveTimed(target.host)
        guard generation == gen else { return }
        dnsResolutionMS = resolved?.ms
        dnsNote = resolved == nil
            ? "تعذّر حل اسم المضيف إلى عنوان IPv4 عام."
            : "زمن حل DNS عبر محلّل النظام (قد يجيب من الذاكرة المؤقتة)."
    }

    // MARK: - Unified game-server discovery

    /// Probes every documented destination of the ten games
    /// sequentially (10 samples each), ranks by loss/median/jitter,
    /// and states explicitly which games have no trustworthy
    /// destination. Region estimates are never ranked as servers.
    /// Results stay in memory; they do not flood the saved history.
    func runDiscovery() {
        guard let router, router.ready, !router.probing, !busy else {
            if !busy { message = "يلزم اتصال مؤكد بالراوتر وقراءة حديثة قبل الاكتشاف." }
            return
        }
        #if os(macOS)
        message = "القياس الحي على iPhone فقط."
        return
        #else
        capturedContext = router.currentGameContext
        discoveryResults = []
        discoveryProgress = "جارٍ جلب عناوين CS2 Relay حيًا…"
        message = ""
        diagnosisLines = []
        radioLines = GamingDiagnosis.snapshotLines(cells: MeasuredCell.current(router.fields))
        activity = .discovery
        router.gamingBusy = true
        generation += 1
        let gen = generation
        let epoch = router.epoch
        let token = ProbeCancellation()
        self.token = token
        task = Task { [weak self] in
            guard let self else { return }
            if let url = ValveSDRConfig.url(appID: 730),
               let data = try? await Self.publicGET(url) {
                let found = ValveSDRConfig.relays(from: data)
                if !found.isEmpty { self.relays[.cs2] = found }
            }
            guard self.generation == gen, !token.isCancelled else { return }
            let interface = await NetworkProbe.wifiInterface()
            guard self.generation == gen else { return }
            var results: [DiscoveryResult] = []
            for game in GamingGame.allCases {
                guard self.generation == gen, !token.isCancelled else { return }
                let targets: [GamingTarget]
                if game == .cs2 {
                    targets = (self.relays[.cs2] ?? []).map { $0.target(game: .cs2) }
                } else if GamingCatalog.hasDocumentedDestination(game) {
                    targets = GamingCatalog.targets(for: game)
                } else {
                    targets = []
                }
                if targets.isEmpty {
                    results.append(DiscoveryResult(
                        id: "none-\(game.rawValue)", gameTitle: game.title,
                        targetTitle: game.title, kindLabel: "لا وجهة موثوقة",
                        methodLabel: "—", samples: [],
                        note: game == .cs2
                            ? "تعذّر جلب عناوين Relay حيًا الآن؛ لا تُخترع عناوين."
                            : "لا وجهة موثوقة منشورة لهذه اللعبة؛ لم تُقَس ولم تُرتَّب كسيرفر."))
                    self.discoveryResults = GamingRanking.ranked(results)
                    continue
                }
                for target in targets {
                    guard self.generation == gen, !token.isCancelled else { return }
                    let method = target.methods[0]
                    self.discoveryProgress =
                        "قياس \(target.title) — \(GamingCatalog.discoverySampleCount) عينات…"
                    self.currentTarget = target
                    self.currentMethod = method
                    if method == .icmp && interface == nil {
                        results.append(DiscoveryResult(
                            id: target.id, gameTitle: game.title, targetTitle: target.title,
                            kindLabel: target.kind.label, methodLabel: method.rawValue,
                            samples: [], note: "لم تتوفر واجهة Wi-Fi لإرسال ICMP.",
                            unavailable: true))
                        continue
                    }
                    let outcome = await self.measure(
                        target: target, method: method,
                        count: GamingCatalog.discoverySampleCount,
                        interface: interface, token: token, gen: gen)
                    guard self.generation == gen else { return }
                    switch outcome {
                    case .cancelled: return
                    case .unavailable:
                        results.append(DiscoveryResult(
                            id: target.id, gameTitle: game.title, targetTitle: target.title,
                            kindLabel: target.kind.label, methodLabel: method.rawValue,
                            samples: [],
                            note: "الوجهة غير متاحة بهذه الطريقة الآن؛ لم تُحسب كفقد.",
                            unavailable: true))
                    case .samples(let collected):
                        results.append(DiscoveryResult(
                            id: target.id, gameTitle: game.title, targetTitle: target.title,
                            kindLabel: target.kind.label, methodLabel: method.rawValue,
                            samples: collected, note: target.sourceName ?? ""))
                    }
                    self.discoveryResults = GamingRanking.ranked(results)
                }
            }
            guard self.generation == gen, let router = self.router else { return }
            guard router.epoch == epoch, router.ready,
                  self.capturedContext == router.currentGameContext else {
                self.finishDiscovery(gen, message: "تغيّر سياق الراديو أثناء الاكتشاف؛ النتائج المعروضة غير مؤكدة السياق.")
                return
            }
            self.radioLines = GamingDiagnosis.snapshotLines(cells: MeasuredCell.current(router.fields))
            if let best = self.discoveryResults.first(where: { $0.summary.received > 0 }) {
                self.diagnosisLines = GamingDiagnosis.lines(
                    summary: best.summary, cells: MeasuredCell.current(router.fields))
            }
            self.finishDiscovery(gen, message: "اكتمل اكتشاف سيرفرات الألعاب ورُتّبت النتائج حسب فقد الحزم ثم الوسيط ثم التذبذب.")
        }
        #endif
    }

    private func finishDiscovery(_ gen: Int, message: String) {
        guard generation == gen else { return }
        activity = .idle
        task = nil
        token = nil
        discoveryProgress = ""
        router?.gamingBusy = false
        self.message = message
    }

    // MARK: - Cloudflare speed test

    private var speedKey: String? {
        boundRouterID.map { "speedtest.v1." + $0.uuidString }
    }

    private func loadSpeedRecords(_ router: RouterStore) {
        let id = router.connected?.id
        guard id != boundRouterID else { return }
        boundRouterID = id
        speedRecords = []
        lastSpeed = nil
        guard let speedKey, let data = UserDefaults.standard.data(forKey: speedKey),
              let saved = try? JSONDecoder().decode([SpeedRecord].self, from: data) else { return }
        speedRecords = Array(saved.prefix(50))
        lastSpeed = speedRecords.first
    }

    func clearSpeedRecords() {
        speedRecords = []
        lastSpeed = nil
        if let speedKey { UserDefaults.standard.removeObject(forKey: speedKey) }
    }

    /// Sequential Cloudflare measurement: trace (actual PoP), HTTP
    /// latency, download payloads, upload payloads. One throwaway
    /// Wi-Fi-only session, no router state, cancellable throughout.
    func runSpeedtest() {
        guard let router, router.ready, !router.probing, !busy else {
            if !busy { message = "يلزم اتصال مؤكد بالراوتر وقراءة حديثة قبل قياس السرعة." }
            return
        }
        loadSpeedRecords(router)
        capturedContext = router.currentGameContext
        message = ""
        activity = .speedtest
        router.gamingBusy = true
        generation += 1
        let gen = generation
        let epoch = router.epoch
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: config)
        speedSession = session
        task = Task { [weak self] in
            guard let self else { return }
            do {
                self.speedPhase = "تحديد أقرب نقطة Cloudflare…"
                self.speedProgress = 0.05
                var colo: String?
                if let traceURL = CloudflareSpeed.traceURL,
                   let (data, _) = try? await session.data(from: traceURL) {
                    colo = CloudflareSpeed.colo(fromTrace: String(decoding: data, as: UTF8.self))
                }
                try self.checkSpeed(gen)

                self.speedPhase = "قياس زمن الاستجابة الخامل Idle…"
                var latencies: [Double?] = []
                for _ in 0..<10 {
                    try self.checkSpeed(gen)
                    guard let url = CloudflareSpeed.downloadURL(bytes: 0) else { break }
                    let start = DispatchTime.now().uptimeNanoseconds
                    _ = try await session.data(from: url)
                    latencies.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                }
                let latency = ProbeSummary(samples: latencies)
                self.speedProgress = 0.2

                self.speedPhase = "قياس التحميل وزمن الاستجابة تحت الحمل Loaded…"
                var download: Double?
                var loadedLatencies: [Double?] = []
                for (index, size) in CloudflareSpeed.downloadSizes.enumerated() {
                    try self.checkSpeed(gen)
                    guard let url = CloudflareSpeed.downloadURL(bytes: size) else { continue }
                    let start = DispatchTime.now().uptimeNanoseconds
                    let data: Data
                    let response: URLResponse
                    if size == CloudflareSpeed.downloadSizes.max() {
                        // Loaded latency: probe HTTP round-trips while
                        // the largest payload is genuinely in flight,
                        // stopping as soon as it completes. On a very
                        // fast link few samples fit; the count is
                        // stored and shown so the number is not
                        // overstated.
                        let done = CompletionFlag()
                        let downloadTask = Task { () throws -> (Data, URLResponse) in
                            defer { done.set() }
                            return try await session.data(from: url)
                        }
                        while !done.isSet && loadedLatencies.count < 10 {
                            try self.checkSpeed(gen)
                            guard let probeURL = CloudflareSpeed.downloadURL(bytes: 0) else { break }
                            let probeStart = DispatchTime.now().uptimeNanoseconds
                            if (try? await session.data(from: probeURL)) != nil {
                                loadedLatencies.append(
                                    Double(DispatchTime.now().uptimeNanoseconds - probeStart) / 1_000_000)
                            } else {
                                loadedLatencies.append(nil)
                            }
                        }
                        (data, response) = try await downloadTask.value
                    } else {
                        (data, response) = try await session.data(from: url)
                    }
                    let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
                    guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else {
                        throw URLError(.badServerResponse)
                    }
                    if let rate = CloudflareSpeed.mbps(bytes: data.count, seconds: seconds) {
                        download = max(download ?? 0, rate)
                    }
                    self.speedProgress = 0.2 + 0.4 * Double(index + 1) / Double(CloudflareSpeed.downloadSizes.count)
                }

                self.speedPhase = "قياس الرفع…"
                var upload: Double?
                for (index, size) in CloudflareSpeed.uploadSizes.enumerated() {
                    try self.checkSpeed(gen)
                    guard let url = CloudflareSpeed.uploadURL else { continue }
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                    let start = DispatchTime.now().uptimeNanoseconds
                    let (_, response) = try await session.upload(for: request, from: Data(count: size))
                    let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                        throw URLError(.badServerResponse)
                    }
                    if let rate = CloudflareSpeed.mbps(bytes: size, seconds: seconds) {
                        upload = max(upload ?? 0, rate)
                    }
                    self.speedProgress = 0.6 + 0.4 * Double(index + 1) / Double(CloudflareSpeed.uploadSizes.count)
                }

                guard self.generation == gen, let router = self.router,
                      router.epoch == epoch, router.ready,
                      self.capturedContext == router.currentGameContext else {
                    self.finishSpeed(gen, message: "تعذّر تأكيد الحالة النهائية. لم تُحفظ النتيجة.")
                    return
                }
                let loaded = ProbeSummary(samples: loadedLatencies)
                self.radioLines = GamingDiagnosis.snapshotLines(cells: MeasuredCell.current(router.fields))
                self.diagnosisLines = GamingDiagnosis.lines(
                    summary: loaded.received > 0 ? loaded : latency,
                    cells: MeasuredCell.current(router.fields))
                if let idle = latency.median, let underLoad = loaded.median {
                    self.diagnosisLines.insert(
                        "فرق الحمل Bufferbloat: Loaded أعلى من Idle بـ\(Int((underLoad - idle).rounded()))ms تقريبًا (\(loaded.received) عينات تحت الحمل).",
                        at: 0)
                }
                let record = SpeedRecord(source: CloudflareSpeed.sourceLabel, colo: colo,
                                         downloadMbps: download, uploadMbps: upload,
                                         latencyMS: latency.median, jitterMS: latency.jitter,
                                         context: self.capturedContext,
                                         idleLatencyMS: latency.median, idleJitterMS: latency.jitter,
                                         loadedLatencyMS: loaded.median, loadedJitterMS: loaded.jitter,
                                         loadedSampleCount: loaded.received)
                self.lastSpeed = record
                self.speedRecords = Array(([record] + self.speedRecords).prefix(50))
                if let key = self.speedKey,
                   let data = try? JSONEncoder().encode(self.speedRecords) {
                    UserDefaults.standard.set(data, forKey: key)
                }
                self.finishSpeed(gen, message: "اكتمل قياس السرعة عبر Cloudflare وحُفظ في السجل.")
            } catch is CancellationError {
                // stop() already reset the state.
            } catch {
                guard self.generation == gen else { return }
                self.finishSpeed(gen, message: "تعذّر إكمال قياس السرعة عبر Cloudflare. تحقق من الإنترنت عبر الراوتر ثم أعد المحاولة.")
            }
        }
    }

    private func checkSpeed(_ gen: Int) throws {
        if generation != gen || Task.isCancelled { throw CancellationError() }
    }

    private func finishSpeed(_ gen: Int, message: String) {
        guard generation == gen else { return }
        activity = .idle
        task = nil
        speedPhase = ""
        speedProgress = 0
        speedSession?.finishTasksAndInvalidate()
        speedSession = nil
        router?.gamingBusy = false
        self.message = message
    }
}


/// Lock-guarded completion flag for the loaded-latency probe loop.
private final class CompletionFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}
