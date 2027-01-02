import Foundation
import Security
import SwiftUI

struct RouterProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var address: String
}

// Local route continuity only. Never persist or log these values. The same
// private IPv4 tuple does not authenticate a router or its management session.
struct WiFiRoute:Equatable, Sendable {
    var index:Int
    var address:UInt32
    var mask:UInt32
    var gateways:Set<Data>
}
enum WiFiObservation:Equatable, Sendable {
    case usable(WiFiRoute)
    case pending
    case unavailable

    // A gateway can temporarily vanish from the callback during renewal.
    // Never erase a previously observed gateway or authorize from its absence.
    func compared(to previous:WiFiRoute?) -> Self {
        // Only a previously known gateway vanishing is ambiguous: pause
        // (pending) instead of authorizing writes from its absence. With no
        // previous route, a gateway-less local Wi-Fi sample stays usable so
        // the first connection attempt is not gated on gateway metadata.
        if case .usable(let current) = self, let previous,
           previous.index == current.index, previous.address == current.address,
           previous.mask == current.mask, !previous.gateways.isEmpty, current.gateways.isEmpty {
            return .pending
        }
        return self
    }
}

enum Credentials {
    private static let service = "com.nasser.ztecontrol.router"
    private static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: id.uuidString]
    }
    static func write(_ password: String, for id: UUID) -> Bool {
        let base = query(id)
        let data = Data(password.utf8)
        // Re-assert protection on update too: an item created by an
        // older build or restored from backup keeps its old
        // accessibility unless the update sets it again.
        let result = SecItemUpdate(base as CFDictionary,
                                   [kSecValueData as String: data,
                                    kSecAttrSynchronizable as String: false,
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly] as CFDictionary)
        if result == errSecSuccess { return true }
        guard result == errSecItemNotFound else { return false }
        var new = base
        new[kSecValueData as String] = data
        new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        new[kSecAttrSynchronizable as String] = false
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
    static func read(_ id: UUID) -> String? {
        var q = query(id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func remove(_ id: UUID) -> Bool {
        let result = SecItemDelete(query(id) as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }
}

/// Simulator UI-test fixtures keep live freshness logic, but any clock
/// text they render is frozen so snapshot baselines do not depend on
/// the wall-clock time the runner happened to start.
enum FixtureClock {
    static var enabled: Bool {
        #if DEBUG && targetEnvironment(simulator)
        CommandLine.arguments.contains("-offline-radio")
        #else
        false
        #endif
    }
    static func display(_ date:Date) -> Date {
        enabled ? Date(timeIntervalSince1970:1_700_000_000) : date
    }
}

@MainActor final class RouterStore: ObservableObject {
    @Published var profiles: [RouterProfile] = []
    @Published var connected: RouterProfile?
    @Published var fields: [String:String] = [:]
    @Published var details: [String:String] = [:]
    @Published var busy = false
    @Published var refreshing = false
    // refreshing is owned by count, not a bare Bool: an old read
    // finishing must not clear the flag of a newer read that is
    // still running (nested recovery reads included).
    private var advancedInFlight = false
    private var pendingAPI: RouterAPI?
    private var refreshingOwners = 0 {
        didSet { refreshing = refreshingOwners > 0 }
    }
    private func beginRefreshing() { refreshingOwners += 1 }
    private func endRefreshing() { refreshingOwners = max(0,refreshingOwners - 1) }
    @Published var message = ""
    @Published var combinedResult = ""
    @Published var lastUpdate: Date?
    @Published var tab = 0
    private var api: RouterAPI?
    private var poll: Task<Void,Never>?
    private let storeKey = "savedRouters.v1"
    @Published private(set) var traffic = TrafficMeter()
    @Published private(set) var signalHistory: [SignalSample] = []
    @Published private(set) var capabilities = RouterCapabilities()
    @Published private var neighborScan = NeighborLog()
    @Published private(set) var neighborReading: NeighborReading?
    @Published private(set) var neighborLog = NeighborLog()
    @Published private(set) var scanUntil: Date?
    @Published private(set) var scanFinished = false
    private var scanFinishedAt: Date?
    @Published private(set) var probeSamples: [Double?] = []
    @Published private(set) var probing = false
    @Published private(set) var probeKind: ProbeKind = .icmp
    @Published private(set) var probeMessage = ""
    @Published private(set) var advancedResult = ""
    @Published private(set) var lastAdvancedCommand: AdvancedCommand?
    @Published private(set) var auditLTE: AuditSelection?
    @Published private(set) var auditNR: AuditSelection?
    @Published private var prior: PreviousSettings?
    var previous: PreviousSettings? {
        guard ready, let priorRouter = connected?.id, let prior, prior.matches(priorRouter,epoch:epoch) else { return nil }
        if prior.nrSource == nil || prior.nrSource != NRMaskReading(RadioSnapshot(fields:fields)).source {
            let unknown = PreviousSettings(router:priorRouter,epoch:epoch,fields:[:])
            return prior.updating(.nr,from:unknown)
        }
        return prior
    }
    private func remember(_ setting:PreviousSettings.Setting,from snapshot:PreviousSettings) {
        guard let id = connected?.id, snapshot.matches(id,epoch:epoch) else { return }
        let baseline = prior.flatMap { $0.matches(id,epoch:epoch) ? $0 : nil }
            ?? PreviousSettings(router:id,epoch:epoch,fields:[:])
        prior = baseline.updating(setting,from:snapshot)
    }
    @Published private(set) var cellLog = CellLog()
    @Published private(set) var gameRecords = [GameRecord]()
    private var measuringContext: GameContext?
    private var historyKey: String? { connected.map { "gaming.v1." + $0.id.uuidString } }
    @discardableResult
    func clearGames() -> Bool {
        guard !gamingBusy, !probing else { return false }
        gameRecords = []
        if let historyKey { UserDefaults.standard.removeObject(forKey:historyKey) }
        return true
    }
    /// Returns false instead of silently dropping the record when
    /// there is no router profile to save under or encoding fails,
    /// so callers never announce a save that did not happen.
    @discardableResult
    func saveGame(_ record:GameRecord) -> Bool {
        guard let historyKey else { return false }
        let updated = Array(([record.scrubbed] + gameRecords.map(\.scrubbed)).prefix(50))
        guard let data = try? JSONEncoder().encode(updated) else { return false }
        gameRecords = updated
        UserDefaults.standard.set(data,forKey:historyKey)
        return true
    }
    private var scanStartedAt: Date?
    /// Set by GamingStore while a gaming/speed measurement runs, so the
    /// legacy probe and the new engine can never saturate Wi-Fi together
    /// and backgrounding/context changes stop both.
    var gamingBusy = false
    /// Router writes (and the read-only capability scan, which also
    /// pauses polling) stop a running gaming measurement through
    /// `pauseAdvanced`. That must never happen as a side effect of
    /// confirming an unrelated write: entry points refuse while a
    /// measurement runs and say so, so stopping the measurement is
    /// the user's explicit choice first.
    var gamingWriteBlockMessage: String? {
        gamingBusy
            ? "لم يُرسل الطلب: قياس ألعاب أو سرعة جارٍ الآن وسيتوقف لو نُفّذ. أوقف القياس أولًا من شاشته ثم أعد التأكيد."
            : nil
    }
    /// Called on every fresh telemetry publish while gamingBusy; the
    /// gaming engine stops itself only if its captured radio context
    /// no longer matches, mirroring the legacy probe guard above.
    var gamingContextCheck: (@MainActor () -> Void)?
    var gamingStop: (@MainActor () -> Void)?
    var currentGameContext: GameContext? { GameContext(fields) }
    private var probeTask: Task<Void,Never>?
    private var probeGeneration = 0
    private var scanTask: Task<Void,Never>?
    @Published var bandResult = ""
    private var bandVerification: (nr:Bool,selection:AuditSelection)?
    @Published private(set) var failedReads = 0
    private var consecutiveRecoveries = 0
    private var publishesSinceRecovery = 0
    @Published private(set) var diagnosticReport = DiagnosticReport()
    @Published private(set) var lastReliableRead: Date?
    @Published private(set) var administration: RouterAdministration?
    @Published private(set) var administrationMessage = ""
    @Published private(set) var restartResult = ""
    private func note(_ operation:RouterOperation,_ state:DiagnosticState) {
        diagnosticReport.record(operation,state)
    }
    @Published private(set) var lastRequestMetrics: RouterRequestMetrics?
    private(set) var epoch = 0 {
        didSet {
            prior = nil
            auditLTE = nil
            auditNR = nil
            lastAdvancedCommand = nil
        }
    }
    #if os(iOS)
    @Published private(set) var wifiAvailable = false
    #else
    @Published private(set) var wifiAvailable = true
    #endif
    private var wifiRoute:WiFiRoute?
    // A lost read invalidates the confirmation and the cached binding for
    // publication. The API retains its original identity for comparison.
    private enum Trust { case steady, recovering, checkContinuity }
    private var trust = Trust.steady
    private var needsRecoveryProof:Bool { trust == .recovering }

    var readOnlyReason:String? {
        guard connected != nil, lastUpdate != nil, needsRecoveryProof else { return nil }
        return "للقراءة فقط · لم تتأكد جلسة الإدارة"
    }

    private func interruptReading() {
        // Collected neighbor rows are evidence from before the
        // interruption; they must not keep presenting as current.
        scanFinished = false; scanFinishedAt = nil
        message = "بانتظار استعادة قراءة الراوتر…"
        trust = .recovering
        epoch += 1
        fields = [:]; lastUpdate = nil
        cellLog.record([:],at:Date())
        pauseAdvanced()
        updateBandVerification(nil)
        publishesSinceRecovery = 0
    }

    private func sessionConfirmed(_ values:[String:String]) -> Bool {
        // This firmware reports loginfo "ok" for a live session.
        values["loginfo"]?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() == "ok"
    }
    private func sessionDenied(_ values:[String:String]) -> Bool {
        guard let loginfo = values["loginfo"] else { return false }
        return loginfo.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() != "ok"
    }

    // A readback that loses a previously reported session flag must not
    // silently perpetuate the pre-change authorization. Ordinary partial
    // telemetry on an established connection does not require this flag.
    private func expectRadioReadback() {
        if trust == .steady && sessionConfirmed(fields) { trust = .checkContinuity }
    }

    // Recovery proof is an identity-verified info read plus a status
    // read whose loginfo is "ok" (or absent with identity proof in the
    // same refresh). A contrary loginfo reading publishes nothing and
    // interrupts trust; the transport tolerates three contrary
    // polling readings and ends the session on the fourth, mirroring the web
    // UI's counter, and every write re-verifies identity and session.
    private func publishStatus(_ values:[String:String],at time:Date,started:Date? = nil,sessionProven:Bool = false) -> Bool {
        if sessionDenied(values) { interruptReading(); return false }
        switch trust {
        case .recovering:
            if sessionConfirmed(values) || sessionProven {
                epoch += 1 // Invalidate requests staged during read-only recovery.
                trust = .steady
            }
        case .checkContinuity:
            // The first regular poll after recovery must agree with its proof.
            if sessionConfirmed(values) { trust = .steady }
            else { interruptReading(); return false }
        case .steady: break
        }
        fields = values; lastUpdate = time; lastReliableRead = time
        failedReads = 0
        // The recovery cap only resets after the session has stayed up
        // for three consecutive publishes, or on a fresh connect /
        // session end; a single publish right after re-login must not
        // re-arm an unbounded login loop.
        if consecutiveRecoveries > 0 {
            publishesSinceRecovery += 1
            if publishesSinceRecovery >= 3 {
                consecutiveRecoveries = 0
                publishesSinceRecovery = 0
            }
        }
        note(.status,.fresh)
        recordTelemetry(values,at:time,readStartedAt:started)
        message = readOnlyReason ?? (targetVerified ? "تم الاتصال" : "متصل · لم يتأكد طراز MC801A بعد")
        return true
    }
    func observeWiFi(_ observation:WiFiObservation) {
        #if DEBUG && targetEnvironment(simulator)
        if CommandLine.arguments.contains("-offline-radio") { return }
        #endif
        switch observation {
        case .unavailable:
            if wifiAvailable || wifiRoute != nil || connected != nil { pathChanged(available:false) }
        case .pending:
            // A Wi-Fi interface exists but its IPv4 route isn't known yet.
            // Revoke every old confirmation before waiting for a stable
            // sample, but never disconnect for pending alone: before the
            // model is confirmed (connecting, first identity read) this
            // used to tear the connection down. A later usable sample
            // with a different route still disconnects via pathChanged.
            guard wifiAvailable else { return }
            guard api != nil || connected != nil else {
                message = "بانتظار استقرار مسار Wi-Fi…"
                return
            }
            wifiAvailable = false
            stopPolling()
            interruptReading()
            message = "بانتظار استقرار مسار Wi-Fi…"
        case .usable(let route):
            if let previous = wifiRoute, previous != route {
                pathChanged(available:true)
            }
            let returning = !wifiAvailable
            wifiRoute = route
            wifiAvailable = true
            if returning && api != nil && !busy { startPolling(immediate:true) }
            if returning && connected == nil && !busy { message = "غير متصل" }
        }
    }
    // A confirmed loss or replacement is destructive, even when the next
    // callback immediately reports another usable Wi-Fi network.
    func pathChanged(available:Bool) {
        #if DEBUG && targetEnvironment(simulator)
        if CommandLine.arguments.contains("-offline-radio") { return }
        #endif
        wifiRoute = nil
        if let pendingAPI { Task { await pendingAPI.disconnect() } }
        trust = .steady
        consecutiveRecoveries = 0; publishesSinceRecovery = 0
        wifiAvailable = available
        epoch += 1
        stopPolling()
        let old = api
        api = nil; connected = nil; fields = [:]; details = [:]; lastUpdate = nil
        resetAdvanced()
        if let old { Task { await old.disconnect() } }
        message = available ? "تغيّر مسار الشبكة. اتصل مجددًا." : "يتطلب الاتصال شبكة Wi-Fi"
    }
    private func authorize(_ current:RouterAPI,freshWindow:Bool = false) async {
        let original = epoch, owner = connected?.id, reading = lastUpdate, snapshot = fields
        // The second generation of a combined write gets its own
        // thirty-second window from the first generation's acceptance,
        // instead of sharing the window that started at confirmation.
        let windowStart = freshWindow ? Date() : reading
        await current.authorize(reading:windowStart,context:snapshot,preserveRevision:freshWindow) { [weak self,weak current] in
            guard let self, let current else { return false }
            return await self.validWrite(current,original:original,owner:owner,reading:reading,windowStart:windowStart,snapshot:snapshot)
        }
    }
    private func validWrite(_ current:RouterAPI,original:Int,owner:UUID?,reading:Date?,windowStart:Date?,snapshot:[String:String]) -> Bool {
        guard validEpoch(original) else { return false }
        guard let owner else { return api == nil && connected == nil }
        guard let reading, let windowStart else { return false }
        return current === api && owner == connected?.id && !needsRecoveryProof && targetVerified &&
            lastUpdate == reading && fields == snapshot && (0...30).contains(Date().timeIntervalSince(windowStart))
    }
    private func validEpoch(_ original:Int) -> Bool {
        original == epoch && wifiAvailable && foreground && busy
    }
    var polling: Bool { poll != nil }
    var retryDelay: Int { [3,3,5,10,15][min(failedReads,4)] }
    var readingFresh: Bool { connected != nil && (lastUpdate.map { (0...10).contains(Date().timeIntervalSince($0)) } ?? false) }
    var ready: Bool { foreground && wifiAvailable && !needsRecoveryProof && connected != nil && targetVerified && (lastUpdate.map { (0...10).contains(Date().timeIntervalSince($0)) } ?? false) && !busy }
    private var foreground = true
    var targetVerified: Bool { RouterProtocol.isTarget(details) }
    var canApply: Bool { ready && !refreshing }
    // Transient inactive (Control Center, app-switcher peek) only
    // pauses polling and writes; it must not wipe readings, bump
    // epoch, or kill scan/probe like a real backgrounding does.
    func setInactive() {
        guard foreground else { return }
        foreground = false
        stopPolling()
        // A scan cannot collect during inactive; its timer must
        // not present a gapped collection as fresh evidence.
        if scanUntil != nil {
            scanTask?.cancel(); scanTask = nil
            scanStartedAt = nil; scanUntil = nil; scanFinished = false
        }
    }
    func setForeground(_ active: Bool) {
        foreground = active
        if active {
            if api != nil && !busy { startPolling(immediate: true) }
        } else {
            if let pendingAPI { Task { await pendingAPI.disconnect() } }
            if wifiRoute != nil && api != nil { trust = .recovering }
            epoch += 1
            cellLog.record([:],at:Date())
            stopPolling()
            pauseAdvanced()
            lastUpdate = nil
            fields = [:]
            updateBandVerification(nil)
        }
    }
    #if os(macOS)
    private var simulatedSample: ((Int)->EchoResult)?
    func simulateProbe(_ sample:@escaping (Int)->EchoResult) { simulatedSample = sample }
    func useSimulation(_ router: RouterAPI, info: [String:String], snapshot: [String:String]) {
        // Mirror a fresh connect: a replacement connection must not
        // inherit the previous one's capabilities, trust, polling task
        // or recovery counters, or a reboot could look confirmed on a
        // router that was never scanned (keysNo regression).
        stopPolling()
        epoch += 1
        trust = .steady
        busy = false; refreshingOwners = 0
        failedReads = 0; consecutiveRecoveries = 0; publishesSinceRecovery = 0
        resetAdvanced()
        foreground = false
        api = router
        details = info
        fields = snapshot
        lastUpdate = Date()
        connected = RouterProfile(name:"Fixture",address:"192.168.0.1")
        foreground = true
    }
    #endif
    init() {
        #if DEBUG && targetEnvironment(simulator)
        // UI tests must not inherit saved profiles or favorites
        // from an earlier run on the same simulator: several
        // assertions depend on the empty state. This runs before
        // the offline fixture returns, or fixture tests would
        // keep a previous run's favorites.
        if CommandLine.arguments.contains("-reset-saved-routers") {
            for key in [storeKey,"favoriteLTE","favoriteNR","jointFavoriteLTE","jointFavoriteNR","gaming.lastGame"] {
                UserDefaults.standard.removeObject(forKey:key)
            }
        }
        if CommandLine.arguments.contains("-reset-gaming-last-game") {
            UserDefaults.standard.removeObject(forKey:"gaming.lastGame")
        }
        // Reset before the first frame too: the dashboard's onAppear
        // reset let one professional-mode frame render first.
        if CommandLine.arguments.contains("-reset-dashboard-professional") {
            UserDefaults.standard.removeObject(forKey:"messi.dashboard.professional")
        }
        if CommandLine.arguments.contains("-offline-radio") {
            // No RouterAPI or Keychain access for simulator UI tests. A light
            // heartbeat keeps the fixture reading inside the freshness window
            // so slow simulators do not expire the evidence mid-test.
            // The fixture stands in for a connected router on its
            // Wi-Fi; without this the neighbor scan and every other
            // wifiAvailable-gated control stayed dead in UI tests.
            wifiAvailable = true
            connected = RouterProfile(name:"عينة اختبار",address:"192.168.0.1")
            fields = ["network_type":"LTE","lte_rsrp":"-91","wan_active_band":"B3","lte_pci":"1e","wan_active_channel":"1300"]
            let arguments = CommandLine.arguments
            if arguments.contains("-conflict") || arguments.contains("-lte-plus") {
                let lteOnly = arguments.contains("-lte-plus")
                fields.merge(["network_type":lteOnly ? "LTE+" : "ENDC","net_select":"WL_AND_5G",
                              "nr5g_action_band":"n78","nr5g_action_channel":"640000","nr5g_pci":"1a",
                              "Z5g_rsrp":"-97","Z5g_rsrq":"-7","Z5g_RSRQ":"-19"]) { _, sample in sample }
            }
            if arguments.contains("-sa-with-stale-lte") {
                fields.merge(["network_type":"SA","net_select":"WL_AND_5G",
                              "nr5g_action_band":"n78","nr5g_action_channel":"640000","nr5g_pci":"1a",
                              "Z5g_rsrp":"-97"]) { _, sample in sample }
            }
            #if DEBUG
            if arguments.contains("-nr-lock-fixture") {
                capabilities.nrCell = true
                fields.merge(["network_type":"ENDC","net_select":"LTE_AND_5G","nr5g_pci":"0x26",
                              "nr5g_action_band":"n78","nr5g_action_channel":"640000","Z5g_rsrp":"-98"]) { _,v in v }
            }
            #endif
            if arguments.contains("-band-fixture") {
                fields["network_type"] = "LTE+"
                fields["lte_band_lock"] = "0x5"
                fields["wan_lte_ca"] = "ca_activated"
                fields["lte_multi_ca_scell_info"] = "1,36,1,1,500,20"
                fields["lte_snr"] = "11"
            }
            if arguments.contains("-neighbor-fixture") {
                fields["ngbr_cell_info"] = "1300,30,-11,-91,11;500,160,-10,-87,19;38650,320,-13,-95,22"
            }
            if arguments.contains("-missing-lte-band") {
                fields.removeValue(forKey:"wan_active_band")
                fields["lte_rsrp"] = "-92"
                fields["lte_snr"] = "11"
            }
            lastUpdate = Date()
            recordTelemetry(fields,at:Date())
            Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for:.seconds(5))
                    guard let self else { return }
                    self.lastUpdate = Date()
                    // Keep the neighbor reading inside its freshness
                    // window too; otherwise a slow runner crosses
                    // 10 seconds and stale-state lines appear in
                    // the middle of a snapshot.
                    self.neighborReading = NeighborReading(fields:self.fields,at:Date())
                }
            }
            return
        }
        #endif
        if let data = UserDefaults.standard.data(forKey: storeKey),
           let decoded = try? JSONDecoder().decode([RouterProfile].self, from: data) { profiles = decoded }
    }
    func save(name: String, address: String, password: String, existing: RouterProfile?) throws -> RouterProfile {
        let normalized = try RouterProtocol.localURL(address: address).host!
        let id = existing?.id ?? UUID()
        let cleanName = String(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        let trimmed = String(cleanName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        let profile = RouterProfile(id: id, name: trimmed.isEmpty ? "ZTE MC801A" : trimmed, address: normalized)
        if let previous = existing, previous.address != normalized {
            guard connected?.id != previous.id else {
                throw NSError(domain:"Profile",code:4,userInfo:[NSLocalizedDescriptionKey:"افصل الجهاز قبل تغيير عنوانه."])
            }
        }
        if let previous = existing, previous.address != normalized, password.isEmpty {
            throw NSError(domain:"Keychain",code:3,userInfo:[NSLocalizedDescriptionKey:"أعد إدخال كلمة المرور عند تغيير عنوان الراوتر."])
        }
        if !password.isEmpty {
            guard Credentials.write(password, for: id) else { throw NSError(domain:"Keychain", code:1, userInfo:[NSLocalizedDescriptionKey:"تعذر حفظ كلمة المرور بأمان"]) }
        } else if Credentials.read(id) == nil { throw NSError(domain:"Keychain", code:2, userInfo:[NSLocalizedDescriptionKey:"أدخل كلمة مرور الإدارة"]) }
        if existing?.address != normalized {
            // A different address is a different router: its game
            // history and speed records must not carry over.
            UserDefaults.standard.removeObject(forKey:"gaming.v1." + id.uuidString)
            UserDefaults.standard.removeObject(forKey:"speedtest.v1." + id.uuidString)
        }
        if let i = profiles.firstIndex(where: { $0.id == id }) { profiles[i] = profile } else { profiles.append(profile) }
        persist()
        return profile
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(profiles) { UserDefaults.standard.set(data, forKey: storeKey) }
    }
    func remove(_ p: RouterProfile) async {
        guard !busy else { message = "عملية جارية الآن. انتظر انتهاءها ثم احذف الراوتر."; return }
        if connected?.id == p.id, let block = gamingWriteBlockMessage {
            message = block; return
        }
        if connected?.id == p.id { await disconnect() }
        // The delete dialog promises the password goes too; if
        // Keychain refuses, keep the profile and say so instead of
        // leaving an orphaned password behind silently.
        guard Credentials.remove(p.id) else {
            message = "تعذر حذف كلمة المرور من Keychain، فلم يُحذف الجهاز. حاول مرة أخرى."
            return
        }
        UserDefaults.standard.removeObject(forKey:"gaming.v1." + p.id.uuidString)
        UserDefaults.standard.removeObject(forKey:"speedtest.v1." + p.id.uuidString)
        profiles.removeAll { $0.id == p.id }; persist()
    }
    func connect(_ p: RouterProfile) async {
        if let block = gamingWriteBlockMessage { message = block; return }
        guard foreground, profiles.contains(p) else { return }
        guard !busy, !advancedInFlight else {
            message = "عملية جارية الآن. انتظر انتهاءها ثم اتصل."
            return
        }
        guard wifiAvailable else {
            message = "لا توجد شبكة Wi-Fi محلية بعد. اتصل بواي فاي الراوتر وفعّل إذن الشبكة المحلية ثم حاول مجددًا."
            return
        }
        busy = true; defer { busy = false }
        epoch += 1
        let original = epoch
        stopPolling()
        // Clear the old connection before the logout await: if the
        // epoch moves on during it (background, Wi-Fi route change),
        // returning early must not leave the old router displayed as
        // connected with polling stopped.
        let old = api
        api = nil; connected = nil; fields = [:]; details = [:]; lastUpdate = nil; combinedResult = ""; bandResult = ""; failedReads = 0; lastRequestMetrics = nil
        consecutiveRecoveries = 0; publishesSinceRecovery = 0
        resetAdvanced()
        if let old { await old.logoutBestEffort(); await old.disconnect() }
        guard validEpoch(original) else { return }
        message = "جارٍ الاتصال بـ \(p.name)…"
        guard let password = Credentials.read(p.id) else { message = "أعد إدخال كلمة المرور"; return }
        do {
            let new = try RouterAPI(address: p.address)
            pendingAPI = new
            defer { if pendingAPI === new { pendingAPI = nil } }
            await authorize(new)
            do { try await new.login(password: password) }
            catch { await new.disconnect(); throw error }
            guard validEpoch(original) else {
                // The login succeeded, so close the management session
                // on the router too; a local-only disconnect leaves it
                // open and the next attempt fails as duplicate.
                await new.logoutBestEffort(); await new.disconnect(); return
            }
            trust = .steady
            api = new; connected = p; tab = 0
            lastReliableRead = nil
            restartResult = ""
            note(.connection,.connected)
            if let historyKey, let data = UserDefaults.standard.data(forKey:historyKey),
               let saved = try? JSONDecoder().decode([GameRecord].self,from:data) {
                // Scrub any relay address stored by older builds and
                // rewrite the history without it.
                gameRecords = Array(saved.prefix(50)).map(\.scrubbed)
                if saved.contains(where:\.needsScrub),
                   let cleaned = try? JSONEncoder().encode(gameRecords) {
                    UserDefaults.standard.set(cleaned,forKey:historyKey)
                }
            }
            message = "جارٍ قراءة الراوتر…"
            startPolling(immediate: true)
        } catch {
            guard epoch == original else { return }
            message = error.localizedDescription
            let state = DiagnosticState.from(error)
            note(.connection,state == .session ? .session : .disconnected)
        }
    }
    func disconnect() async {
        if let block = gamingWriteBlockMessage { message = block; return }
        guard !busy else { message = "عملية جارية الآن. انتظر انتهاءها ثم افصل الاتصال."; return }
        busy = true; defer { busy = false }
        let original = epoch + 1
        epoch = original
        stopPolling()
        let old = api
        api = nil; connected = nil; fields = [:]; details = [:]; lastUpdate = nil; combinedResult = ""; bandResult = ""; failedReads = 0; lastRequestMetrics = nil
        consecutiveRecoveries = 0; publishesSinceRecovery = 0
        resetAdvanced()
        if let old { await old.logoutBestEffort(); await old.disconnect() }
        guard epoch == original else { return }
        message = "غير متصل"
        note(.connection,.disconnected)
    }
    func startPolling(immediate: Bool = false) {
        guard foreground, wifiAvailable, poll == nil, api != nil else { return }
        poll = Task { [weak self] in
            if immediate && !Task.isCancelled { await self?.refresh() }
            while !Task.isCancelled {
                guard let delay = self?.retryDelay else { return }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                if !Task.isCancelled { await self?.refresh() }
            }
        }
    }
    func stopPolling() { poll?.cancel(); poll = nil }
    func refresh() async {
        guard foreground, wifiAvailable, let current = api, !refreshing, !busy, !Task.isCancelled else { return }
        await refreshStatus(current)
    }
    // The router drops the management session on its own (single-session
    // firmware: rejected write, timeout, another login). Re-login with the
    // in-memory credential and prove the same identity instead of ending
    // the connection and forcing the user to reconnect. Capped so a router
    // that kills every session immediately cannot cause a login loop;
    // the cap resets only after three consecutive publishes following
    // a recovery, or on a fresh connect / session end.
    private func recoverAndRefresh(_ current:RouterAPI,original:Int) async -> Bool {
        guard consecutiveRecoveries < 3 else { return false }
        consecutiveRecoveries += 1
        publishesSinceRecovery = 0
        do { try await current.recoverSession() } catch { return false }
        guard current === api, foreground, epoch == original, !Task.isCancelled else { return false }
        // A re-login is a new session: invalidate confirmations staged
        // before or during the drop.
        epoch += 1
        note(.connection,.connected)
        await refreshStatus(current,allowRecovery:false)
        return true
    }
    // Polls and combined LTE/NR readbacks share identity and recovery checks.
    private func refreshStatus(_ current:RouterAPI,allowRecovery:Bool = true) async {
        let original = epoch
        let readStartedAt = Date()
        beginRefreshing(); defer { endRefreshing() }
        do {
            let validating = needsRecoveryProof
            var sessionProven = false
            if validating {
                // info() compares the existing authenticated identity before
                // status can repopulate the dashboard. If the session is
                // gone, the noSession path below re-logins once through
                // recoverAndRefresh and re-proves the same identity.
                let verified = try await current.info(retryingAfterInterruption:true)
                guard current === api, foreground, epoch == original, !Task.isCancelled else { return }
                guard RouterProtocol.isTarget(verified) else { throw RouterError.incompatibleDevice }
                details = verified
                // info() has compared this identity with the authenticated
                // one; a following status read without an explicit denial
                // proves the management session (see publishStatus).
                sessionProven = true
            }
            let snapshot = try await current.status()
            let receivedAt = Date()
            let metrics = await current.metricsSnapshot()
            guard current === api, foreground, epoch == original, !Task.isCancelled else { return }
            // A partial identity must not freeze the read-only state:
            // keep asking until the model is confirmed.
            if !targetVerified {
                do {
                    let info = try await current.info()
                    guard current === api, foreground, epoch == original, !Task.isCancelled else { return }
                    details = info
                } catch RouterError.incompatibleDevice {
                    guard current === api, epoch == original else { return }
                    await endSession(current)
                    note(.connection,.unknownData)
                    message = "تغيّرت معلومات الجهاز. تحقّق من الشبكة وأعد الاتصال."
                    return
                } catch RouterError.noSession {
                    guard current === api, epoch == original else { return }
                    if allowRecovery, await recoverAndRefresh(current,original:original) { return }
                    guard current === api, epoch == original, foreground else { return }
                    await endSession(current,expired:true)
                    return
                } catch {
                    // A transient info error leaves a read-only status.
                    guard current === api, foreground, epoch == original, !Task.isCancelled else { return }
                }
            }
            lastRequestMetrics = metrics
            _ = publishStatus(snapshot,at:receivedAt,started:readStartedAt,sessionProven:sessionProven)
            startPolling()
        } catch {
            let metrics = await current.metricsSnapshot()
            guard !Task.isCancelled, current === api, foreground, epoch == original else { return }
            lastRequestMetrics = metrics
            if case RouterError.incompatibleDevice = error {
                await endSession(current)
                return
            }
            if case RouterError.noSession = error {
                if allowRecovery, await recoverAndRefresh(current,original:original) { return }
                guard current === api, epoch == original, foreground else { return }
                await endSession(current,expired:true)
                return
            }
            interruptReading()
            failedReads = min(100,failedReads + 1)
            note(.status,.readFailed)
            if failedReads >= 3 { details = [:] }
            message = "تعذّرت القراءة. نحاول مجددًا تلقائيًا."
            startPolling()
        }
    }
    private func bandState(_ values:[String:String]) -> String {
        let radio = RadioSnapshot(fields:values)
        let lte = BandAudit.configured(radio,nr:false)?.sorted().map(String.init).joined(separator:",") ?? "-"
        let nr = NRMaskReading(radio)
        let nrBands = nr.bands?.sorted().map(String.init).joined(separator:",") ?? "-"
        return lte + "|" + nrBands + "|" + String(describing:nr.source)
    }
    // Capability discovery can outlast the ten-second freshness window.
    // Re-read after discovery and proceed only if the band state the user
    // confirmed is unchanged; the caller then re-authorizes on the fresh
    // reading instead of failing with a stale-reading error.
    private func refreshForBandWrite(_ current:RouterAPI,original:Int,confirmed:[String:String]) async -> Bool {
        await refreshStatus(current)
        guard original == epoch, current === api, foreground, wifiAvailable,
              !needsRecoveryProof, targetVerified,
              let updated = lastUpdate,
              (0...10).contains(Date().timeIntervalSince(updated)) else { return false }
        return bandState(fields) == bandState(confirmed)
    }
    // Finish an in-flight read before committing a user-confirmed change.
    func apply(_ request: BandRequest) async {
        func fail(_ text:String) {
            if request.both { combinedResult = text } else { bandResult = text }
        }
        let stale = "لم يُرسل الطلب: تغيّرت القراءة أو انتهت صلاحيتها. راجع الاختيار ثم أعد التأكيد."
        if let block = gamingWriteBlockMessage { fail(block); return }
        guard let current = api, connected?.id == request.router, epoch == request.epoch else { fail(stale); return }
        guard ready else { fail("لم يُرسل الطلب: انتظر اكتمال قراءة حديثة من الراوتر، ثم أعد التأكيد."); return }
        let original = epoch
        while refreshing {
            do { try await Task.sleep(for:.milliseconds(80)) } catch { fail(stale); return }
            guard foreground, epoch == original, current === api, !busy else { fail(stale); return }
        }
        guard epoch == original, current === api, canApply, !Task.isCancelled else { fail(stale); return }
        if request.both || request.draft.isNR, let restore = request.draft.nr.restoreSource,
           (restore != previous?.nrSource || request.draft.nr.values != previous?.nr) {
            bandResult = "تغيّر وضع 5G أو مصدر القناع. أعد مراجعة الاختيار."
            return
        }
        if request.both {
            guard request.draft.lte.valid && request.draft.nr.valid else {
                combinedResult = "لم يُرسل الطلب: اختر ترددات 4G و5G أو التلقائي لكل جيل أولًا."
                return
            }
            // Never resend a generation whose draft already matches
            // the router-reported configured mask.
            let lteChanged = !request.draft.lte.matchesConfigured(nr:false,fields:fields)
            let nrChanged = !request.draft.nr.matchesConfigured(nr:true,fields:fields)
            if !lteChanged && !nrChanged {
                combinedResult = "لا تغيير عن القناع المضبوط؛ لم يُرسل أي أمر."
                return
            }
            if lteChanged && nrChanged {
                await changeCombined(lte:request.draft.lte.values, lteAuto:request.draft.lte.automatic,
                                     nr:request.draft.nr.values, nrAuto:request.draft.nr.automatic)
            } else if lteChanged {
                await changeBands(nr:false,bands:request.draft.lte.values,auto:request.draft.lte.automatic)
                combinedResult = bandResult + " (5G دون تغيير، لم يُرسل.)"
            } else {
                await changeBands(nr:true,bands:request.draft.nr.values,auto:request.draft.nr.automatic)
                combinedResult = bandResult + " (4G دون تغيير، لم يُرسل.)"
            }
        } else {
            let choice = request.draft.current
            guard choice.valid else {
                bandResult = "لم يُرسل الطلب: اختر ترددًا واحدًا على الأقل أو التلقائي أولًا."
                return
            }
            guard !choice.matchesConfigured(nr:request.draft.isNR,fields:fields) else {
                bandResult = "لا تغيير عن القناع المضبوط؛ لم يُرسل أي أمر."
                return
            }
            await changeBands(nr:request.draft.isNR,bands:choice.values,auto:choice.automatic)
        }
    }
    func changeBands(nr: Bool, bands: Set<Int>, auto: Bool) async {
        if let block = gamingWriteBlockMessage { bandResult = block; return }
        guard let current = api, canApply, !advancedInFlight else { bandResult = "انتظر اكتمال قراءة الجهاز، ثم أعد التأكيد."; return }
        guard !nr || !NRMaskReading(RadioSnapshot(fields:fields)).conflictDetected else {
            bandResult = "تعارضت قراءات وضع 5G أو قناعه. لم يُرسل الطلب."
            return
        }
        guard let device = connected?.id else { return }
        let confirmed = fields
        var snapshot = PreviousSettings(router:device,epoch:epoch,fields:fields)
        let original = epoch
        busy = true; stopPolling(); pauseAdvanced()
        await authorize(current)
        bandVerification = nil
        bandResult = "جارٍ التحقق من دعم الأمر…"
        note(.capability,.checking)
        combinedResult = ""
        if nr { auditNR = nil } else { auditLTE = nil }
        do {
            try await current.requireBands(lte:!nr,nr:nr)
            let detected = try await current.requireReadbackCapabilities()
            guard original == epoch, current === api else { throw CancellationError() }
            capabilities = detected
            guard await refreshForBandWrite(current,original:original,confirmed:confirmed),
                  !nr || !NRMaskReading(RadioSnapshot(fields:fields)).conflictDetected
            else { throw RouterError.staleReading }
            snapshot = PreviousSettings(router:device,epoch:epoch,fields:fields)
            await authorize(current)
        } catch {
            if current === api {
                // Even when the epoch moved (the pre-write re-read was
                // interrupted), never leave "checking support" on screen
                // for a request that was not sent.
                if original == epoch { await expireIfNeeded(error,on:current) }
                bandResult = "لم يُرسل الطلب: " + error.localizedDescription
                note(.capability,DiagnosticState.from(error))
                note(.bands,.blocked)
            }
            busy = false
            startPolling()
            return
        }
        bandResult = "جارٍ إرسال الإعداد…"
        let selection = AuditSelection(bands:bands,automatic:auto,nrSource:nr ? snapshot.nrSource : nil)
        do {
            if nr { try await current.setNR(bands, auto: auto) }
            else { try await current.setLTE(bands, auto: auto) }
            guard original == epoch, current === api else { throw CancellationError() }
            remember(nr ? .nr : .lte,from:snapshot)
            if nr { auditNR = selection } else { auditLTE = selection }
            expectRadioReadback()
            bandVerification = (nr,selection)
            bandResult = "قبل الراوتر الطلب. لم يتأكد القناع بعد."
            note(.bands,.accepted)
        } catch {
            await expireIfNeeded(error,on:current)
            bandResult = "لم يتأكد تغيير الترددات: \(error.localizedDescription)"
            note(.bands,DiagnosticState.from(error))
        }
        fields = [:]; lastUpdate = nil
        busy = false
        await refresh()
    }

    private func updateBandVerification(_ snapshot:[String:String]?) {
        // Never write a verification result once the session is cut;
        // endSession/pathChanged clear the pending verification.
        // The verification stays alive while its banner is shown: a
        // later reading can move the verdict matched -> different,
        // different -> matched, or matched -> unreadable -> matched,
        // and the banner must follow the newest reading instead of
        // freezing on the first verdict. Dismissing the banner
        // (bandResult emptied), a new apply, resetBands or a session
        // cut ends it; an unchanged verdict is not re-noted.
        guard connected != nil, api != nil,
              let (nr,selection) = bandVerification, !bandResult.isEmpty else { return }
        let fields = snapshot ?? [:]
        let text: String
        let state: DiagnosticState
        switch selection.result(fields,nr:nr).configuration {
        case .matched:
            state = .match
            text = "تم التطبيق: " + BandChoice(values:selection.bands,automatic:selection.automatic).title(nr)
        case .different:
            state = .different
            let reported = BandAudit.configured(RadioSnapshot(fields:fields),nr:nr)
            text = "قبل الراوتر الطلب، لكن القناع المطبّق: " + (reported.map { BandChoice(values:$0).title(nr) } ?? "غير معروف")
        case .unknown:
            state = .accepted
            if nr, let source = selection.nrSource, let latest = NRMaskReading(RadioSnapshot(fields:fields)).source, latest != source {
                text = "تغيّر وضع 5G أو مصدر القناع بعد الطلب. تعذّر تأكيد التطبيق."
            } else { text = "قبل الراوتر الطلب، لكن القراءة لم تؤكد القناع." }
        }
        guard text != bandResult else { return }
        note(.bands,state)
        bandResult = text
    }
    /// Apply two independently-supported commands, not a fictional atomic EN-DC switch.
    /// Acknowledgments are shown separately and are not proof of radio attachment.
    func changeCombined(lte: Set<Int>, lteAuto: Bool, nr: Set<Int>, nrAuto: Bool) async {
        if let block = gamingWriteBlockMessage { combinedResult = block; return }
        guard let current = api, canApply, !advancedInFlight else { combinedResult = "انتظر اكتمال قراءة الجهاز، ثم أعد التأكيد."; return }
        // Validate both selections before sending even the first request.
        do {
            _ = try RouterProtocol.lteMask(lte, auto: lteAuto)
            _ = try RouterProtocol.nrMask(nr, auto: nrAuto)
        } catch { combinedResult = error.localizedDescription; return }
        let radio = RadioSnapshot(fields:fields)
        guard !NRMaskReading(radio).conflictDetected else {
            combinedResult = "لم يُرسل الطلب. تعارضت قراءات وضع الشبكة أو قناع 5G."
            return
        }
        guard !radio.modeBlocksDual else {
            combinedResult = "وضع الشبكة الحالي يمنع الدمج. اختر تلقائي أو 5G NSA من وضع الشبكة في التطبيق أولًا."
            return
        }
        guard let device = connected?.id else { return }
        let confirmed = fields
        var snapshot = PreviousSettings(router:device,epoch:epoch,fields:fields)
        busy = true; stopPolling(); pauseAdvanced()
        bandVerification = nil
        bandResult = ""
        auditLTE = nil; auditNR = nil
        let startEpoch = epoch
        let accepted:RouterAPI.LTEAcceptance
        combinedResult = "جارٍ تطبيق ترددات 4G…"
        defer { busy = false; startPolling() }
        do {
            await authorize(current)
            try await current.requireBands(lte:true,nr:true)
            let detected = try await current.requireReadbackCapabilities()
            guard startEpoch == epoch && current === api else { throw CancellationError() }
            capabilities = detected
            guard await refreshForBandWrite(current,original:startEpoch,confirmed:confirmed),
                  !NRMaskReading(RadioSnapshot(fields:fields)).conflictDetected,
                  !RadioSnapshot(fields:fields).modeBlocksDual
            else { throw RouterError.staleReading }
            snapshot = PreviousSettings(router:device,epoch:epoch,fields:fields)
            await authorize(current)
            accepted = try await current.setLTE(lte, auto: lteAuto)
            guard startEpoch == epoch && current === api else { throw CancellationError() }
            remember(.lte,from:snapshot)
            auditLTE = AuditSelection(bands:lte,automatic:lteAuto)
        } catch {
            await expireIfNeeded(error,on:current)
            if current === api && epoch == startEpoch { fields = [:]; lastUpdate = nil }
            if current === api {
                combinedResult = "لم يتأكد تغيير 4G؛ لم يُرسل أمر 5G. " + error.localizedDescription
            }
            return
        }
        guard foreground, current === api, epoch == startEpoch else {
            combinedResult = "قُبل أمر 4G. لم يُرسل 5G لأن التطبيق لم يعد في المقدمة."
            return
        }
        combinedResult = "قبل الراوتر أمر 4G. جارٍ تطبيق 5G…"
        await authorize(current,freshWindow:true)
        do {
            try await current.setNR(nr, auto:nrAuto, after:accepted)
            guard startEpoch == epoch && current === api else { throw CancellationError() }
            remember(.nr,from:snapshot)
            auditNR = AuditSelection(bands:nr,automatic:nrAuto,nrSource:snapshot.nrSource)
            combinedResult = "قبل الراوتر أمري 4G و5G. راقب EN-DC الفعلي بعد استقرار الشبكة."
        } catch RouterError.staleReading {
            combinedResult = "قُبل أمر 4G. لم يُرسل أمر 5G لأن القراءة تغيّرت أو انتهت صلاحيتها. راجع القناعين قبل إعادة المحاولة."
        } catch {
            await expireIfNeeded(error,on:current)
            if current === api {
                combinedResult = "تم قبول أمر 4G؛ لم يتأكد أمر 5G. راجع الحالة قبل إعادة المحاولة. " + error.localizedDescription
            }
        }
        guard mayContinueAdvanced(current,epoch:startEpoch), !Task.isCancelled else { return }
        expectRadioReadback()
        await refreshStatus(current)
    }
    private func recordTelemetry(_ snapshot:[String:String], at date:Date, readStartedAt:Date? = nil) {
        updateBandVerification(snapshot)
        if probing, let measuringContext,
           GameContext(snapshot).map({ !measuringContext.materiallyMatches($0) }) ?? false {
            stopProbe()
            probeMessage = "تغيّر الوضع أو الحامل أثناء القياس. لم تُحفظ النتيجة."
        }
        if gamingBusy { gamingContextCheck?() }
        cellLog.record(snapshot,at:date)
        traffic.record(snapshot,at:date,updatePeaks:!gamingBusy)
        signalHistory.append(SignalSample(fields:snapshot,date:date))
        if signalHistory.count > 120 { signalHistory.removeFirst(signalHistory.count-120) }
        let reading = NeighborReading(fields:snapshot,at:date)
        neighborReading = reading
        neighborLog.record(reading)
        if let start = scanStartedAt, let deadline = scanUntil {
            if date >= deadline { finishScan() }
            else if let readStartedAt, readStartedAt >= start {
                noteNeighbor(reading)
                neighborScan.record(reading)
            }
        }
    }
    private func pauseAdvanced() {
        traffic.pause(); stopProbe(); gamingStop?()
        if scanUntil != nil {
            scanTask?.cancel(); scanTask = nil; scanStartedAt = nil; scanUntil = nil
            scanFinished = false
        }
    }
    private func resetAdvanced() {
        bandVerification = nil
        bandResult = ""; combinedResult = ""; restartResult = ""
        pauseAdvanced()
        prior = nil; cellLog = CellLog(); gameRecords = []
        traffic = TrafficMeter(); signalHistory = []; capabilities = RouterCapabilities()
        neighborScan = NeighborLog(); scanFinished = false
        neighborReading = nil; neighborLog = NeighborLog()
        administration = nil; administrationMessage = ""
        probeSamples = []; probeMessage = ""; advancedResult = ""; lastAdvancedCommand = nil; auditLTE = nil; auditNR = nil
    }
    func resetPeaks() { traffic.resetPeak() }
    func resetHistory() { signalHistory.removeAll(); cellLog = CellLog() }
    private var collectedNeighbors: [NeighborLog.Entry] {
        neighborScan.entries.filter { neighborReading?.couldBeServing($0.cell) != true }
    }
    var neighbors: [NeighborCell] { NeighborCell.sort(collectedNeighbors.map(\.cell)) }
    var scanEvidenceFresh: Bool {
        scanFinished && (scanFinishedAt.map { (0...60).contains(Date().timeIntervalSince($0)) } ?? false)
    }
    var displayedNeighborRows: [CellRow] {
        if scanUntil != nil || scanEvidenceFresh {
            return collectedNeighbors.flatMap { CellRow.nearby([$0.cell],at:$0.last) }
        }
        return CellRow.nearby(neighborReading?.cells ?? [],at:neighborReading?.time)
    }
    func displayedNeighbor(_ id:String) -> NeighborCell? {
        if scanUntil != nil || scanEvidenceFresh {
            guard let cell = neighborScan.cell(for:id), neighborReading?.couldBeServing(cell) != true else { return nil }
            return cell
        }
        return neighborReading?.cells.first { $0.id == id }
    }
    var canScanNeighbors: Bool { foreground && wifiAvailable && connected != nil && !busy && readingFresh }
    func canLockNeighbor(_ id:String, at date:Date = Date()) -> Bool {
        guard canApply, let reading = neighborReading, reading.state == .available,
              reading.isFresh(at:date), displayedNeighbor(id)?.isLockable == true else { return false }
        return reading.cells.contains { $0.id == id && $0.isLockable }
    }
    func startScan() {
        guard canScanNeighbors, scanUntil == nil else { return }
        let start = Date()
        note(.neighbor,.checking)
        neighborScan = NeighborLog()
        scanFinished = false
        scanStartedAt = start
        scanUntil = start.addingTimeInterval(18)
        #if DEBUG && targetEnvironment(simulator)
        if CommandLine.arguments.contains("-offline-radio") && CommandLine.arguments.contains("-neighbor-scan-fixture") {
            Task { [weak self] in
                for row in ["500,160,-10,-87,19","38650,320,-13,-95,22"] {
                    do { try await Task.sleep(for:.milliseconds(850)) } catch { return }
                    guard let self, self.scanStartedAt == start else { return }
                    let time = Date()
                    self.fields["ngbr_cell_info"] = "1300,30,-11,-91,11;" + row
                    self.lastUpdate = time
                    self.recordTelemetry(self.fields,at:time,readStartedAt:time)
                }
            }
        } else {
            Task { [weak self] in await self?.refresh() }
        }
        #else
        Task { [weak self] in await self?.refresh() }
        #endif
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(18)) } catch { return }
            guard !Task.isCancelled, let self, self.scanStartedAt == start else { return }
            self.finishScan()
        }
    }
    private func noteNeighbor(_ reading:NeighborReading) {
        switch reading.state {
        case .notReported, .empty, .noLTE: note(.neighbor,.missingField)
        case .unknownServing, .unrecognized, .unavailable: note(.neighbor,.unknownData)
        case .available, .servingOnly: note(.neighbor,.fresh)
        }
    }
    func finishScan() {
        scanTask?.cancel(); scanTask = nil; scanStartedAt = nil; scanUntil = nil; scanFinished = true; scanFinishedAt = Date()
    }
    func readAdministration() async {
        guard let current = api, foreground, wifiAvailable, !needsRecoveryProof, connected != nil, !refreshing, !busy else {
            if connected == nil || api == nil {
                administrationMessage = "اتصل بالراوتر أولًا لقراءة إعدادات الإدارة."
            } else if !wifiAvailable {
                administrationMessage = "لا توجد شبكة Wi-Fi محلية. اتصل بواي فاي الراوتر ثم أعد قراءة الإعدادات."
            } else if needsRecoveryProof {
                administrationMessage = "جلسة الإدارة غير مؤكدة بعد. انتظر استعادة القراءة ثم أعد قراءة الإعدادات."
            } else if busy || refreshing {
                administrationMessage = "عملية جارية الآن. انتظر انتهاءها ثم أعد قراءة الإعدادات."
            }
            return
        }
        let original = epoch
        beginRefreshing()
        administrationMessage = "جارٍ قراءة إعدادات الراوتر…"
        defer { endRefreshing() }
        do {
            let values = try await current.administration()
            guard current === api, foreground, epoch == original, !Task.isCancelled else { return }
            administration = RouterAdministration(fields:values,at:Date())
            administrationMessage = values.values.contains(where:{ !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty })
                ? "الحقول أدناه من آخر قراءة."
                : "لم يبلّغ الراوتر عن حقول الإدارة المطلوبة."
        } catch {
            guard current === api, foreground, epoch == original else { return }
            administrationMessage = "تعذّرت قراءة إعدادات الإدارة. القيم السابقة تظل مؤرخة إن وجدت."
            await expireIfNeeded(error,on:current)
            guard current === api, foreground, epoch == original else { return }
            if case RouterError.noSession = error { administrationMessage = error.localizedDescription }
        }
    }
    var canRestart:Bool { canApply && capabilities.reboot }
    /// Why the advanced controls are disabled, or nil when they are
    /// usable. One shared reason instead of silent grey buttons.
    var applyHint:String? { blockedHint(before:"استخدام عناصر التحكم",restart:false) }
    var restartHint:String {
        blockedHint(before:"إعادة التشغيل",restart:true)
            ?? capabilities.restartEvidence + " · يلزم تأكيدك قبل الإرسال"
    }
    private func blockedHint(before:String,restart:Bool) -> String? {
        if connected == nil { return "اتصل بالراوتر أولًا قبل " + before }
        if restart && capabilities.serviceRead == .expired { return ServiceRead.expired.label }
        if needsRecoveryProof { return "يلزم تأكيد جلسة الإدارة قبل " + before }
        if !targetVerified { return "يلزم تأكيد طراز MC801A" }
        if restart && !capabilities.reboot { return capabilities.restartEvidence }
        if busy || refreshing { return "انتظر انتهاء العملية الجارية" }
        if !canApply { return "يلزم اتصال وقراءة حديثة قبل التأكيد" }
        return nil
    }
    func discoverAdvanced() async {
        if let block = gamingWriteBlockMessage { advancedResult = block; return }
        guard let current = api, canApply, !Task.isCancelled else { return }
        let original = epoch; busy = true; stopPolling()
        // Polling stops for the scan, so scan/probe timers must not
        // keep judging frozen readings as if they were live.
        pauseAdvanced()
        // Keep the known capabilities visible during the scan; the
        // result merges into them unless the scan completes fully.
        advancedResult = "جارٍ فحص واجهة الفيرموير للقراءة فقط…"
        note(.capability,.checking)
        defer {
            busy = false
            startPolling(immediate:!ready)
        }
        do {
            let detected = try await current.discoverCapabilities()
            guard foreground, current === api, original == epoch else { return }
            capabilities = detected
            advancedResult = detected.inspected
                ? "اكتمل الفحص بالقراءة فقط. يلزم تأكيد كل أمر على حدة."
                : RouterError.capabilityReadFailed.localizedDescription
            note(.capability,detected.inspected ? .fresh : .incompleteEvidence)
        } catch {
            guard foreground, current === api, original == epoch else { return }
            // A logout envelope/403 while reading service.js is a
            // session expiry diagnosis, not a pending scan: record it
            // (keeping any capabilities already proven) before the
            // recovery path re-logins.
            if case RouterError.noSession = error { capabilities.serviceRead = .expired }
            await expireIfNeeded(error,on:current)
            guard foreground, current === api, original == epoch else { return }
            advancedResult = error.localizedDescription
            note(.capability,DiagnosticState.from(error))
        }
    }
    func runProbe(_ kind:ProbeKind = .icmp,label:String = "") {
        guard ready, !probing, !gamingBusy else { return }
        measuringContext = GameContext(fields)
        probeSamples = []; probing = true; probeKind = kind; probeMessage = ""
        probeGeneration += 1
        let generation = probeGeneration
        let original = epoch
        probeTask = Task { [weak self] in
            #if !os(macOS)
            let interface = kind == .icmp ? await NetworkProbe.wifiInterface() : nil
            #endif
            guard let self, !Task.isCancelled, self.epoch == original && self.probeGeneration == generation, self.foreground else { self?.finishProbe(generation); return }
            #if os(macOS)
            guard let sample = self.simulatedSample else { self.stopProbe(); return }
            #else
            if kind == .icmp && interface == nil {
                self.probeMessage = "لم تتوفر واجهة Wi-Fi لإرسال ICMP."
                self.finishProbe(generation); return
            }
            #endif
            for sequence in 0..<10 {
                guard !Task.isCancelled, self.epoch == original && self.probeGeneration == generation, self.foreground else { self.finishProbe(generation); return }
                let value: Double?
                let result: EchoResult
                #if os(macOS)
                result = sample(sequence)
                #else
                if let interface { result = await NetworkProbe.echo(interface:interface,sequence:UInt16(sequence)) }
                else { result = await NetworkProbe.sample() }
                #endif
                do {
                    guard !Task.isCancelled, self.epoch == original && self.probeGeneration == generation, self.foreground else { self.finishProbe(generation); return }
                    switch result {
                    case .reply(let ms): value = ms
                    case .timeout: value = nil
                    case .unavailable:
                        // Partial samples are not a result.
                        self.probeSamples = []
                        self.probeMessage = kind == .tcp ? "اتصال TCP غير متاح، لم يُحسب كفقد." : "لم يتمكن الجهاز من إرسال أو استقبال ICMP. استخدم TCP للمقارنة."
                        self.finishProbe(generation); return
                    case .cancelled:
                        self.finishProbe(generation); return
                    }
                }
                guard !Task.isCancelled, self.epoch == original && self.probeGeneration == generation, self.foreground else { self.finishProbe(generation); return }
                self.probeSamples.append(value)
                #if os(macOS)
                await Task.yield()
                #else
                do { try await Task.sleep(for:.milliseconds(400)) } catch { return }
                #endif
            }
            guard !Task.isCancelled, self.epoch == original && self.probeGeneration == generation else { self.finishProbe(generation); return }
            guard self.ready,
                  GameContext(self.fields).map({ self.measuringContext?.materiallyMatches($0) ?? true }) ?? (self.measuringContext == nil) else {
                self.stopProbe()
                self.probeMessage = "تعذّر تأكيد الحالة النهائية."
                return
            }
            if !self.saveGame(GameRecord(kind:kind,context:self.measuringContext,label:label,samples:self.probeSamples)) {
                self.probeMessage = "اكتمل القياس لكن تعذّر حفظه في سجل هذا الراوتر."
            }
            if kind == .icmp && self.probeSamples.compactMap({$0}).isEmpty {
                self.probeMessage = "لم تصل ردود ICMP؛ قد يحجبها المشغل أو الوجهة."
            }
            self.finishProbe(generation)
        }
    }
    private func finishProbe(_ generation:Int) {
        // A cancelled probe resumes late (its network waits ignore
        // cancellation); it must not clear a newer probe's state.
        guard probeGeneration == generation else { return }
        probing = false; probeTask = nil
    }
    func stopProbe() {
        probeGeneration += 1
        probeTask?.cancel(); probeTask = nil; probing = false
    }
    private func mayContinueAdvanced(_ current:RouterAPI, epoch original:Int) -> Bool {
        foreground && epoch == original && api === current
    }
    private func expireIfNeeded(_ error:Error, on current:RouterAPI) async {
        guard current === api else { return }
        // An identity mismatch is not a dropped session: never
        // auto-re-login against a device that stopped matching the
        // verified identity. Disconnect like the refresh path does.
        if case RouterError.incompatibleDevice = error {
            await endSession(current)
            return
        }
        switch error {
        case is URLError, RouterError.activationInterrupted: interruptReading()
        default: break
        }
        // Only end the connection when the transport session is actually
        // gone. A session-flavoured error while the session is still alive
        // (for example a rejected write the router answered) interrupts
        // reading for re-proof instead of disconnecting the user; the
        // next poll re-proves identity or re-logins automatically.
        let valid = await current.hasSession()
        guard current === api else { return }
        if !valid {
            // A dropped session is recoverable: re-login once (capped,
            // and never against a duplicate/locked/wrong-password
            // block) and re-prove identity on the next poll instead of
            // disconnecting the user outright.
            if consecutiveRecoveries < 3 {
                guard foreground, !Task.isCancelled else { interruptReading(); return }
                consecutiveRecoveries += 1
                publishesSinceRecovery = 0
                do {
                    try await current.recoverSession()
                    guard current === api else { return }
                    interruptReading()
                    return
                } catch {
                    guard current === api else { return }
                    await endSession(current,expired:true)
                    message = error.localizedDescription
                    return
                }
            }
            await endSession(current,expired:true)
        }
        else if DiagnosticState.from(error) == .session { interruptReading() }
    }
    private func endSession(_ current:RouterAPI,expired:Bool = false) async {
        // A stale recovery must never tear down a newer connection.
        guard api === current else { return }
        stopPolling()
        consecutiveRecoveries = 0; publishesSinceRecovery = 0
        epoch += 1
        connected = nil; api = nil; details = [:]; fields = [:]; lastUpdate = nil
        resetAdvanced()
        if expired {
            capabilities = RouterCapabilities(serviceRead:.expired)
            note(.connection,.session)
        }
        message = expired ? "انتهت جلسة الراوتر. اضغط اتصال للعودة." : "يلزم الاتصال بالراوتر مجددًا."
        await current.disconnect()
    }

    private func restartRouter(_ current:RouterAPI,epoch original:Int) async {
        let identityKeys = ["model_name","product_name","hardware_version","software_version","wa_inner_version","web_version"]
        let expected = details.filter { identityKeys.contains($0.key) && !$0.value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
        var accepted = false
        restartResult = "جارٍ إرسال طلب إعادة التشغيل…"
        do {
            try await current.reboot()
            accepted = true
        } catch {
            guard mayContinueAdvanced(current,epoch:original) else {
                restartResult = "توقفت المتابعة بسبب تغير الاتصال. اتصل بالجهاز مجددًا للتحقق."
                return
            }
            let failure = error as? RestartDispatchFailure
            let cause = failure?.cause ?? error
            let state = DiagnosticState.from(cause)
            // busy has blocked writes since confirmation. A dispatched reboot
            // consumes trust even if its response is lost or cancelled.
            if failure?.dispatched == true {
                trust = .recovering
                fields = [:]; lastUpdate = nil
                if state == .session { await endSession(current,expired:true) }
            } else {
                await expireIfNeeded(cause,on:current)
            }
            guard failure?.dispatched == true else {
                restartResult = "لم يُرسل طلب إعادة التشغيل: " + cause.localizedDescription
                note(.restart,state == .session || state == .unannounced ? state : .blocked)
                return
            }
            if state == .session || state == .refused || cause is CancellationError {
                restartResult = cause.localizedDescription
                note(.restart,state)
                return
            }
            // The single request was submitted, but its outcome is unknown.
            note(.restart,.unconfirmed)
        }
        guard mayContinueAdvanced(current,epoch:original) else {
            restartResult = "توقفت المتابعة بسبب تغير الاتصال. اتصل بالجهاز مجددًا للتحقق."
            return
        }
        trust = .recovering
        fields = [:]; lastUpdate = nil
        restartResult = accepted ? "قُبل الطلب. جارٍ انتظار عودة الراوتر…" : "لم يصل تأكيد للطلب. جارٍ فحص عودة القراءة…"
        note(.restart,.waiting)
        var observedTransportOutage = false
        let deadline = Date().addingTimeInterval(42)
        for _ in 0..<14 {
            guard Date() < deadline else { break }
            #if os(macOS)
            await Task.yield()
            #else
            do { try await Task.sleep(for:.seconds(2)) } catch { break }
            #endif
            guard mayContinueAdvanced(current,epoch:original), !Task.isCancelled else {
                restartResult = "توقفت المتابعة بسبب تغير الاتصال. اتصل بالجهاز مجددًا للتحقق."
                return
            }
            do {
                let values = try await current.status()
                let time = Date()
                guard mayContinueAdvanced(current,epoch:original) else { continue }
                guard observedTransportOutage else { continue }
                let observed = try await current.info(retryingAfterInterruption:true)
                guard mayContinueAdvanced(current,epoch:original) else { continue }
                // Compare fields present on both sides; a transiently
                // missing field keeps the wait going instead of
                // ending the session, a differing field does not.
                let present = expected.filter { observed[$0.key] != nil }
                if ["model_name","wa_inner_version"].contains(where:{ expected[$0] != nil && observed[$0] == nil })
                    || present.isEmpty {
                    continue
                }
                guard !expected.isEmpty, RouterProtocol.isTarget(observed),
                      present.allSatisfy({ observed[$0.key] == $0.value }) else {
                    throw RouterError.incompatibleDevice
                }
                details = observed
                // Identity matched the pre-restart router above and the
                // status read carried no explicit session denial.
                // A contrary loginfo makes publishStatus refuse and
                // interrupt; announcing a return then would be false.
                guard publishStatus(values,at:time,sessionProven:true) else { continue }
                restartResult = "عادت قراءة الراوتر بعد انقطاع الاتصال."
                note(.restart,.returned)
                return
            } catch RouterError.incompatibleDevice {
                guard mayContinueAdvanced(current,epoch:original) else { continue }
                await endSession(current)
                restartResult = "عاد الرد، لكن لم تتطابق معلومات الجهاز المحفوظ. أعد الاتصال يدويًا."
                note(.restart,.unknownData)
                return
            } catch RouterError.noSession {
                guard mayContinueAdvanced(current,epoch:original) else { continue }
                await endSession(current)
                restartResult = "انتهت جلسة الإدارة أثناء المتابعة. اضغط اتصال للتحقق من عودة الراوتر."
                note(.restart,.session)
                return
            } catch let transport as URLError where [
                .cannotConnectToHost,.cannotFindHost,.networkConnectionLost,.notConnectedToInternet,.timedOut
            ].contains(transport.code) {
                observedTransportOutage = true
            } catch {
                // An HTTP response without valid telemetry is not a transport outage.
                continue
            }
        }
        if mayContinueAdvanced(current,epoch:original) {
            restartResult = observedTransportOutage ? "انتهت المهلة قبل عودة قراءة الراوتر." : "لم يتأكد حدوث إعادة التشغيل؛ لم يُرصد انقطاع في النقل."
            note(.restart,observedTransportOutage ? .timeout : .unconfirmed)
        } else {
            restartResult = "توقفت المتابعة بسبب تغير الاتصال. اتصل بالجهاز مجددًا للتحقق."
        }
    }

    func applyAdvanced(_ command:AdvancedCommand, router:UUID, confirmedEpoch:Int, observedLTE:String? = nil, observedNeighbor:String? = nil, nrSource:NRLockSource? = nil) async {
        if let block = gamingWriteBlockMessage {
            advancedResult = block
            return
        }
        // Reserve the operation from entry: discovery/re-read below
        // must not let another write start and finish in between.
        guard !advancedInFlight else {
            advancedResult = "لم يُرسل الطلب: توجد عملية جارية. انتظر انتهاءها ثم أعد التأكيد."
            return
        }
        advancedInFlight = true
        defer { advancedInFlight = false }
        // Every early exit writes its reason; a confirmed tap must
        // never appear to do nothing.
        guard confirmedEpoch == epoch else {
            advancedResult = "لم يُرسل الطلب: تغيّرت القراءة أو انتهت صلاحية التأكيد. راجع الحالة ثم أعد التأكيد."
            return
        }
        guard let current = api, connected?.id == router else {
            advancedResult = "لم يُرسل الطلب: لا يوجد اتصال مؤكد بهذا الراوتر. اتصل ثم أعد التأكيد."
            return
        }
        guard ready else {
            advancedResult = busy
                ? "لم يُرسل الطلب: توجد عملية جارية. انتظر انتهاءها ثم أعد التأكيد."
                : "لم يُرسل الطلب: انتظر اكتمال قراءة حديثة مؤكدة من الراوتر، ثم أعد التأكيد."
            return
        }
        let original = epoch
        while refreshing {
            do { try await Task.sleep(for:.milliseconds(80)) } catch {
                advancedResult = "لم يُرسل الطلب: أُلغيت المتابعة أثناء انتظار القراءة. راجع الحالة ثم أعد التأكيد."
                return
            }
            guard foreground, epoch == original, current === api, !busy else {
                advancedResult = busy
                    ? "لم يُرسل الطلب: بدأت عملية أخرى أثناء انتظار القراءة. انتظر انتهاءها ثم أعد التأكيد."
                    : "لم يُرسل الطلب: تغيّر الاتصال أثناء انتظار القراءة. راجع الحالة ثم أعد التأكيد."
                return
            }
        }
        guard canApply, epoch == original, current === api, !Task.isCancelled else {
            advancedResult = "لم يُرسل الطلب: تغيّرت القراءة أو لم تعد حديثة. راجع الحالة ثم أعد التأكيد."
            return
        }
        var observedNR:NRLockTarget?
        if case .nrCell(let pci,let channel,let band,_,false) = command {
            guard let nrSource else { advancedResult = RouterError.changedNRCell.localizedDescription; return }
            if case .current(let target) = nrSource {
                guard NRLockTarget(fields) == target, target.matches(pci:pci,channel:channel,band:band) else {
                    advancedResult = RouterError.changedNRCell.localizedDescription
                    return
                }
                observedNR = target
            }
        }
        if let observedNeighbor, case .lteCell(let pci,let channel,false) = command,
           (observedNeighbor != "\(channel)-\(pci)" || !canLockNeighbor(observedNeighbor)) {
            advancedResult = "لم يُرسل القفل. أعد قراءة الخلية المجاورة ثم راجعها."
            return
        }
        if let observedLTE, case .lteCell(let pci,let channel,false) = command {
            let cells = MeasuredCell.current(fields)
            let radio = RadioSnapshot(fields:fields)
            let primaryConfirmed = RadioNumber.ltePCIIsUnambiguous(fields["lte_pci"])
            let secondary = radio.secondary.filter { $0.pci == String(pci) && $0.channel == String(channel) }
            let secondaryConfirmed = secondary.count == 1 && RadioNumber.ltePCIIsUnambiguous(secondary.first?.pciRaw)
            guard cells.contains(where: {
                $0.id == observedLTE && !$0.nr && $0.active && $0.identified && $0.pci == pci && $0.channel == channel
                    && ($0.secondary ? secondaryConfirmed : primaryConfirmed)
            }) else {
                advancedResult = "لم يُرسل القفل. تغيّرت قراءة الخلية أو لم تتأكد صيغة PCI."
                return
            }
        }
        guard let device = connected?.id else {
            advancedResult = "لم يُرسل الطلب: لا يوجد راوتر متصل. اتصل ثم أعد التأكيد."
            return
        }
        // Every advanced command is capability-gated. A confirmed tap
        // must not die on an unscanned interface: discover first if
        // capabilities were never checked, then re-validate the
        // confirmation below.
        if capabilities.serviceRead == .pending { await discoverAdvanced() }
        if !canApply, current === api, connected?.id == router {
            // Discovery may outlast the fresh-reading window and its
            // defer restarts polling, so a poll refresh can already
            // be running; wait for it instead of failing the guard.
            for _ in 0..<2 {
                while refreshing || busy, current === api, connected?.id == router {
                    do { try await Task.sleep(for:.milliseconds(80)) } catch { break }
                }
                if canApply || current !== api || connected?.id != router { break }
                await refresh()
            }
        }
        guard confirmedEpoch == epoch, current === api, connected?.id == router, canApply else {
            advancedResult = "لم يُرسل الطلب: تغيّرت القراءة أثناء فحص توافق الفيرموير. راجع الحالة ثم أعد التأكيد."
            return
        }
        // Discovery/re-read may have changed the observed cell;
        // the lock must still match the latest reading.
        if let observedNeighbor, case .lteCell(let pci,let channel,false) = command,
           (observedNeighbor != "\(channel)-\(pci)" || !canLockNeighbor(observedNeighbor)) {
            advancedResult = "لم يُرسل القفل. أعد قراءة الخلية المجاورة ثم راجعها."
            return
        }
        if case .nrCell(let pci,let channel,let band,_,false) = command,
           case .current(let target) = nrSource,
           NRLockTarget(fields) != target || !target.matches(pci:pci,channel:channel,band:band) {
            advancedResult = RouterError.changedNRCell.localizedDescription
            return
        }
        let snapshot = PreviousSettings(router:device,epoch:epoch,fields:fields)
        busy = true; stopPolling(); pauseAdvanced()
        // Consume all old confirmations before authorizing the single reboot.
        if command == .reboot && capabilities.reboot { epoch += 1 }
        let dispatchEpoch = epoch
        await authorize(current)
        lastAdvancedCommand = nil
        advancedResult = "جارٍ تنفيذ الطلب المؤكد…"
        defer { busy = false; startPolling(immediate:command != .reboot || lastUpdate == nil) }
        guard mayContinueAdvanced(current,epoch:dispatchEpoch) else {
            advancedResult = "لم يُرسل الطلب: تغيّر الاتصال أثناء التحضير. راجع الحالة ثم أعد التأكيد."
            return
        }
        if command == .reboot {
            guard capabilities.reboot else {
                restartResult = "لم يُرسل طلب إعادة التشغيل. " + capabilities.restartEvidence
                note(.restart,.blocked)
                advancedResult = restartResult
                return
            }
            advancedResult = ""
            await restartRouter(current,epoch:dispatchEpoch)
            return
        }
        do {
            switch command {
            case .mode(let mode): try await current.setNetworkMode(mode)
            case .dns(let dns):
                try await current.setDNS(dns) {
                    await self.mayContinueAdvanced(current, epoch:original)
                }
            case .lteCell(let pci,let channel,let clear):
                try await current.setLTECell(pci:pci,channel:channel,clear:clear)
            case .nrCell(let pci,let channel,let band,let scs,let clear):
                try await current.setNRCell(pci:pci,channel:channel,band:band,scs:scs,clear:clear,observed:observedNR)
            case .bridge(let enabled): try await current.setBridge(enabled)
            case .wan(let connect): try await current.connectWAN(connect)
            case .reboot: break
            case .resetBands:
                guard !NRMaskReading(RadioSnapshot(fields:fields)).conflictDetected else {
                    advancedResult = "لم يُرسل الطلب. تعارضت قراءات وضع الشبكة أو قناع 5G."
                    return
                }
                if bandVerification != nil { bandResult = "" }
                bandVerification = nil
                auditLTE = nil; auditNR = nil
                let confirmed = fields
                // A generation whose reported mask already equals the
                // automatic list is not resent, exactly like a manual
                // apply; an unknown mask is still sent.
                let lteChanged = !BandChoice.auto.matchesConfigured(nr:false,fields:fields)
                let nrChanged = !BandChoice.auto.matchesConfigured(nr:true,fields:fields)
                guard lteChanged || nrChanged else {
                    advancedResult = "قناعا 4G و5G على التلقائي أصلًا؛ لم يُرسل أي أمر."
                    return
                }
                try await current.requireBands(lte:lteChanged,nr:nrChanged)
                let detected = try await current.requireReadbackCapabilities()
                guard mayContinueAdvanced(current,epoch:original) else { throw CancellationError() }
                capabilities = detected
                guard await refreshForBandWrite(current,original:original,confirmed:confirmed)
                else { throw RouterError.staleReading }
                // Re-check after the re-read: the mask may have landed
                // on automatic while capabilities were discovered.
                let sendLTE = lteChanged && !BandChoice.auto.matchesConfigured(nr:false,fields:fields)
                let sendNR = nrChanged && !BandChoice.auto.matchesConfigured(nr:true,fields:fields)
                guard sendLTE || sendNR else {
                    advancedResult = "قناعا 4G و5G على التلقائي أصلًا؛ لم يُرسل أي أمر."
                    return
                }
                await authorize(current)
                var accepted:RouterAPI.LTEAcceptance?
                if sendLTE {
                    accepted = try await current.setLTE([],auto:true)
                    guard mayContinueAdvanced(current,epoch:original) else { throw CancellationError() }
                    expectRadioReadback()
                    remember(.lte,from:snapshot)
                    auditLTE = AuditSelection(bands:[],automatic:true)
                }
                if sendNR {
                    await authorize(current,freshWindow:sendLTE)
                    do {
                        try await current.setNR([],auto:true,after:accepted)
                        guard mayContinueAdvanced(current,epoch:original) else { throw CancellationError() }
                        remember(.nr,from:snapshot)
                        auditNR = AuditSelection(bands:[],automatic:true,nrSource:snapshot.nrSource)
                    } catch RouterError.staleReading where sendLTE {
                        advancedResult = "قُبل أمر 4G التلقائي. لم يُرسل أمر 5G لأن القراءة تغيّرت أو انتهت صلاحيتها. راجع القناعين."
                        fields = [:]; lastUpdate = nil
                        return
                    } catch where sendLTE {
                        await expireIfNeeded(error,on:current)
                        advancedResult = "قُبل تلقائي 4G، لم يتأكد تلقائي 5G. راجع القناع قبل التكرار."
                        fields = [:]; lastUpdate = nil
                        return
                    }
                }
            }
            guard original == epoch && current === api else { throw CancellationError() }
            if case .mode = command { remember(.mode,from:snapshot) }
            lastAdvancedCommand = command
            advancedResult = "قُبل الطلب من الراوتر. تُعرض نتيجة التحقق بعد القراءة."
        } catch {
            await expireIfNeeded(error,on:current)
            if current === api {
                advancedResult = "لم يتأكد الطلب: " + error.localizedDescription
            }
        }
        if lastAdvancedCommand != nil { fields = [:]; lastUpdate = nil }
        traffic.pause()
    }

}

