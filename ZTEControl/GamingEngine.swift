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
        case idle, ping, speedtest, fetchingRelays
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
        guard busy, activity == .ping || activity == .speedtest,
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
            for sequence in 0..<GamingCatalog.sampleCount {
                guard self.generation == gen, !token.isCancelled else { return }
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
                }
                guard self.generation == gen else { return }
                switch result {
                case .reply(let ms): self.samples.append(ms)
                case .timeout: self.samples.append(nil)
                case .cancelled: return
                case .unavailable:
                    self.finishPing(gen, message: method == .icmp
                        ? "لم يتمكن الجهاز من إرسال أو استقبال ICMP لهذه الوجهة، أو حُجبت لأن عنوانها غير عام. لم تُحفظ النتيجة."
                        : "الوجهة غير متاحة بهذه الطريقة. لم تُحسب كفقد ولم تُحفظ النتيجة.")
                    return
                }
                if sequence + 1 < GamingCatalog.sampleCount {
                    try? await Task.sleep(for: .milliseconds(GamingCatalog.sampleIntervalMS))
                }
            }
            guard self.generation == gen, let router = self.router else { return }
            guard router.epoch == epoch, router.ready,
                  self.capturedContext == router.currentGameContext else {
                self.finishPing(gen, message: "تعذّر تأكيد الحالة النهائية. لم تُحفظ النتيجة.")
                return
            }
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

                self.speedPhase = "قياس زمن الاستجابة…"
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

                self.speedPhase = "قياس التحميل…"
                var download: Double?
                for (index, size) in CloudflareSpeed.downloadSizes.enumerated() {
                    try self.checkSpeed(gen)
                    guard let url = CloudflareSpeed.downloadURL(bytes: size) else { continue }
                    let start = DispatchTime.now().uptimeNanoseconds
                    let (data, response) = try await session.data(from: url)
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
                let record = SpeedRecord(source: CloudflareSpeed.sourceLabel, colo: colo,
                                         downloadMbps: download, uploadMbps: upload,
                                         latencyMS: latency.median, jitterMS: latency.jitter,
                                         context: self.capturedContext)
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
