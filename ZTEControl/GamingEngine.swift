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
        var label: String {
            switch self {
            case .idle: return "لا قياس جارٍ"
            case .ping: return "قياس بنق جارٍ الآن"
            case .speedtest: return "قياس سرعة جارٍ الآن"
            case .fetchingRelays: return "جارٍ جلب عناوين الوسيط"
            case .discovery: return "اكتشاف سيرفرات جارٍ الآن"
            }
        }
    }
    /// Which screen a result/message/diagnosis belongs to, so a
    /// Servers measurement never surfaces as Ping statistics (or
    /// the reverse) just because the store is shared.
    enum Origin: Equatable { case ping, servers, speed, discovery }
    enum MessageKind: Equatable { case success, info, warning }

    @Published private(set) var activity: Activity = .idle
    @Published private(set) var samples: [Double?] = []
    @Published private(set) var currentTarget: GamingTarget?
    @Published private(set) var currentMethod: ProbeKind = .icmp
    @Published private(set) var message = ""
    @Published private(set) var messageKind: MessageKind = .info
    @Published private(set) var messageOrigin: Origin = .ping
    @Published private(set) var resultOrigin: Origin = .ping
    /// Snapshot of what the displayed samples measured; discovery
    /// reuses currentTarget while scanning and must not relabel
    /// an earlier ping result.
    @Published private(set) var resultTarget: GamingTarget?
    @Published private(set) var resultMethod: ProbeKind = .icmp
    @Published private(set) var diagnosisOrigin: Origin = .ping
    @Published private(set) var relays: [GamingGame: [ValveRelay]] = [:]
    @Published private(set) var relayMessage = ""
    @Published private(set) var relayMessageKind: MessageKind = .info
    @Published private(set) var speedPhase = ""
    @Published private(set) var speedProgress: Double = 0
    @Published private(set) var lastSpeed: SpeedRecord?
    @Published private(set) var speedRecords: [SpeedRecord] = []
    @Published private(set) var discoveryResults: [DiscoveryResult] = []
    @Published private(set) var discoveryProgress = ""
    @Published private(set) var discoveryCompleted = false
    /// True when the last scan stopped at its time budget or lost
    /// its context: results are partial and carry no best badge.
    @Published private(set) var discoveryPartial = false
    @Published private(set) var discoveryDoneCount = 0
    @Published private(set) var discoveryTotalCount = 0
    @Published private(set) var discoveryLiveSamples: [Double?] = []
    @Published private(set) var discoveryLiveTitle = ""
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
    private var capturedEpoch: Int?
    private var capturedRouterID: UUID?
    private var contextWatch: Task<Void, Never>?
    private var relayFetchedAt: [GamingGame: Date] = [:]
    private var relayFailedAt: [GamingGame: Date] = [:]
    private var contextMismatchSince: Date?
    private var discoveryScanCount = 0

    var busy: Bool { activity != .idle }
    var summary: ProbeSummary { ProbeSummary(samples: samples) }
    /// Badge-worthy discovery row, nil until the scan completes
    /// with at least one destination that actually replied.
    var discoveryBestID: String? {
        GamingRanking.bestID(discoveryResults, completed: discoveryCompleted)
    }
    private func setMessage(_ text: String, _ kind: MessageKind, _ origin: Origin) {
        message = text; messageKind = kind; messageOrigin = origin
    }

    func bind(_ router: RouterStore) {
        let newID = router.connected?.id
        if let boundRouterID, boundRouterID != newID {
            // Router identity changed: a running measurement stops,
            // and transient results from the old router (relays,
            // discovery, samples, diagnosis) must not present as
            // the new router's. The stop reason itself must survive
            // the clear, or the measurement vanishes unexplained.
            let wasBusy = busy
            if wasBusy { stop(reason: "تغيّر الراوتر أثناء القياس. لم تُحفظ النتيجة.") }
            clearTransient(preservingMessage: wasBusy)
        }
        if self.router !== router {
            if busy { stop(reason: "تغيّر الراوتر أثناء القياس. لم تُحفظ النتيجة.") }
            self.router = router
            router.gamingStop = { [weak self] in self?.stop(reason: "توقف القياس.") }
            router.gamingContextCheck = { [weak self] in self?.checkContext() }
        }
        loadSpeedRecords(router)
    }

    private func clearTransient(preservingMessage: Bool = false) {
        relays = [:]
        relayFetchedAt = [:]
        relayFailedAt = [:]
        if !preservingMessage { relayMessage = "" }
        samples = []
        currentTarget = nil
        resultTarget = nil
        discoveryResults = []
        discoveryCompleted = false
        discoveryPartial = false
        discoveryProgress = ""
        discoveryLiveSamples = []
        discoveryLiveTitle = ""
        diagnosisLines = []
        radioLines = []
        dnsResolutionMS = nil
        dnsNote = ""
        if !preservingMessage { message = "" }
    }

    /// Context guard, checked on every telemetry publish AND on a
    /// two-second watch while measuring, so a stalled telemetry
    /// pulse (polling failure, disconnect) cannot let a long
    /// measurement run to completion against a dead context.
    private func checkContext() {
        guard busy, activity == .ping || activity == .speedtest || activity == .discovery,
              let router else { return }
        // Identity/epoch changes are hard stops. A secondary-CA
        // change is not a material context change at all, and a
        // transient unreadable poll or a brief not-ready blip must
        // not cancel a long measurement: soft mismatches stop the
        // measurement only when they persist.
        if capturedRouterID != router.connected?.id
            || capturedEpoch != router.epoch {
            stop(reason: "تغيّر الوضع أو الحامل أو انقطعت قراءة الراوتر أثناء القياس. لم تُحفظ النتيجة.")
            return
        }
        let contextOK = router.currentGameContext.map {
            capturedContext?.materiallyMatches($0) ?? true
        } ?? (capturedContext == nil)
        if router.ready && contextOK {
            contextMismatchSince = nil
            return
        }
        let now = Date()
        if let since = contextMismatchSince {
            if now.timeIntervalSince(since) >= 6 {
                stop(reason: "تغيّر الوضع أو الحامل أو انقطعت قراءة الراوتر أثناء القياس. لم تُحفظ النتيجة.")
            }
        } else {
            contextMismatchSince = now
        }
    }

    private func captureContext(_ router: RouterStore) {
        contextMismatchSince = nil
        capturedContext = router.currentGameContext
        capturedEpoch = router.epoch
        capturedRouterID = router.connected?.id
        contextWatch?.cancel()
        contextWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, self.busy else { return }
                self.checkContext()
            }
        }
    }

    private func endContextWatch() {
        contextWatch?.cancel()
        contextWatch = nil
        capturedEpoch = nil
        capturedRouterID = nil
    }

    func stop(reason: String = "أُوقف القياس.") {
        guard busy else { return }
        let origin: Origin = activity == .speedtest ? .speed
            : activity == .discovery ? .discovery : resultOrigin
        let wasFetchingRelays = activity == .fetchingRelays
        let wasDiscovery = activity == .discovery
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
        endContextWatch()
        if wasDiscovery {
            discoveryPartial = true
            discoveryCompleted = false
        }
        // Stopping an unrelated activity must not erase a completed
        // discovery's result or its best badge.
        if wasFetchingRelays {
            relayMessage = "أُوقف جلب عناوين الوسيط."
            relayMessageKind = .warning
        }
        if !reason.isEmpty { setMessage(reason, .warning, origin) }
    }

    // MARK: - Valve relays (live)

    func fetchRelays(for game: GamingGame) {
        guard let appID = game.steamAppID, let url = ValveSDRConfig.url(appID: appID),
              let router, router.ready, !router.probing, activity == .idle else {
            if activity == .idle {
                relayMessage = router?.ready == true
                    ? "انتظر انتهاء القياس الجاري قبل جلب عناوين الوسيط."
                    : "يلزم اتصال مؤكد بالراوتر وقراءة حديثة قبل جلب عناوين الوسيط."
                relayMessageKind = .warning
            }
            return
        }
        // Reuse a fresh fetch and back off after a failure instead
        // of hitting Valve on every visit or repeated tap.
        if let cached = relays[game], !cached.isEmpty,
           ValveFetchPolicy.isFresh(lastSuccess: relayFetchedAt[game], now: Date()) {
            relayMessage = "عناوين الوسيط محدّثة قبل أقل من خمس دقائق (" + ArabicCount.addresses(cached.count) + ")؛ لم يُعَد الجلب."
            relayMessageKind = .success
            return
        }
        if ValveFetchPolicy.isBackingOff(lastFailure: relayFailedAt[game], now: Date()) {
            relayMessage = "تعذّر الجلب قبل قليل؛ انتظر نحو دقيقة قبل إعادة المحاولة حتى لا تُرهَق خدمة Valve."
            relayMessageKind = .warning
            return
        }
        activity = .fetchingRelays
        // Reserve the link exactly like a measurement, so the
        // legacy probe cannot start beside the fetch.
        router.gamingBusy = true
        relayMessage = "جارٍ جلب عناوين وسيط Valve حيًا…"
        relayMessageKind = .info
        generation += 1
        let gen = generation
        task = Task { [weak self] in
            let data = try? await Self.publicGET(url)
            guard let self, self.generation == gen else { return }
            self.activity = .idle
            self.task = nil
            self.router?.gamingBusy = false
            let found = data.map(ValveSDRConfig.relays(from:)) ?? []
            if found.isEmpty {
                self.relays[game] = nil
                self.relayFailedAt[game] = Date()
                self.relayMessage = "تعذّر جلب عناوين الوسيط الآن؛ لا تُعرض عناوين مخترعة ولا تقدير منطقة بدلًا منها."
                self.relayMessageKind = .warning
            } else {
                self.relays[game] = found
                self.relayFetchedAt[game] = Date()
                self.relayFailedAt[game] = nil
                self.relayMessage = "حُدّثت عناوين الوسيط حيًا (" + ArabicCount.addresses(found.count) + ")."
                self.relayMessageKind = .success
            }
        }
    }

    /// Public HTTPS GET on a throwaway session: no router cookies, no
    /// credentials, Wi-Fi only (cellular access disabled).
    private static func publicGET(_ url: URL,
                                  timeoutSeconds: TimeInterval = 10) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = max(1, timeoutSeconds)
        // Total resource deadline too: the request timeout alone is
        // an idle gap, so a slow-drip reply could outlive the budget.
        config.timeoutIntervalForResource = max(1, timeoutSeconds)
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count <= 2_000_000 else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    // MARK: - Ping measurement (30 samples)

    func runPing(target: GamingTarget, method: ProbeKind, label: String,
                 origin: Origin = .ping) {
        guard let router, router.ready, !router.probing, !busy,
              target.methods.contains(method) else {
            if !busy {
                setMessage("يلزم اتصال مؤكد بالراوتر وقراءة حديثة قبل القياس.",
                           .warning, origin)
            }
            return
        }
        #if os(macOS)
        setMessage("القياس الحي على iPhone فقط.", .warning, origin)
        return
        #else
        captureContext(router)
        samples = []
        currentTarget = target
        currentMethod = method
        resultOrigin = origin
        resultTarget = target
        resultMethod = method
        diagnosisOrigin = origin
        setMessage("", .info, origin)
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
            let resolvedIP = await self.measureDNS(target: target, gen: gen, token: token)
            guard self.generation == gen, !token.isCancelled else { return }
            guard let resolvedIP else {
                self.finishPing(gen, message: "تعذّر حل اسم المضيف إلى عنوان IPv4 عام. لم تُحفظ النتيجة.")
                return
            }
            let outcome = await self.measure(target: target, method: method,
                                             count: GamingCatalog.sampleCount,
                                             interface: interface, token: token, gen: gen,
                                             resolvedIP: resolvedIP)
            guard self.generation == gen else { return }
            switch outcome {
            case .cancelled: return
            case .unavailable:
                // Samples collected before the refusal are not a
                // result and must not render as statistics.
                self.samples = []
                self.finishPing(gen, message: method == .icmp
                    ? "لم يتمكن الجهاز من إرسال أو استقبال ICMP لهذه الوجهة، أو حُجبت لأن عنوانها غير عام. لم تُحفظ النتيجة."
                    : "الوجهة غير متاحة بهذه الطريقة. لم تُحسب كفقد ولم تُحفظ النتيجة.")
                return
            case .samples(let collected):
                self.samples = collected
            }
            guard self.generation == gen, let router = self.router else { return }
            guard router.epoch == epoch, router.ready,
                  (router.currentGameContext.map { self.capturedContext?.materiallyMatches($0) ?? true } ?? (self.capturedContext == nil)) else {
                self.finishPing(gen, message: "تعذّر تأكيد الحالة النهائية. لم تُحفظ النتيجة.")
                return
            }
            self.radioLines = GamingDiagnosis.snapshotLines(cells: MeasuredCell.current(router.fields))
            self.diagnosisLines = GamingDiagnosis.lines(
                summary: self.summary, cells: MeasuredCell.current(router.fields))
            let saved = router.saveGame(GameRecord(target: target, kind: method,
                                       context: self.capturedContext,
                                       label: label, samples: self.samples))
            if !saved {
                self.finishPing(gen, message: "اكتمل القياس لكن تعذّر حفظه في سجل هذا الراوتر.")
            } else if self.samples.compactMap({ $0 }).isEmpty {
                self.finishPing(gen, message: "لم تصل أي ردود؛ قد يحجب المشغل أو الوجهة هذا النوع من القياس.",
                                kind: .warning)
            } else {
                self.finishPing(gen, message: "اكتمل القياس وحُفظ في السجل.", kind: .success)
            }
        }
        #endif
    }

    private func finishPing(_ gen: Int, message: String,
                            kind: MessageKind = .warning) {
        guard generation == gen else { return }
        activity = .idle
        task = nil
        token = nil
        endContextWatch()
        router?.gamingBusy = false
        setMessage(message, kind, resultOrigin)
    }

    private enum MeasureOutcome {
        case samples([Double?]), unavailable, cancelled
    }

    /// Shared sample loop for single-target ping and discovery.
    /// `unavailable` aborts without counting as loss; timeouts are
    /// nil samples. Beacon spacing respects the GameLift rate limit.
    /// The hostname is resolved once by the caller and every
    /// sample goes to that public IPv4; re-resolving per sample
    /// would add DNS time to some samples and could rebind.
    private func measure(target: GamingTarget, method: ProbeKind, count: Int,
                         interface: UInt32?, token: ProbeCancellation,
                         gen: Int, resolvedIP: String,
                         deadline: Date? = nil) async -> MeasureOutcome {
        // A sample in flight at the deadline must not overrun the
        // budget by its full timeout: a child token cancels the
        // current probe at the deadline while the parent token
        // stays reserved for the user stopping the whole scan.
        let probeToken: ProbeCancellation
        var deadlineWatch: Task<Void, Never>?
        if let deadline {
            let child = ProbeCancellation()
            token.onCancel { child.cancel() }
            probeToken = child
            deadlineWatch = Task {
                let remaining = deadline.timeIntervalSinceNow
                if remaining > 0 {
                    try? await Task.sleep(for: .seconds(remaining))
                }
                if !Task.isCancelled { child.cancel() }
            }
        } else {
            probeToken = token
        }
        defer { deadlineWatch?.cancel() }
        var collected: [Double?] = []
        for sequence in 0..<count {
            guard generation == gen, !token.isCancelled else { return .cancelled }
            if let deadline, Date() >= deadline { return .cancelled }
            let result: EchoResult
            switch method {
            case .icmp:
                result = await NetworkProbe.echo(host: resolvedIP, interface: interface ?? 0,
                                                 sequence: UInt16(sequence), token: probeToken)
            case .tcp:
                result = await NetworkProbe.sampleTCP(host: resolvedIP,
                                                      port: target.port ?? 443, token: probeToken)
            case .udpDNS:
                result = await NetworkProbe.sampleDNS(host: resolvedIP, token: probeToken)
            case .udpBeacon:
                guard let beacon = target.beacon, let port = target.port else { return .unavailable }
                result = await NetworkProbe.sampleBeacon(host: resolvedIP, port: port,
                                                         beacon: beacon, token: probeToken)
            }
            guard generation == gen else { return .cancelled }
            switch result {
            case .reply(let ms): collected.append(ms)
            case .timeout: collected.append(nil)
            case .cancelled: return .cancelled
            case .unavailable: return .unavailable
            }
            if activity == .ping { samples = collected }
            if activity == .discovery { discoveryLiveSamples = collected }
            if sequence + 1 < count {
                let interval = method == .udpBeacon
                    ? GamingCatalog.beaconIntervalMS : GamingCatalog.sampleIntervalMS
                // Never sleep past the budget deadline.
                var sleepMS = interval
                if let deadline {
                    let remainingMS = Int(deadline.timeIntervalSinceNow * 1000)
                    if remainingMS <= 0 { return .cancelled }
                    sleepMS = min(interval, remainingMS)
                }
                try? await Task.sleep(for: .milliseconds(sleepMS))
            }
        }
        return .samples(collected)
    }

    private func measureDNS(target: GamingTarget, gen: Int,
                            token: ProbeCancellation) async -> String? {
        if PublicIPv4.isPublic(target.host) {
            dnsResolutionMS = nil
            dnsNote = "الوجهة عنوان IP مباشر؛ لا حل DNS."
            return target.host
        }
        let resolved = await NetworkProbe.resolveTimed(target.host, token: token)
        guard generation == gen else { return nil }
        dnsResolutionMS = resolved?.ms
        dnsNote = resolved == nil
            ? "تعذّر حل اسم المضيف إلى عنوان IPv4 عام."
            : "زمن حل DNS عبر محلّل النظام (قد يجيب من الذاكرة المؤقتة)."
        return resolved?.ip
    }

    // MARK: - Unified game-server discovery

    /// Probes every documented destination of the ten games
    /// sequentially (10 samples each), ranks by loss/median/jitter,
    /// and states explicitly which games have no trustworthy
    /// destination. Region estimates are never ranked as servers.
    /// Results stay in memory; they do not flood the saved history.
    func runDiscovery() {
        guard let router, router.ready, !router.probing, !busy else {
            if !busy {
                setMessage("يلزم اتصال مؤكد بالراوتر وقراءة حديثة قبل الاكتشاف.",
                           .warning, .discovery)
            }
            return
        }
        #if os(macOS)
        setMessage("القياس الحي على iPhone فقط.", .warning, .discovery)
        return
        #else
        captureContext(router)
        discoveryResults = []
        discoveryCompleted = false
        discoveryPartial = false
        discoveryDoneCount = 0
        discoveryTotalCount = 0
        discoveryLiveSamples = []
        discoveryLiveTitle = ""
        diagnosisOrigin = .discovery
        discoveryProgress = "جارٍ جلب عناوين وسيط CS2 حيًا…"
        setMessage("", .info, .discovery)
        diagnosisLines = []
        radioLines = GamingDiagnosis.snapshotLines(cells: MeasuredCell.current(router.fields))
        activity = .discovery
        router.gamingBusy = true
        generation += 1
        let gen = generation
        let epoch = router.epoch
        let token = ProbeCancellation()
        self.token = token
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(GamingDiscoveryPlan.budgetSeconds)
        task = Task { [weak self] in
            guard let self else { return }
            // Never measure stale relay addresses: reuse only a
            // fetch inside its TTL, otherwise clear first and fetch
            // again (backing off after a recent failure); a failed
            // fetch leaves CS2 explicitly unavailable. The fetch
            // itself is capped by the remaining scan budget.
            let relaysFresh = ValveFetchPolicy.isFresh(
                lastSuccess: self.relayFetchedAt[.cs2], now: Date())
                && !(self.relays[.cs2]?.isEmpty ?? true)
            if !relaysFresh {
                self.relays[.cs2] = nil
                let remaining = GamingDiscoveryPlan.remainingSeconds(
                    startedAt: startedAt, now: Date())
                if remaining > 0,
                   !ValveFetchPolicy.isBackingOff(
                       lastFailure: self.relayFailedAt[.cs2], now: Date()),
                   let url = ValveSDRConfig.url(appID: 730) {
                    let data = try? await Self.publicGET(
                        url, timeoutSeconds: min(10, remaining))
                    // A user stop / context change during the fetch is
                    // not a network failure: recording it as one
                    // imposed a 60s backoff on the next discovery.
                    if self.generation == gen, !token.isCancelled {
                    let found = data.map(ValveSDRConfig.relays(from:)) ?? []
                    if found.isEmpty {
                        self.relayFailedAt[.cs2] = Date()
                    } else {
                        self.relays[.cs2] = found
                        self.relayFetchedAt[.cs2] = Date()
                        self.relayFailedAt[.cs2] = nil
                    }
                    }
                }
            }
            guard self.generation == gen, !token.isCancelled else { return }
            // Do not spend past the budget waiting for an interface
            // the expired scan will not use.
            let interfaceRemaining = GamingDiscoveryPlan.remainingSeconds(
                startedAt: startedAt, now: Date())
            let interface = interfaceRemaining <= 0
                ? nil : await NetworkProbe.wifiInterface(
                    timeoutSeconds: min(2, interfaceRemaining))
            guard self.generation == gen else { return }
            var results: [DiscoveryResult] = []
            var partial = false
            // Flatten every documented destination, then measure in
            // a per-scan shuffled order: fixed catalog order always
            // gave early destinations the freshest link state and
            // always starved the same late ones at the budget cap.
            var destinations: [(game: GamingGame, target: GamingTarget)] = []
            for game in GamingGame.allCases {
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
                        id: "none-\(game.rawValue)", game: game, gameTitle: game.title,
                        targetTitle: game.title, kindLabel: "لا وجهة موثوقة",
                        methodLabel: "لا قياس", samples: [],
                        note: game == .cs2
                            ? "تعذّر جلب عناوين Relay حيًا الآن؛ لا تُخترع عناوين."
                            : "لا وجهة موثوقة منشورة لهذه اللعبة؛ لم تُقَس ولم تُرتَّب كسيرفر."))
                } else {
                    destinations += targets.map { (game: game, target: $0) }
                }
            }
            self.discoveryResults = GamingRanking.ranked(results)
            self.discoveryTotalCount = destinations.count
            self.discoveryScanCount += 1
            let order = GamingDiscoveryPlan.shuffledIndices(
                count: destinations.count,
                seed: UInt64(self.discoveryScanCount))
            for index in order {
                guard self.generation == gen, !token.isCancelled else { return }
                let game = destinations[index].game
                let target = destinations[index].target
                let method = target.methods[0]
                let remaining = Int(GamingDiscoveryPlan.remainingSeconds(
                    startedAt: startedAt, now: Date()).rounded())
                self.discoveryProgress =
                    "قياس \(target.title) — وجهة \(self.discoveryDoneCount + 1) من \(self.discoveryTotalCount)، " + ArabicCount.samples(GamingCatalog.discoverySampleCount) + "، تبقّى من ميزانية الاكتشاف نحو " + ArabicCount.seconds(remaining) + "…"
                self.discoveryLiveTitle = target.title
                self.discoveryLiveSamples = []
                self.currentTarget = target
                self.currentMethod = method
                // Local functions do not inherit MainActor isolation;
                // without this the mutations below fail to compile.
                @MainActor func appendRow(samples: [Double?], note: String,
                               unavailable: Bool = false, isPartial: Bool = false) {
                    results.append(DiscoveryResult(
                        id: target.id, game: game, gameTitle: game.title,
                        targetTitle: target.title, kindLabel: target.kind.label,
                        methodLabel: method.label, samples: samples, note: note,
                        unavailable: unavailable, method: method, partial: isPartial))
                    self.discoveryDoneCount += 1
                    self.discoveryResults = GamingRanking.ranked(results)
                }
                if GamingDiscoveryPlan.isExpired(startedAt: startedAt, now: Date()) {
                    partial = true
                    appendRow(samples: [],
                              note: "لم تُقَس: انتهت ميزانية زمن الاكتشاف (\(Int(GamingDiscoveryPlan.budgetSeconds)) ثانية). النتائج جزئية.",
                              unavailable: true, isPartial: true)
                    continue
                }
                if method == .icmp && interface == nil {
                    appendRow(samples: [], note: "لم تتوفر واجهة Wi-Fi لإرسال ICMP.",
                              unavailable: true)
                    continue
                }
                // DNS resolution is capped by the remaining budget
                // too; it used to overrun the cap by its full timeout.
                let dnsBudget = min(2, GamingDiscoveryPlan.remainingSeconds(
                    startedAt: startedAt, now: Date()))
                guard let resolved = await NetworkProbe.resolveTimed(
                    target.host, token: token, timeoutSeconds: dnsBudget) else {
                    guard self.generation == gen, !token.isCancelled else { return }
                    if GamingDiscoveryPlan.isExpired(startedAt: startedAt, now: Date()) {
                        partial = true
                        appendRow(samples: [],
                                  note: "توقف القياس عند انتهاء ميزانية زمن الاكتشاف؛ النتائج جزئية.",
                                  unavailable: true, isPartial: true)
                    } else {
                        appendRow(samples: [],
                                  note: "تعذّر حل اسم المضيف إلى عنوان IPv4 عام؛ لم تُحسب كفقد.",
                                  unavailable: true)
                    }
                    continue
                }
                let outcome = await self.measure(
                    target: target, method: method,
                    count: GamingCatalog.discoverySampleCount,
                    interface: interface, token: token, gen: gen,
                    resolvedIP: resolved.ip, deadline: deadline)
                guard self.generation == gen else { return }
                switch outcome {
                case .cancelled:
                    if token.isCancelled { return }
                    partial = true
                    self.discoveryLiveSamples = []
                    appendRow(samples: [],
                              note: "توقف القياس عند انتهاء ميزانية زمن الاكتشاف؛ النتائج جزئية.",
                              unavailable: true, isPartial: true)
                case .unavailable:
                    // Partial live samples are not a result.
                    self.discoveryLiveSamples = []
                    appendRow(samples: [],
                              note: "الوجهة غير متاحة بهذه الطريقة الآن؛ لم تُحسب كفقد.",
                              unavailable: true)
                case .samples(let collected):
                    appendRow(samples: collected, note: target.sourceName ?? "")
                }
            }
            guard self.generation == gen, let router = self.router else { return }
            guard router.epoch == epoch, router.ready,
                  (router.currentGameContext.map { self.capturedContext?.materiallyMatches($0) ?? true } ?? (self.capturedContext == nil)) else {
                self.discoveryPartial = true
                self.finishDiscovery(gen, message: "تغيّر سياق الراديو أثناء الاكتشاف؛ النتائج المعروضة جزئية وغير مؤكدة السياق.")
                return
            }
            if partial {
                self.discoveryPartial = true
                self.discoveryCompleted = false
                self.finishDiscovery(gen, message: "انتهت ميزانية زمن الاكتشاف؛ النتائج المعروضة جزئية ولا تحمل شارة الأفضل.")
                return
            }
            self.radioLines = GamingDiagnosis.snapshotLines(cells: MeasuredCell.current(router.fields))
            if let best = self.discoveryResults.first(where: { $0.summary.received > 0 }) {
                self.diagnosisLines = GamingDiagnosis.lines(
                    summary: best.summary, cells: MeasuredCell.current(router.fields))
            }
            self.discoveryCompleted = true
            self.finishDiscovery(gen, message: "اكتمل اكتشاف سيرفرات الألعاب ورُتّبت النتائج حسب فقد الحزم ثم الوسيط ثم التذبذب.",
                                 kind: .success)
        }
        #endif
    }

    private func finishDiscovery(_ gen: Int, message: String,
                                 kind: MessageKind = .warning) {
        guard generation == gen else { return }
        activity = .idle
        task = nil
        token = nil
        endContextWatch()
        discoveryProgress = ""
        discoveryLiveTitle = ""
        router?.gamingBusy = false
        setMessage(message, kind, .discovery)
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
        guard !busy, router?.probing != true else { return }
        speedRecords = []
        lastSpeed = nil
        if let speedKey { UserDefaults.standard.removeObject(forKey: speedKey) }
    }

    /// Sequential Cloudflare measurement: trace (actual PoP), HTTP
    /// latency, download payloads, upload payloads. One throwaway
    /// Wi-Fi-only session, no router state, cancellable throughout.
    func runSpeedtest() {
        guard let router, router.ready, !router.probing, !busy else {
            if !busy {
                setMessage("يلزم اتصال مؤكد بالراوتر وقراءة حديثة قبل قياس السرعة.",
                           .warning, .speed)
            }
            return
        }
        #if os(macOS)
        setMessage("القياس الحي على iPhone فقط.", .warning, .speed)
        return
        #else
        loadSpeedRecords(router)
        captureContext(router)
        diagnosisOrigin = .speed
        diagnosisLines = []
        radioLines = GamingDiagnosis.snapshotLines(cells: MeasuredCell.current(router.fields))
        setMessage("", .info, .speed)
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
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config)
        speedSession = session
        task = Task { [weak self] in
            guard let self else { return }
            do {
                self.speedPhase = "تحديد أقرب نقطة Cloudflare…"
                self.speedProgress = 0.05
                var colo: String?
                if let traceURL = CloudflareSpeed.traceURL,
                   let (data, response) = try? await session.data(from: traceURL),
                   (response as? HTTPURLResponse)?.statusCode == 200,
                   CloudflareSpeed.isValidSmallResponse(bytes: data.count) {
                    colo = CloudflareSpeed.colo(fromTrace: String(decoding: data, as: UTF8.self))
                }
                try self.checkSpeed(gen)

                self.speedPhase = "قياس زمن الاستجابة قبل الحمل…"
                var latencies: [Double?] = []
                for _ in 0..<10 {
                    try self.checkSpeed(gen)
                    guard let url = CloudflareSpeed.downloadURL(bytes: 0) else { break }
                    let start = DispatchTime.now().uptimeNanoseconds
                    let (probeData, probeResponse) = try await session.data(from: url)
                    guard (probeResponse as? HTTPURLResponse)?.statusCode == 200,
                          CloudflareSpeed.isValidSmallResponse(bytes: probeData.count) else {
                        throw URLError(.badServerResponse)
                    }
                    latencies.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                }
                let latency = ProbeSummary(samples: latencies)
                self.speedProgress = 0.2

                self.speedPhase = "قياس التحميل وزمن الاستجابة تحت الحمل…"
                var downloadRuns: [(bytes: Int, seconds: Double)] = []
                var loadedProbes: [(started: UInt64, finished: UInt64, value: Double?)] = []
                var downloadFinished: UInt64 = 0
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
                        while !done.isSet && loadedProbes.count < 10 {
                            try self.checkSpeed(gen)
                            guard let probeURL = CloudflareSpeed.downloadURL(bytes: 0) else { break }
                            let probeStart = DispatchTime.now().uptimeNanoseconds
                            var value: Double?
                            if let (probeData, probeResponse) = try? await session.data(from: probeURL),
                               (probeResponse as? HTTPURLResponse)?.statusCode == 200,
                               CloudflareSpeed.isValidSmallResponse(bytes: probeData.count) {
                                value = Double(DispatchTime.now().uptimeNanoseconds - probeStart) / 1_000_000
                            }
                            loadedProbes.append((started: probeStart,
                                                 finished: DispatchTime.now().uptimeNanoseconds,
                                                 value: value))
                        }
                        (data, response) = try await downloadTask.value
                        downloadFinished = done.finishedAt
                    } else {
                        (data, response) = try await session.data(from: url)
                    }
                    // The largest payload's duration ends when the
                    // download finished, not when the loaded-latency
                    // probe loop noticed: timing it after the loop
                    // understated the rate by the probe tail.
                    let finishedAt = size == CloudflareSpeed.downloadSizes.max()
                        && downloadFinished > start
                        ? downloadFinished
                        : DispatchTime.now().uptimeNanoseconds
                    let seconds = Double(finishedAt - start) / 1_000_000_000
                    guard (response as? HTTPURLResponse)?.statusCode == 200,
                          CloudflareSpeed.isValidDownload(bytes: data.count, expected: size) else {
                        throw URLError(.badServerResponse)
                    }
                    downloadRuns.append((bytes: data.count, seconds: seconds))
                    self.speedProgress = 0.2 + 0.4 * Double(index + 1) / Double(CloudflareSpeed.downloadSizes.count)
                }

                self.speedPhase = "قياس الرفع…"
                var uploadRuns: [(bytes: Int, seconds: Double)] = []
                for (index, size) in CloudflareSpeed.uploadSizes.enumerated() {
                    try self.checkSpeed(gen)
                    guard let url = CloudflareSpeed.uploadURL else { continue }
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                    let start = DispatchTime.now().uptimeNanoseconds
                    let (uploadData, response) = try await session.upload(for: request, from: Data(count: size))
                    let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
                    guard (response as? HTTPURLResponse)?.statusCode == 200,
                          CloudflareSpeed.isValidSmallResponse(bytes: uploadData.count) else {
                        throw URLError(.badServerResponse)
                    }
                    uploadRuns.append((bytes: size, seconds: seconds))
                    self.speedProgress = 0.6 + 0.4 * Double(index + 1) / Double(CloudflareSpeed.uploadSizes.count)
                }

                guard self.generation == gen, let router = self.router,
                      router.epoch == epoch, router.ready,
                      (router.currentGameContext.map { self.capturedContext?.materiallyMatches($0) ?? true } ?? (self.capturedContext == nil)) else {
                    self.finishSpeed(gen, message: "تعذّر تأكيد الحالة النهائية. لم تُحفظ النتيجة.")
                    return
                }
                let download = CloudflareSpeed.reportedMbps(downloadRuns)
                let upload = CloudflareSpeed.reportedMbps(uploadRuns)
                let loaded = ProbeSummary(samples: CloudflareSpeed.loadedSamples(
                    loadedProbes, downloadFinished: downloadFinished))
                self.radioLines = GamingDiagnosis.snapshotLines(cells: MeasuredCell.current(router.fields))
                self.diagnosisLines = GamingDiagnosis.lines(
                    summary: loaded.received > 0 ? loaded : latency,
                    cells: MeasuredCell.current(router.fields))
                if let idle = latency.median, let underLoad = loaded.median {
                    self.diagnosisLines.insert(
                        CloudflareSpeed.loadedDifferenceLine(
                            idle: idle, loaded: underLoad,
                            sampleCount: loaded.received),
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
                self.finishSpeed(gen, message: "اكتمل قياس السرعة عبر Cloudflare وحُفظ في السجل.",
                                 kind: .success)
            } catch is CancellationError {
                // stop() already reset the state.
            } catch {
                guard self.generation == gen else { return }
                self.finishSpeed(gen, message: "تعذّر إكمال قياس السرعة عبر Cloudflare. تحقق من الإنترنت عبر الراوتر ثم أعد المحاولة.")
            }
        }
        #endif
    }

    private func checkSpeed(_ gen: Int) throws {
        if generation != gen || Task.isCancelled { throw CancellationError() }
    }

    private func finishSpeed(_ gen: Int, message: String,
                             kind: MessageKind = .warning) {
        guard generation == gen else { return }
        activity = .idle
        task = nil
        endContextWatch()
        speedPhase = ""
        speedProgress = 0
        speedSession?.finishTasksAndInvalidate()
        speedSession = nil
        router?.gamingBusy = false
        setMessage(message, kind, .speed)
    }
}


/// Lock-guarded completion flag for the loaded-latency probe loop.
private final class CompletionFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    private var finished: UInt64 = 0
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    var finishedAt: UInt64 { lock.lock(); defer { lock.unlock() }; return finished }
    func set() {
        lock.lock()
        finished = DispatchTime.now().uptimeNanoseconds
        value = true
        lock.unlock()
    }
}