struct BandChoice: Equatable {
    private(set) var values: Set<Int> = []
    private(set) var automatic = false
    private(set) var restoreSource:NRMaskSource?
    init(values: Set<Int> = [], automatic: Bool = false,restoreSource:NRMaskSource? = nil) {
        self.values = automatic ? [] : values; self.automatic = automatic
        self.restoreSource = restoreSource
    }
    var valid: Bool { automatic || !values.isEmpty }
    var encoded: String { automatic ? "AUTO" : values.sorted().map { String($0) }.joined(separator:",") }
    func title(_ nr: Bool) -> String {
        if automatic { return "تلقائي" }
        return values.sorted().map { (nr ? "n" : "B") + String($0) }.joined(separator:" + ")
    }
    // True only when the router-reported configured mask is known and
    // already equals this choice; unknown masks are never claimed
    // unchanged, so the command is still sent.
    func matchesConfigured(nr:Bool,fields:[String:String]) -> Bool {
        guard valid, let configured = BandAudit.configured(RadioSnapshot(fields:fields),nr:nr) else { return false }
        let wanted = automatic ? Set(nr ? RouterProtocol.nrAutoBands : RouterProtocol.lteBands) : values
        return configured == wanted
    }
    mutating func toggle(_ value: Int) {
        restoreSource = nil
        automatic = false
        if !values.insert(value).inserted { values.remove(value) }
    }
    static var auto: Self { Self(values:[], automatic:true) }
    static func saved(_ text:String, nr:Bool) -> Self {
        if text == "AUTO" { return .auto }
        let parts = text.components(separatedBy:",")
        let nums = parts.compactMap { Int($0) }
        guard nums.count == parts.count, Set(nums).isSubset(of:Set(nr ? RouterProtocol.nrBands : RouterProtocol.lteBands)) else { return Self() }
        return Self(values:Set(nums))
    }
}

struct BandDraft: Equatable {
    var isNR = false
    var lte = BandChoice()
    var nr = BandChoice()
    var current: BandChoice {
        get { isNR ? nr : lte }
        set { if isNR { nr = newValue } else { lte = newValue } }
    }
    static let ltePresets: [String:Set<Int>] = ["STC":[1,3,8,28,40],"Mobily":[1,3,20,38,41]]
    var presets: [String:Set<Int>] { isNR ? RouterProtocol.saudiNRCores : Self.ltePresets }
    /// Common bands in ascending order, matching the mockup grids.
    var common: [Int] { isNR ? [1,28,40,41,77,78] : [1,3,7,8,20,28,38,40,41] }
    var extras: [Int] { (isNR ? RouterProtocol.nrBands : RouterProtocol.lteBands).filter { !common.contains($0) } }
    var generation: String { isNR ? "5G" : "4G" }
    var bothReady: Bool { lte.valid && nr.valid }
}

struct BandRequest: Identifiable {
    let id = UUID()
    let router: UUID
    let draft: BandDraft
    let both: Bool
    let epoch: Int
}

/// One capability-discovery retry loop for every screen that needs
/// proven commands (home mode buttons, services, advanced controls).
/// discoverAdvanced is a no-op while busy or without a fresh
/// reading, so retry briefly instead of leaving the scan pending
/// until the manual check button is found.
struct CapabilityDiscovery: ViewModifier {
    @ObservedObject var store: RouterStore
    func body(content:Content) -> some View {
        content.task(id:store.connected?.id) {
            for _ in 0..<15 {
                guard !Task.isCancelled, store.connected != nil,
                      store.capabilities.serviceRead == .pending else { return }
                await store.discoverAdvanced()
                guard !Task.isCancelled, store.capabilities.serviceRead == .pending else { return }
                do { try await Task.sleep(nanoseconds:2_000_000_000) }
                catch { return }
            }
        }
    }
}
extension View {
    func capabilityDiscovery(_ store:RouterStore) -> some View {
        modifier(CapabilityDiscovery(store:store))
    }
}
