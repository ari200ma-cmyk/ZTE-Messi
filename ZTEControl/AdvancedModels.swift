import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

enum RadioNumber {
    static func double(_ raw: String?, range: ClosedRange<Double>) -> Double? {
        guard let raw, let n = Double(raw.trimmingCharacters(in: .whitespacesAndNewlines)), n.isFinite, range.contains(n) else { return nil }
        return n
    }
    static func uint(_ raw: String?) -> UInt64? {
        guard let raw else { return nil }
        return UInt64(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    static func hex(_ raw: String?) -> UInt64? {
        guard var raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if raw.hasPrefix("0x") { raw.removeFirst(2) }
        return UInt64(raw, radix: 16)
    }
}

/// Honest display text for raw router fields: an empty operator is
/// absent, and a non-numeric temperature field is not a temperature.
enum RouterFieldText {
    /// Router-reported text is untrusted display data wherever it
    /// lands (home provider title, settings rows): strip control
    /// and bidi characters so it cannot reorder the UI around it,
    /// and cap its length like administration DetailRow values.
    static func displayText(_ raw:String?) -> String? {
        guard let raw else { return nil }
        let bidi:Set<UInt32> = [0x061C,0x200E,0x200F,0x202A,0x202B,0x202C,0x202D,0x202E,0x2066,0x2067,0x2068,0x2069]
        let scalars = raw.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !bidi.contains($0.value)
        }
        let result = String(String.UnicodeScalarView(scalars))
            .trimmingCharacters(in:.whitespacesAndNewlines)
        return result.isEmpty ? nil : String(result.prefix(100))
    }
    static func provider(_ fields:[String:String]) -> String? {
        [fields["network_provider_fullname"],fields["network_provider"]]
            .compactMap { displayText($0) }.first
    }
    static func temperature(_ raw:String?) -> String? {
        RadioNumber.double(raw,range:-20...120).map { technicalNumber($0) + " °C" }
    }
    static func duration(_ seconds:UInt64?) -> String? {
        seconds.map { String(format:"%llu:%02llu:%02llu",$0/3600,($0/60)%60,$0%60) }
    }
    static func dnsBadge(_ fields:[String:String]) -> String? {
        switch fields["dns_mode"]?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() {
        case "auto": return "DNS تلقائي"
        case "manual":
            let primary = fields["prefer_dns_manual"]?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            return DNSChoice(primary:primary,secondary:"",automatic:false) == nil
                ? "DNS يدوي · العنوان غير مبلّغ" : "الحالي: " + primary
        default: return nil
        }
    }
    // Raw router enum fields, translated like roaming/modemState:
    // a known value becomes Arabic, anything else is absent ("—")
    // rather than leaking firmware vocabulary into the UI.
    private static func normalized(_ raw:String?) -> String? {
        guard let value = raw?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased(),
              !value.isEmpty else { return nil }
        return value
    }
    static func pppStatus(_ raw:String?) -> String? {
        switch normalized(raw) {
        case "ppp_connected","connected": return "متصل"
        case "ppp_disconnected","disconnected": return "غير متصل"
        case "ppp_connecting","connecting": return "جارٍ الاتصال"
        case "ppp_disconnecting","disconnecting": return "جارٍ قطع الاتصال"
        default: return nil
        }
    }
    static func dnsMode(_ raw:String?) -> String? {
        switch normalized(raw) {
        case "auto": return "تلقائي"
        case "manual": return "يدوي"
        default: return nil
        }
    }
    static func networkType(_ raw:String?) -> String? {
        switch normalized(raw)?.uppercased() {
        case "LTE","4G","ONLY_LTE","4G LTE": return "الجيل الرابع (4G)"
        case "LTE+","4G+","LTE-A","LTE_CA": return "الجيل الرابع المتقدم (4G+)"
        case "SA","NR5G-SA","NR5G_SA","5G-SA","5G SA","5G_SA","SA-5G","NR-SA","5GSA":
            return "الجيل الخامس المستقل (5G SA)"
        case "ENDC","EN-DC","LTE-NSA","5G NSA","5G_NSA","5G-NSA","NR5G-NSA","NR5G_NSA","NSA",
             "LTE+NR","LTE+5G","LTE+NR5G","4G+5G","5G+4G","NSA-5G","5GNSA","NR-NSA","LTE/NR","5G/LTE":
            return "الجيل الخامس غير المستقل (5G NSA)"
        case "5G","NR5G","NR": return "الجيل الخامس (5G)"
        case "5G+": return "الجيل الخامس (5G+)"
        case "WCDMA","3G","UMTS","HSPA","HSPA+","ONLY_WCDMA": return "الجيل الثالث (3G)"
        case "GSM","EDGE","2G","ONLY_GSM": return "الجيل الثاني (2G)"
        case "NO_SERVICE","NO SERVICE": return "لا خدمة"
        case "DISCONNECTED","OFFLINE": return "غير متصل"
        case "SEARCHING": return "جارٍ البحث عن شبكة"
        default: return nil
        }
    }
    static func connectionMode(_ raw:String?) -> String? {
        switch normalized(raw) {
        case "auto_dial","auto": return "اتصال تلقائي"
        case "manual_dial","manual": return "اتصال يدوي"
        default: return nil
        }
    }
    static func apnMode(_ raw:String?) -> String? {
        switch normalized(raw) {
        case "auto": return "تلقائي"
        case "manual": return "يدوي"
        default: return nil
        }
    }
    static func wifiCoverage(_ raw:String?) -> String? {
        switch normalized(raw) {
        case "short","short_mode": return "تغطية قصيرة"
        case "normal","normal_mode": return "تغطية عادية"
        case "long","long_mode": return "تغطية طويلة"
        default: return nil
        }
    }
    static func nrCellLock(_ raw:String?) -> String? {
        guard let raw else { return nil }
        let parts = raw.split(separator:",",omittingEmptySubsequences:false)
            .map { Int($0.trimmingCharacters(in:.whitespacesAndNewlines)) }
        guard parts.count == 4, let pci = parts[0], let channel = parts[1],
              let band = parts[2], let scs = parts[3] else { return nil }
        if pci == 0 && channel == 0 && band == 0 && scs == 0 { return "لا قفل" }
        guard (0...1007).contains(pci), (1...3279165).contains(channel),
              (1...1024).contains(band), [15,30,60,120,240].contains(scs) else { return nil }
        return "مقفل · PCI \(pci) · ARFCN \(channel) · n\(band) · SCS \(scs)"
    }
    /// PDP type is a firmware enum (IP / IPv6 / IPv4v6), never shown
    /// raw: a known value becomes Arabic, anything else is absent.
    static func pdpType(_ raw:String?) -> String? {
        switch normalized(raw)?.replacingOccurrences(of:" ",with:"") {
        case "ip","ipv4": return "IPv4 فقط"
        case "ipv6": return "IPv6 فقط"
        case "ipv4v6","ipv4/ipv6","ipv4+ipv6": return "IPv4 وIPv6 معًا"
        default: return nil
        }
    }
    static func wanMode(_ raw:String?) -> String? {
        switch normalized(raw)?.uppercased() {
        case "LTE_BRIDGE": return "وضع الجسر"
        case "PPP": return "وضع الراوتر (PPP)"
        default: return nil
        }
    }
}

struct TrafficMeter {
    private var previous: (date: Date, rx: UInt64?, tx: UInt64?)?
    private(set) var down: Double?
    private(set) var up: Double?
    private(set) var peakDown: Double?
    private(set) var peakUp: Double?
    private(set) var sessionRX: UInt64?
    private(set) var sessionTX: UInt64?
    private(set) var monthlyRX: UInt64?
    private(set) var monthlyTX: UInt64?
    private(set) var sessionSeconds: UInt64?
    mutating func record(_ f: [String:String], at date: Date, updatePeaks: Bool = true) {
        let rx = RadioNumber.uint(f["realtime_rx_bytes"])
        let tx = RadioNumber.uint(f["realtime_tx_bytes"])
        sessionRX = rx; sessionTX = tx
        monthlyRX = RadioNumber.uint(f["monthly_rx_bytes"])
        monthlyTX = RadioNumber.uint(f["monthly_tx_bytes"])
        let seconds = RadioNumber.uint(f["realtime_time"])
        if let seconds, let old = sessionSeconds, seconds < old { pause(); resetPeak() }
        sessionSeconds = seconds
        down = nil; up = nil
        if let old = previous {
            let elapsed = date.timeIntervalSince(old.date)
            if (0.5...10).contains(elapsed) {
                down = Self.rate(before:old.rx,after:rx,elapsed:elapsed)
                up = Self.rate(before:old.tx,after:tx,elapsed:elapsed)
            }
        }
        previous = (date,rx,tx)
        // Peaks describe ordinary use; a gaming/speed measurement
        // saturates the link on purpose and must not become the
        // stored peak (the caller passes updatePeaks: false then).
        if updatePeaks, let down { peakDown = max(peakDown ?? down,down) }
        if updatePeaks, let up { peakUp = max(peakUp ?? up,up) }
    }
    private static func rate(before: UInt64?, after: UInt64?, elapsed: Double) -> Double? {
        guard let before, let after, after >= before else { return nil }
        let value = Double(after-before)*8/elapsed/1_000_000
        return value.isFinite && value <= 100_000 ? value : nil
    }
    mutating func pause() { previous = nil; down = nil; up = nil }
    mutating func resetPeak() { peakDown = nil; peakUp = nil }
}

struct SignalSample: Identifiable {
    let id = UUID()
    let time: Date
    let lteRSRP: Double?
    let nrRSRP: Double?
    let lteSINR: Double?
    let nrSINR: Double?
    init(fields: [String:String], date: Date) {
        time = date
        let cells = MeasuredCell.current(fields).filter { $0.active && !$0.secondary }
        let lte = cells.first { !$0.nr }
        let nr = cells.first { $0.nr }
        lteRSRP = lte?.metrics[.rsrp]
        nrRSRP = nr?.metrics[.rsrp]
        lteSINR = lte?.metrics[.sinr]
        nrSINR = nr?.metrics[.sinr]
    }
}

struct TowerIdentity {
    let value: UInt64
    var eNodeB: UInt64 { value / 256 }
    var sector: UInt64 { value % 256 }
    init?(hex: String?) {
        guard let n = RadioNumber.hex(hex), n > 0, n <= 0x0FFFFFFF else { return nil }
        value = n
    }
}


extension RadioNumber {
    static func ltePCI(_ raw:String?) -> Int? {
        guard let text = raw?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased(), !text.isEmpty else { return nil }
        let digits = text.hasPrefix("0x") ? String(text.dropFirst(2)) : text
        guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        let isHex = text.hasPrefix("0x") || digits.utf8.contains { (97...102).contains($0) }
        guard let value = Int(digits,radix:isHex ? 16 : 10), (0...503).contains(value) else { return nil }
        return value
    }

    static func ltePCIIsUnambiguous(_ raw:String?) -> Bool {
        guard let pci = ltePCI(raw) else { return false }
        guard let oldHex = RadioNumber.hex(raw), oldHex <= 503 else { return true }
        return pci == Int(oldHex)
    }
}
struct NeighborCell: Identifiable, Equatable {
    let pci: Int
    let channel: Int
    let rsrp: Double?
    let rsrq: Double?
    let hasUnverifiedFormat: Bool
    // PCI radix ambiguity (decimal vs hex reading) only blocks locking:
    // the measurements themselves are still reported and still count
    // toward the best signal. It is kept separate from the wire-format
    // flag, which does suppress measurements.
    let pciRadixAmbiguous: Bool
    var isLockable: Bool {
        !hasUnverifiedFormat && !pciRadixAmbiguous && band != nil && (rsrp != nil || rsrq != nil)
    }
    var id: String { "\(channel)-\(pci)" }
    // 3GPP TS 36.101, table 5.7.3-1. Downlink EARFCN only.
    private static let downlink: [(band:Int, range:ClosedRange<Int>)] = [
        (1,0...599), (2,600...1199), (3,1200...1949), (4,1950...2399), (5,2400...2649), (6,2650...2749),
        (7,2750...3449), (8,3450...3799), (9,3800...4149), (10,4150...4749), (11,4750...4949),
        (12,5010...5179), (13,5180...5279), (14,5280...5379), (17,5730...5849), (18,5850...5999),
        (19,6000...6149), (20,6150...6449), (21,6450...6599), (22,6600...7399), (23,7500...7699),
        (24,7700...8039), (25,8040...8689), (26,8690...9039), (27,9040...9209), (28,9210...9659),
        (29,9660...9769), (30,9770...9869), (31,9870...9919), (32,9920...10359),
        (33,36000...36199), (34,36200...36349), (35,36350...36949), (36,36950...37549), (37,37550...37749),
        (38,37750...38249), (39,38250...38649), (40,38650...39649), (41,39650...41589), (42,41590...43589),
        (43,43590...45589), (44,45590...46589), (45,46590...46789), (46,46790...54539), (47,54540...55239),
        (48,55240...56739), (49,56740...58239), (50,58240...59089), (51,59090...59139),
        (65,65536...66435), (66,66436...67335), (67,67336...67535), (68,67536...67835),
        (69,67836...68335), (70,68336...68585), (71,68586...68935)
    ]
    var band: String? {
        Self.downlink.first { $0.range.contains(channel) }.map { "B\($0.band)" }
    }

    init?(pci: Int, channel: Int, rsrp: Double?, rsrq: Double?, hasUnverifiedFormat:Bool = false,
          pciRadixAmbiguous:Bool = false) {
        guard (0...503).contains(pci), (0...262143).contains(channel) else { return nil }
        self.pci = pci; self.channel = channel; self.rsrp = rsrp; self.rsrq = rsrq
        self.hasUnverifiedFormat = hasUnverifiedFormat
        self.pciRadixAmbiguous = pciRadixAmbiguous
    }
    static func parse(_ raw: String?) -> [Self] {
        guard let raw else { return [] }
        var cells: [String:Self] = [:]
        for row in raw.split(separator:";").prefix(256) {
            let p = row.split(separator:",",omittingEmptySubsequences:false).map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
            guard p.count >= 4, let channel = Int(p[0]), let pci = RadioNumber.ltePCI(p[1]) else { continue }
            let rsrp = RadioNumber.double(p[3],range:SignalMetric.rsrp.range)
            let rsrq = RadioNumber.double(p[2],range:SignalMetric.rsrq.range)
            // The fifth column in the known wire layout is an opaque decimal value.
            // It does not establish a signal metric or a radio technology.
            let knownLayout = p.count == 4 || (p.count == 5 &&
                p[4].range(of:#"\A-?[0-9]+(?:\.[0-9]+)?\z"#,options:.regularExpression) != nil &&
                Double(p[4])?.isFinite == true)
            // ngbr_cell_info is absent from service.js, so its PCI
            // radix is unproven: a value whose decimal and hex
            // readings differ (30 vs 0x30=48) must not be lockable.
            // That ambiguity is not a wire-format failure, so it does
            // not suppress the measurements or the best signal.
            let unverified = !knownLayout || (!p[3].isEmpty && rsrp == nil) || (!p[2].isEmpty && rsrq == nil)
            let ambiguous = !RadioNumber.ltePCIIsUnambiguous(p[1])
            let id = "\(channel)-\(pci)"
            // Duplicate rows for one identity merge conservatively:
            // either flag on any row stays set (OR).
            // A later unverified duplicate must not erase a
            // documented measurement for the same identity.
            let keepRSRP = unverified ? (cells[id]?.rsrp ?? rsrp) : rsrp
            let keepRSRQ = unverified ? (cells[id]?.rsrq ?? rsrq) : rsrq
            guard let cell = Self(pci:pci,channel:channel,rsrp:keepRSRP,rsrq:keepRSRQ,
                                  hasUnverifiedFormat:unverified || cells[id]?.hasUnverifiedFormat == true,
                                  pciRadixAmbiguous:ambiguous || cells[id]?.pciRadixAmbiguous == true) else { continue }
            cells[id] = cell
        }
        return sort(Array(cells.values))
    }
    static func sort(_ cells: [Self]) -> [Self] {
        cells.sorted { a,b in
            if a.rsrp == b.rsrp { return a.id < b.id }
            return (a.rsrp ?? -1000) > (b.rsrp ?? -1000)
        }
    }
}


private struct ServingLTE {
    var ids: Set<String> = []
    var alternatives: Set<String> = []
    var unresolvedChannels: Set<Int> = []
    var incomplete = false

    init(_ radio:RadioSnapshot) {
        guard radio.liveLTE else { return }
        include(channel:radio.channel(nr:false),rawPCI:radio.fields["lte_pci"])
        if radio.lteCAActive {
            let secondary = radio.secondary
            let reported = radio.fields["lte_multi_ca_scell_info"]?.split(separator:";").count ?? 0
            if secondary.isEmpty || reported > secondary.count { incomplete = true }
            for carrier in secondary {
                include(channel:Int(carrier.channel),rawPCI:carrier.pciRaw)
            }
        }
    }

    private mutating func include(channel:Int?,rawPCI:String?) {
        guard let channel else { incomplete = true; return }
        guard let pci = RadioNumber.ltePCI(rawPCI) else {
            incomplete = true
            unresolvedChannels.insert(channel)
            return
        }
        ids.insert("\(channel)-\(pci)")
        if let legacy = RadioNumber.hex(rawPCI), legacy <= 503, Int(legacy) != pci {
            alternatives.insert("\(channel)-\(legacy)")
        }
    }

    func couldBeServing(_ cell:NeighborCell) -> Bool {
        ids.contains(cell.id) || alternatives.contains(cell.id) || unresolvedChannels.contains(cell.channel)
    }
}

struct NeighborReading {
    enum State { case unavailable, noLTE, notReported, empty, servingOnly, unknownServing, unrecognized, available }
    let time: Date
    let state: State
    let cells: [NeighborCell]
    private let serving: ServingLTE

    init(fields: [String:String], at time: Date) {
        self.time = time
        let radio = RadioSnapshot(fields:fields)
        let serving = ServingLTE(radio)
        self.serving = serving
        guard radio.liveLTE else {
            state = radio.attachment == .sa ? .noLTE : .unavailable
            cells = []
            return
        }
        guard let value = fields["ngbr_cell_info"] else {
            state = .notReported; cells = []
            return
        }
        guard !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            state = .empty; cells = []
            return
        }
        let observed = NeighborCell.parse(value)
        guard !observed.isEmpty else {
            state = .unrecognized; cells = []
            return
        }
        let uncertain = serving.incomplete || observed.contains { serving.alternatives.contains($0.id) }
        cells = observed.filter { !serving.couldBeServing($0) }
        if uncertain {
            state = .unknownServing
        } else {
            state = cells.isEmpty ? .servingOnly : .available
        }
    }

    func couldBeServing(_ cell:NeighborCell) -> Bool { serving.couldBeServing(cell) }
    func isFresh(at now:Date) -> Bool { (0...10).contains(now.timeIntervalSince(time)) }
}

struct NeighborLog {
    struct Entry: Identifiable {
        let cell: NeighborCell
        let first: Date
        let last: Date
        let bestRSRP: Double?
        let bestRSRQ: Double?
        var id: String { cell.id }
    }

    private var byIdentity: [String:Entry] = [:]
    func entry(for id:String) -> Entry? { byIdentity[id] }
    func cell(for id:String) -> NeighborCell? { byIdentity[id]?.cell }
    var entries: [Entry] {
        byIdentity.values.sorted { $0.last == $1.last ? $0.id < $1.id : $0.last > $1.last }
    }

    mutating func record(_ reading:NeighborReading) {
        guard reading.state == .available else { return }
        for cell in reading.cells {
            let previous = byIdentity[cell.id]
            if let previous, previous.last > reading.time { continue }
            // Retain the latest row for warnings and lock checks, but never
            // promote measurements from an unrecognized wire format.
            let peakRSRP = [previous?.bestRSRP,cell.hasUnverifiedFormat ? nil : cell.rsrp].compactMap { $0 }.max()
            let peakRSRQ = [previous?.bestRSRQ,cell.hasUnverifiedFormat ? nil : cell.rsrq].compactMap { $0 }.max()
            byIdentity[cell.id] = Entry(cell:cell,first:previous?.first ?? reading.time,last:reading.time,
                                        bestRSRP:peakRSRP,bestRSRQ:peakRSRQ)
        }
        if byIdentity.count > 256 {
            byIdentity = Dictionary(uniqueKeysWithValues:entries.prefix(256).map { ($0.id,$0) })
        }
    }
}

enum ConfigurationMatch: Equatable { case matched, different, unknown }
enum CarrierActivity: String { case active = "نشط", idle = "خامل / مبلّغ", unobserved = "غير مبلّغ" }
// A generic value and a mode-specific value are different sources even when
// numerically equal. Never compare one side of a write against another source.
enum NRMaskSource: Equatable {
    case nsa, sa, generic(NetworkMode?), shared
}
enum NRMaskReading {
    case unavailable, conflict, known(Set<Int>,NRMaskSource)
    var source:NRMaskSource? {
        if case .known(_,let source) = self { return source }
        return nil
    }
    var bands:Set<Int>? {
        if case .known(let bands,_) = self { return bands }
        return nil
    }
    var conflictDetected:Bool {
        if case .conflict = self { return true }
        return false
    }
    init(_ snapshot:RadioSnapshot) {
        let f = snapshot.fields, mode = NetworkMode.confirmed(f)
        let nsa = snapshot.attachment == .nsa || mode == .nsa
        let sa = snapshot.attachment == .sa || mode == .sa
        let incompatible = (mode == .lte || mode == .wcdma) && (nsa || sa || snapshot.attachment == .nr)
        // Disagreement among the configured-mode fields is not by itself a
        // mask conflict: real firmware reports them with different scopes.
        // The actual attachment selects the mask source; only disagreeing
        // mask values, or NSA and SA both being claimed, conflict.
        guard !incompatible, !(nsa && sa) else { self = .conflict; return }
        func parse(_ key:String) -> Set<Int>? {
            guard let raw = f[key], !raw.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
            let values = raw.components(separatedBy:",").map { Int($0.trimmingCharacters(in:.whitespaces)) }
            guard values.allSatisfy({ (1...1024).contains($0 ?? 0) }) else { return [] }
            return Set(values.compactMap { $0 })
        }
        let generic = parse("nr5g_band_mask")
        let standalone = parse("nr5g_sa_band_lock"), nonStandalone = parse("nr5g_nsa_band_lock")
        if nsa || sa {
            let specific = sa ? standalone : nonStandalone
            if let specific {
                guard !specific.isEmpty, generic == nil || generic == specific else { self = .conflict; return }
                self = .known(specific,sa ? .sa : .nsa)
            } else if let generic, !generic.isEmpty {
                self = .known(generic,.generic(sa ? .sa : .nsa))
            } else { self = generic == nil ? .unavailable : .conflict }
        } else {
            // LTE-only attachment under an automatic configured mode:
            // the stored NSA and SA locks legitimately differ, and the
            // generic mask is the one the firmware applies. Their
            // disagreement is not a conflict in that state.
            let automatic = mode == .auto || mode == .autoAlt || mode == .networkAuto
            if automatic, let generic {
                self = generic.isEmpty ? .conflict : .known(generic,.generic(mode))
                return
            }
            let available = [generic,standalone,nonStandalone].compactMap { $0 }
            guard let value = available.first else { self = .unavailable; return }
            guard !value.isEmpty, available.allSatisfy({ $0 == value }) else {
                self = automatic ? .unavailable : .conflict
                return
            }
            if generic != nil { self = .known(value,.generic(mode)) }
            else if standalone != nil && nonStandalone != nil { self = .known(value,.shared) }
            else { self = .unavailable }
        }
    }
}

struct BandAudit {
    let configuration: ConfigurationMatch
    let active: Set<Int>
    let idle: Set<Int>
    let unobserved: Set<Int>
    init(snapshot: RadioSnapshot, nr: Bool, bands: Set<Int>, automatic: Bool, comparable:Bool = true) {
        let reported = comparable ? Self.configured(snapshot, nr:nr) : nil
        let requested = automatic ? Set(nr ? RouterProtocol.nrAutoBands : RouterProtocol.lteBands) : bands
        if let reported { configuration = reported == requested ? .matched : .different }
        else { configuration = .unknown }
        let live = Self.active(snapshot,nr:nr)
        active = requested.intersection(live)
        let reportedSecondary = nr ? Set<Int>() : Set(snapshot.secondary.map(\.band))
        idle = requested.intersection(reportedSecondary).subtracting(live)
        unobserved = automatic ? [] : requested.subtracting(active).subtracting(idle)
    }
    static func configured(_ snapshot: RadioSnapshot, nr: Bool) -> Set<Int>? {
        let f = snapshot.fields
        if nr { return NRMaskReading(snapshot).bands }
        guard let mask = RadioNumber.hex(f["lte_band_lock"]), mask != 0 else { return nil }
        return Set((1...64).filter { mask & (UInt64(1) << ($0-1)) != 0 })
    }
    static func active(_ snapshot: RadioSnapshot,nr:Bool) -> Set<Int> {
        if nr {
            guard snapshot.liveNR, let band = snapshot.nr, let n = Int(band.dropFirst()) else { return [] }
            return [n]
        }
        guard snapshot.liveLTE, let band = snapshot.lte, let n = Int(band.dropFirst()) else { return [] }
        var result:Set<Int> = [n]
        if snapshot.lteCAActive { result.formUnion(snapshot.secondary.map(\.band)) }
        return result
    }
    static func activity(_ snapshot: RadioSnapshot,nr:Bool,band:Int) -> CarrierActivity {
        if active(snapshot,nr:nr).contains(band) { return .active }
        if !nr && snapshot.secondary.contains(where:{ $0.band == band }) { return .idle }
        return .unobserved
    }
    var label: String {
        switch configuration {
        case .matched: return "القناع المبلّغ مطابق للاختيار"
        case .different: return "القناع المبلّغ مختلف عن الاختيار"
        case .unknown: return "لم يبلّغ الراوتر قناعًا قابلًا للتحقق"
        }
    }
}

enum NetworkMode: String, CaseIterable, Identifiable {
    case auto = "WL_AND_5G"
    case autoAlt = "4G_AND_5G"
    case networkAuto = "NETWORK_auto"
    case nsa = "LTE_AND_5G"
    case sa = "Only_5G"
    case lte = "Only_LTE"
    case wcdma = "Only_WCDMA"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto,.autoAlt,.networkAuto: return "تلقائي 4G/5G"
        case .nsa: return "5G NSA"
        case .sa: return "5G SA فقط"
        case .lte: return "4G فقط"
        case .wcdma: return "3G فقط"
        }
    }
    static func reported(_ fields:[String:String]) -> Set<String> {
        Set(["net_select","net_select_mode","current_network_mode"].compactMap {
            fields[$0]?.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        }.filter { !$0.isEmpty })
    }
    // The three mode fields disagree on real firmware (net_select,
    // net_select_mode and current_network_mode each reported a
    // different value on the owner's MC801A), so a mode is confirmed
    // only when every field that carries a known mode agrees on one.
    // A field carrying a non-mode value such as auto_select (operator
    // selection on some firmware) simply does not vote.
    static func confirmed(_ fields:[String:String]) -> Self? {
        func mode(_ key:String) -> Self? {
            guard let raw = fields[key]?.trimmingCharacters(in:.whitespacesAndNewlines), !raw.isEmpty else { return nil }
            return allCases.first { $0.rawValue.uppercased() == raw.uppercased() }
        }
        let modes = Set(["net_select","net_select_mode","current_network_mode"].compactMap(mode))
        return modes.count == 1 ? modes.first : nil
    }
    static var documented: Set<Self> { [.auto,.nsa,.lte] }
    static func parseModes(_ config:String) -> Set<Self> {
        FirmwareConfig(config)?.modes ?? []
    }
}
// A deliberately small grammar over lexically sanitized source. A declaration
// is evidence only if the whole document is static. Never evaluate the script.
private enum FirmwareValue {
    case string(String), scalar(String), field(String,String)
    case object([String:FirmwareValue]), array([FirmwareValue])
    var text:String? { if case .string(let s) = self { return s }; return nil }
    var number:String? {
        switch self { case .string(let s),.scalar(let s): return s; default: return nil }
    }
}

private struct FirmwareLiteral {
    typealias Object = [String:FirmwareValue]
    private var tokens:ArraySlice<String>
    init?(_ source:String) {
        guard source.utf8.count <= 262144,
              let token = try? NSRegularExpression(pattern:#"'[^']*'|"[^"]*"|[A-Za-z0-9_$]+|[^\s]"#) else { return nil }
        var result = [String]()
        token.enumerateMatches(in:source,range:NSRange(source.startIndex...,in:source)) { match,_,stop in
            if result.count >= 32768 { stop.pointee = true; return }
            if let match, let span = Range(match.range,in:source) { result.append(String(source[span])) }
        }
        guard result.count < 32768 else { return nil }
        tokens = result[...]
    }
    private mutating func take(_ symbol:String) -> Bool {
        guard tokens.first == symbol else { return false }
        tokens.removeFirst()
        return true
    }
    private func string(_ token:String) -> String? {
        guard token.first == "'" || token.first == "\"" else { return nil }
        return String(token.dropFirst().dropLast())
    }
    private func identifier(_ token:String) -> Bool {
        guard let c = token.first else { return false }
        return c.isLetter || c == "_" || c == "$"
    }
    private mutating func object(_ depth:Int, input:String?, braced:Bool) -> Object? {
        var fields = Object()
        while true {
            if braced ? take("}") : tokens.isEmpty { return fields }
            guard let raw = tokens.popFirst(), identifier(raw) || string(raw) != nil else { return nil }
            let key = string(raw) ?? raw
            guard !key.isEmpty, key != "__proto__", fields[key] == nil, take(":"),
                  let value = value(depth+1,input:input) else { return nil }
            fields[key] = value
            if !take(",") { return (braced ? take("}") : tokens.isEmpty) ? fields : nil }
        }
    }
    private mutating func value(_ depth:Int,input:String?) -> FirmwareValue? {
        guard depth <= 12 else { return nil }
        if take("{") { return object(depth,input:input,braced:true).map(FirmwareValue.object) }
        if take("[") {
            var list = [FirmwareValue]()
            while !take("]") {
                guard let next = value(depth+1,input:input) else { return nil }
                list.append(next)
                if !take(",") { return take("]") ? .array(list) : nil }
            }
            return .array(list)
        }
        guard let raw = tokens.popFirst() else { return nil }
        if let s = string(raw) { return .string(s) }
        if raw == input, take("."), let name = tokens.popFirst(), identifier(name) { return .field(raw,name) }
        if ["true","false","null","ci"].contains(raw) || raw.allSatisfy({ $0.isNumber }) { return .scalar(raw) }
        return nil
    }
    mutating func document() -> Object? {
        while take("var") || take("const") || take("let") {
            guard let name = tokens.popFirst(), identifier(name), take("=") else { return nil }
            if let raw = tokens.first, string(raw) != nil {
                tokens.removeFirst()
                guard take(";") else { return nil }
                continue
            }
            guard take("{"), let fields = object(0,input:nil,braced:true) else { return nil }
            _ = take(";")
            return tokens.isEmpty ? fields : nil
        }
        let braced = take("{")
        guard let fields = object(0,input:nil,braced:braced), tokens.isEmpty else { return nil }
        return fields
    }
    private mutating func returnedCommand(input:String?) -> String? {
        guard take("{"), let fields = object(0,input:input,braced:true),
              let command = fields["goformId"]?.text else { return nil }
        func forwarded(_ key:String,from source:String? = nil) -> Bool {
            guard case .field(let base,let name) = fields[key] else { return false }
            return base == input && (source ?? key) == name
        }
        switch command {
        case "BAND_SELECT":
            guard fields.count == 5, fields["is_gw_band"]?.number == "0", fields["gw_band_mask"]?.number == "0",
                  fields["is_lte_band"]?.number == "1", forwarded("lte_band_mask") else { return nil }
        case "WAN_PERFORM_NR5G_BAND_LOCK":
            guard fields.count == 2, forwarded("nr5g_band_mask") else { return nil }
        case "SET_BEARER_PREFERENCE":
            // Real MC801A wrapper forwards e.strBearerPreference into
            // the BearerPreference field; the names deliberately differ.
            guard fields.count == 1 || (fields.count == 3 && fields["isTest"]?.number == "ci" &&
                  forwarded("BearerPreference",from:"strBearerPreference")) else { return nil }
        case "LTE_LOCK_CELL_SET":
            // Like NR below, only a wrapper forwarding both lock fields
            // proves it; a bare goformId never does.
            guard fields.count == 4 && fields["isTest"]?.number == "ci" &&
                  forwarded("lte_pci_lock") && forwarded("lte_earfcn_lock") else { return nil }
        case "NR5G_LOCK_CELL_SET":
            // Unproven on this firmware: only a wrapper forwarding the
            // exact lock field proves it; a bare goformId never does.
            guard fields.count == 3 && fields["isTest"]?.number == "ci" &&
                  forwarded("nr5g_cell_lock") else { return nil }
        // OPERATION_MODE (bridge) and APN_PROC_EX deliberately have no
        // accepted shape here: on this firmware the former is a generic
        // pass-through with no proven bridge vocabulary, and the latter
        // is conditional on a config flag we cannot read. Invented
        // field shapes must never prove either capability.
        case "CONNECT_NETWORK","DISCONNECT_NETWORK":
            // Same static shapes the assignments form proves; the
            // notCallback value the app sends must be in the shape.
            let keys = Set(fields.keys)
            let shapes:Set<Set<String>> = [["goformId"],["goformId","isTest"],
                                           ["goformId","notCallback"],
                                           ["goformId","isTest","notCallback"]]
            guard shapes.contains(keys),
                  fields["isTest"] == nil || fields["isTest"]?.number == "ci",
                  fields["notCallback"] == nil || fields["notCallback"]?.number == "true"
            else { return nil }
        default:
            // A bare goformId proves only reboot, whose whole wire
            // form is that field. Every other command carries fields
            // this shape does not prove.
            guard fields.count == 1, command == "REBOOT_DEVICE" else { return nil }
        }
        // The documented-values fallback is earned only by the real
        // forwarding shape, never by the word appearing elsewhere.
        if command == "SET_BEARER_PREFERENCE", fields.count == 3 {
            return command + "#forwarded"
        }
        return command
    }
    // Parse complete declarations. No identifier is looked up outside the
    // enclosing function, and no JS (including expressions) is evaluated.
    private mutating func variable() -> String? {
        guard let name = tokens.popFirst(), identifier(name) else { return nil }
        return name
    }
    private mutating func assignments(input:String?,arguments:[String]) -> String? {
        // A builder with no argument can still prove a command whose
        // fields are all static (the WAN builders below); forwarding a
        // field still requires the input argument to forward from.
        guard take("var"), let request = variable(), !arguments.contains(request),
              take("="), take("{"), take("}"), take(";"), take("return") else { return nil }
        var names = Set<String>()
        var command:String?
        while take(request) {
            if tokens.first != "." { break }
            guard take("."), let key = variable(), names.insert(key).inserted, take("=") else { return nil }
            switch key {
            case "isTest": guard take("ci") else { return nil }
            case "notCallback":
                // The reference WAN builders set n.notCallback=!0
                // before n.goformId; only that exact value is static.
                guard take("!"), take("0") else { return nil }
            case "goformId":
                guard let raw = tokens.popFirst(), let value = string(raw), !value.isEmpty else { return nil }
                command = value
            default:
                // The MC801A bearer wrapper renames its input field:
                // n.BearerPreference=e.strBearerPreference.
                guard let input else { return nil }
                let source = key == "BearerPreference" ? "strBearerPreference" : key
                guard take(input), take("."), take(source) else { return nil }
            }
            guard take(","), tokens.first == request else { return nil }
        }
        guard let command else { return nil }
        if command == "CONNECT_NETWORK" || command == "DISCONNECT_NETWORK" {
            // Reference shape: n.notCallback=!0 then n.goformId, with
            // isTest present or not; the plain isTest shape also proves.
            let shapes:Set<Set<String>> = [["goformId","notCallback"],
                                           ["goformId","isTest","notCallback"],
                                           ["goformId","isTest"]]
            return shapes.contains(names) ? command : nil
        }
        var required:Set<String> = ["goformId","isTest"]
        switch command {
        case "BAND_SELECT": required.formUnion(["lte_band_mask","is_lte_band","gw_band_mask","is_gw_band"])
        case "WAN_PERFORM_NR5G_BAND_LOCK": required.insert("nr5g_band_mask")
        case "SET_BEARER_PREFERENCE": required.insert("BearerPreference")
        case "LTE_LOCK_CELL_SET": required.formUnion(["lte_pci_lock","lte_earfcn_lock"])
        case "NR5G_LOCK_CELL_SET": required.insert("nr5g_cell_lock")
        case "ROUTER_DNS_SETTING","APN_PROC_EX":
            // Field-carrying commands a bare assignment shape cannot
            // prove. OPERATION_MODE stays: it is only a proven
            // pass-through and bridge is hard-blocked in from().
            return nil
        default: break
        }
        guard names == required else { return nil }
        return command == "SET_BEARER_PREFERENCE" ? command + "#forwarded" : command
    }
    // The reference DNS builder (setDnsSettings in service.js) is the
    // one conditional shape we accept, token for token:
    //   var n={isTest:ci,goformId:"ROUTER_DNS_SETTING",dns_mode:e.dns_mode,
    //     ipv6_dns_mode:e.dns_mode};
    //   return"manual"==e.dns_mode&&(n.prefer_dns_manual=e.prefer_dns_manual,
    //     n.standby_dns_manual=e.standby_dns_manual,
    //     n.ipv6_prefer_dns_manual=e.ipv6_prefer_dns_manual,
    //     n.ipv6_standby_dns_manual=e.ipv6_standby_dns_manual),n
    // Any deviation (extra field, swapped source, different guard)
    // fails and the caller restores the token stream.
    private mutating func dnsSettingBuilder(input:String?,arguments:[String]) -> String? {
        guard let input, take("var"), let request = variable(),
              !arguments.contains(request), request != input, take("="), take("{") else { return nil }
        func field(_ key:String,_ source:String) -> Bool {
            take(key) && take(":") && take(input) && take(".") && take(source)
        }
        guard take("isTest"), take(":"), take("ci"), take(","),
              take("goformId"), take(":"),
              let raw = tokens.popFirst(), string(raw) == "ROUTER_DNS_SETTING", take(","),
              field("dns_mode","dns_mode"), take(","),
              field("ipv6_dns_mode","dns_mode"), take("}"), take(";"),
              take("return"), let guardRaw = tokens.popFirst(), string(guardRaw) == "manual",
              take("="), take("="), take(input), take("."), take("dns_mode"),
              take("&"), take("&"), take("(") else { return nil }
        for (index,key) in ["prefer_dns_manual","standby_dns_manual",
                            "ipv6_prefer_dns_manual","ipv6_standby_dns_manual"].enumerated() {
            if index > 0 { guard take(",") else { return nil } }
            guard take(request), take("."), take(key), take("="),
                  take(input), take("."), take(key) else { return nil }
        }
        guard take(")"), take(","), take(request) else { return nil }
        return "ROUTER_DNS_SETTING"
    }
    private mutating func builder() -> (name:String,command:String)? {
        guard take("function"), let name = variable(), take("(") else { return nil }
        var arguments = [String]()
        if !take(")") {
            repeat {
                guard let parameter = variable(), !arguments.contains(parameter), arguments.count < 2 else { return nil }
                arguments.append(parameter)
            } while take(",")
            guard take(")") else { return nil }
        }
        guard take("{") else { return nil }
        let command: String?
        if take("return") {
            command = returnedCommand(input:arguments.first)
        } else {
            let saved = tokens
            command = dnsSettingBuilder(input:arguments.first,arguments:arguments) ?? {
                tokens = saved
                return assignments(input:arguments.first,arguments:arguments)
            }()
        }
        _ = take(";")
        guard let command, take("}") else { return nil }
        return (name,command)
    }
    // Standalone services must consist entirely of simple, unique declarations.
    // A declaration embedded in an expression or followed by a mutation fails.
    mutating func declarations() -> Set<String> {
        var names = Set<String>(), commands = Set<String>()
        while !tokens.isEmpty {
            guard let request = builder(), names.insert(request.name).inserted else { return [] }
            commands.insert(request.command)
            _ = take(";")
        }
        return commands
    }
    // The real WAN wrappers in the reference service.js are not the
    // simple builder+handler shape: after the static builder they
    // declare a success handler and a ppp_status poller, capture the
    // callback, then dispatch. Teach that exact tail, tied to the
    // command: CONNECT polls for ppp_connected, DISCONNECT for
    // ppp_disconnected. A swapped status, another goformId, a nested
    // declaration or a different dispatcher proves nothing.
    private mutating func wanTail(builder:String,command:String) -> Bool {
        func declaration() -> (name:String,body:[String])? {
            guard take("function"), let name = variable(), take("("),
                  variable() != nil, take(")"), take("{") else { return nil }
            var body = [String](), depth = 1
            while let token = tokens.popFirst() {
                if token == "{" { depth += 1 }
                if token == "}" { depth -= 1; if depth == 0 { return (name,body) } }
                body.append(token)
            }
            return nil
        }
        _ = take(";")
        guard let handler = declaration(), let poller = declaration(),
              Set([builder,handler.name,poller.name,"s","arguments"]).count == 5,
              !handler.body.contains("goformId"), !poller.body.contains("goformId"),
              !handler.body.contains("function"), !poller.body.contains("function"),
              handler.body.contains("'success'") || handler.body.contains("\"success\""),
              poller.body.contains("ppp_status") else { return false }
        let expected = command == "CONNECT_NETWORK" ? "ppp_connected" : "ppp_disconnected"
        guard poller.body.contains("'" + expected + "'") || poller.body.contains("\"" + expected + "\"")
        else { return false }
        _ = take(";")
        guard take("var"), let callback = variable(), take("="), take("arguments"),
              take("["), take("1"), take("]"), take(","), let timer = variable(),
              take("="), take("0"), take(";"),
              Set([builder,handler.name,poller.name,callback,timer,"s","arguments"]).count == 7,
              take("return"), take("s"), take("("), take("arguments"), take(","),
              take("{"), take("}"), take(","), take(builder), take(","),
              take(handler.name), take(","), take("null"), take(","), take("!"),
              take("0"), take(")") else { return false }
        _ = take(";")
        return take("}") && tokens.isEmpty
    }
    mutating func wrapper() -> String? {
        guard take("function") else { return nil }
        if tokens.first != "(" && variable() == nil { return nil }
        guard take("("), take(")"), take("{"), let request = builder() else { return nil }
        if ["CONNECT_NETWORK","DISCONNECT_NETWORK"].contains(request.command) {
            let saved = tokens
            if wanTail(builder:request.name,command:request.command) { return request.command }
            tokens = saved
        }
        _ = take(";")
        if take("return") {
            // A module exporting its sole literal builder.
            guard take(request.name) else { return nil }
        } else {
            // Native B11: the only declarations in this scope are the builder
            // and the response handler. Both must be passed to the dispatcher
            // unchanged. A later hoisted declaration also invalidates the scope.
            guard take("function"), let handler = variable(),
                  Set([handler,request.name,"s","arguments"]).count == 4,
                  take("("), let input = variable(), take(")"), take("{"),
                  take("return") else { return nil }
            // Two static handler shapes on this firmware: pass the
            // reply through, or map a success result to the reply.
            if take(input) {
                if !(take("|") && take("|") && take("ui")) {
                    guard take("&"), take("&"), let raw = tokens.popFirst(), string(raw) == "success",
                          take("="), take("="), take(input), take("."), take("result"),
                          take("?"), take(input), take(":"), take("ui") else { return nil }
                }
            } else { return nil }
            _ = take(";")
            guard take("}") else { return nil }
            _ = take(";")
            guard take("return"), take("s"), take("("), take("arguments"), take(","), take("{"), take("}"),
                  take(","), take(request.name), take(","), take(handler), take(","), take("null"),
                  take(","), take("!"), take("0"), take(")") else { return nil }
        }
        _ = take(";")
        guard take("}"), tokens.isEmpty else { return nil }
        return request.command
    }
}

private struct FirmwareConfig {
    let fields:FirmwareLiteral.Object
    init?(_ text:String) {
        guard var parser = FirmwareLiteral(text), let fields = parser.document() else { return nil }
        self.fields = fields
    }
    var modes:Set<NetworkMode> {
        guard case .array(let items) = fields["AUTO_MODES"] else { return [] }
        var modes = Set<NetworkMode>()
        for item in items {
            guard case .object(let row) = item, let raw = row["value"]?.text, !raw.isEmpty else { return [] }
            if let mode = NetworkMode(rawValue:raw) { modes.insert(mode) }
        }
        return modes
    }
    var bridge:Bool { fields["bridge"]?.text == "LTE_BRIDGE" && fields["LTE_BRIDGE"] == nil }
}

enum ServiceRead: Error, Equatable {
    case pending, read, missing, unavailable, oversized, encoding, wrongContent, malformed, expired, http(Int)
    var label:String {
        switch self {
        case .pending: return "لم يُفحص الملف بعد"
        case .read: return "تمت قراءة الملف"
        case .missing: return "الملف فارغ أو غير موجود"
        case .unavailable: return "تعذّر الوصول إلى الملف"
        case .oversized: return "حجم الملف يتجاوز حد القراءة"
        case .encoding: return "ترميز النص غير مقروء"
        case .wrongContent: return "وصلت صفحة أو بيانات بدل ملف الواجهة"
        case .malformed: return "تعذّر تحليل نص الواجهة"
        case .expired: return "انتهت الجلسة، أعد الاتصال"
        case .http(let status): return "تعذّرت القراءة · HTTP " + String(status)
        }
    }
}

struct RouterCapabilities {
    var serviceRead:ServiceRead = .pending
    var rebootInModule = false
    var restartEvidence:String {
        if reboot { return rebootInModule ? "وُجد أمر إعادة التشغيل في ملف محلي إضافي" : "وُجد أمر إعادة التشغيل في service.js" }
        if serviceRead == .pending { return "افحص التوافق أولًا" }
        return inspected ? "لم يظهر طلب إعادة تشغيل بصيغة مؤكدة" : "لم تكتمل القراءة للتحقق من إعادة التشغيل"
    }
    var lteBands = false
    var nrBands = false
    var inspected = false
    var modeCommand = false
    var modes = Set<NetworkMode>()
    var lteCell = false
    var nrCell = false
    var bridge = false
    var wan = false
    var dns = false
    var reboot = false
    // A complete scan replaces what was known; an incomplete one only
    // adds to it, so a transient read failure cannot erase commands a
    // previous scan proved on this router.
    func merged(with newer:RouterCapabilities) -> RouterCapabilities {
        if newer.inspected { return newer }
        var result = self
        // Capabilities proven earlier survive, but this scan did
        // not complete: claiming inspected would announce a
        // complete scan that never finished.
        result.inspected = false
        result.lteBands = lteBands || newer.lteBands
        result.nrBands = nrBands || newer.nrBands
        result.modeCommand = modeCommand || newer.modeCommand
        result.modes = modes.union(newer.modes)
        result.lteCell = lteCell || newer.lteCell
        result.nrCell = nrCell || newer.nrCell
        result.bridge = bridge || newer.bridge
        result.wan = wan || newer.wan
        result.dns = dns || newer.dns
        result.reboot = reboot || newer.reboot
        result.rebootInModule = rebootInModule || newer.rebootInModule
        if newer.serviceRead == .read { result.serviceRead = .read }
        else if serviceRead == .pending { result.serviceRead = newer.serviceRead }
        return result
    }
    // Scan ASCII JS delimiters in one pass, without executing code. A regexp can
    // end in an escaped slash and a delimiter (\/ / without the space). Treating
    // those two slashes as a comment discards the rest of a minified service.
    private static func code(_ source:String,keepPaths:Bool = false) -> String? {
        // Normalize ECMAScript line separators before masking block comments.
        let bytes = Array(source.replacingOccurrences(of:"\u{2028}",with:"\n")
            .replacingOccurrences(of:"\u{2029}",with:"\n").utf8)
        var out = bytes, i = 0
        func word(_ b:UInt8) -> Bool {
            (65...90).contains(b) || (97...122).contains(b) || (48...57).contains(b) || b == 95 || b == 36 || b >= 128
        }
        func mask(from start:Int,comment:Bool = false) {
            for j in start..<i where bytes[j] != 10 && bytes[j] != 13 { out[j] = 32 }
            if !comment { out[start] = 63 } // opaque expression, never a static value
        }
        func quoted(_ quote:UInt8,depth:Int) -> Bool {
            i += 1
            while i < bytes.count {
                let b = bytes[i]
                i += 1
                if b == quote { return true }
                if b == 92 { i += 1; continue }
                if quote == 96 && b == 36 && i < bytes.count && bytes[i] == 123 {
                    i += 1
                    guard scan(depth:depth+1) else { return false }
                } else if quote != 96 && (b == 10 || b == 13) { return false }
            }
            return false
        }
        func regexp() -> Bool {
            i += 1
            var inClass = false
            while i < bytes.count {
                let b = bytes[i]
                i += 1
                if b == 92 { i += 1; continue }
                if b == 10 || b == 13 { return false }
                if b == 91 { inClass = true }
                if b == 93 { inClass = false }
                if b == 47 && !inClass {
                    while i < bytes.count && word(bytes[i]) { i += 1 }
                    return true
                }
            }
            return false
        }
        func scan(depth:Int) -> Bool {
            guard depth <= 12 else { return false }
            var operand = true, control = false
            var stack = [(closing:UInt8, control:Bool)]()
            while i < bytes.count {
                let start = i, b = bytes[i]
                let next:UInt8 = i+1 < bytes.count ? bytes[i+1] : 0
                if b <= 32 { i += 1; continue }
                if b == 60 && next == 33 && i+3 < bytes.count
                    && bytes[i+2] == 45 && bytes[i+3] == 45 {
                    // Classic-script HTML comment: to end of line.
                    i += 4
                    while i < bytes.count && bytes[i] != 10 && bytes[i] != 13 { i += 1 }
                    mask(from:start,comment:true)
                } else if b == 47 && next == 47 {
                    i += 2
                    while i < bytes.count && bytes[i] != 10 && bytes[i] != 13 { i += 1 }
                    mask(from:start,comment:true)
                } else if b == 47 && next == 42 {
                    i += 2
                    while i+1 < bytes.count && !(bytes[i] == 42 && bytes[i+1] == 47) { i += 1 }
                    guard i+1 < bytes.count else { return false }
                    i += 2; mask(from:start,comment:true)
                } else if b == 34 || b == 39 || b == 96 {
                    guard quoted(b,depth:depth) else { return false }
                    if b == 96 || !bytes[(start+1)..<(i-1)].allSatisfy({ word($0) || (keepPaths && ($0 == 47 || $0 == 46 || $0 == 45)) }) {
                        mask(from:start)
                        // Preserve a static string's type for labels such as
                        // "4G only", without retaining executable-looking text.
                        if b != 96 { out[start] = 39; out[start+1] = 39 }
                    }
                    operand = false
                } else if b == 47 && operand {
                    guard regexp() else { return false }
                    mask(from:start); operand = false
                } else if word(b) {
                    repeat { i += 1 } while i < bytes.count && word(bytes[i])
                    let token = String(decoding:bytes[start..<i],as:UTF8.self)
                    switch token {
                    case "if","while","for","with","switch","catch": control = true; operand = true
                    case "break","continue","return","case","throw","typeof","void","new","delete","in","of","instanceof","yield","await","else","do":
                        operand = true
                    default: operand = false
                    }
                } else {
                    i += 1
                    switch b {
                    case 123,40,91:
                        stack.append((b == 123 ? 125 : (b == 40 ? 41 : 93),control))
                        operand = true
                    case 125,41,93:
                        if depth > 0 && b == 125 && stack.isEmpty { return true }
                        guard let opening = stack.popLast(), opening.closing == b else { return false }
                        operand = b == 125 || (b == 41 && opening.control)
                    case 46: operand = false
                    case 43,45: if b == next { i += 1 } else { operand = true }
                    default: operand = true
                    }
                    control = false
                }
            }
            return depth == 0 && stack.isEmpty
        }
        guard scan(depth:0) else { return nil }
        return String(decoding:out,as:UTF8.self)
    }

    enum DeviceConfig { case absent, invalid, path(String) }
    static func deviceConfig(in source:String) -> DeviceConfig {
        guard let text = code(source,keepPaths:true) else { return .invalid }
        guard text.contains("DEVICE") else { return .absent }
        guard let config = FirmwareConfig(text) else { return .invalid }
        guard let device = config.fields["DEVICE"] else { return .absent }
        guard let path = device.text,
              path.range(of:#"\A[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*\z"#,options:.regularExpression) != nil else { return .invalid }
        return .path("js/config/" + path + "/config.js")
    }

    static func modules(in source:String) -> [String] {
        let quoted = #"['"](/?js/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\.js)['"]"#
        guard let regex = try? NSRegularExpression(pattern:quoted) else { return [] }
        guard let safe = code(source,keepPaths:true) else { return [] }
        var seen = Set<String>(), result = [String]()
        for match in regex.matches(in:safe,range:NSRange(safe.startIndex...,in:safe)) {
            guard let range = Range(match.range(at:1),in:safe) else { continue }
            let raw = String(safe[range])
            let path = raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
            if seen.insert(path).inserted { result.append(path) }
            if result.count >= 32 { break }
        }
        return result
    }

    private static func commands(in source:String) -> Set<String> {
        guard source.contains("goformId") else { return [] }
        // The lexer above already masked comments, regexes, strings containing
        // delimiters and templates. Mark ASI before the token cursor drops spaces.
        func parser(_ body:String) -> FirmwareLiteral? {
            FirmwareLiteral(body.replacingOccurrences(of:#"(?<![\w$])return[ \t]*[\r\n]"#,
                with:"return ?",options:.regularExpression))
        }
        var result = Set<String>()
        if source.utf8.count <= 65536, var file = parser(source) {
            result = file.declarations()
            if !result.isEmpty { return result }
        }
        // Locate candidate wrappers, then consume their entire balanced scope.
        // Bound work per candidate even in large, unrelated minified bundles.
        // Look ahead for the inner declaration without consuming its token.
        // It can itself be the first wrapper in an enclosing module.
        let header = #"(?<![\w$])function\b\s*(?:[A-Za-z_$][A-Za-z_$0-9]*)?\s*\(\s*\)\s*(\{)\s*(?=function\b)"#
        if let re = try? NSRegularExpression(pattern:header) {
            let bytes = source.utf8
            re.enumerateMatches(in:source,range:NSRange(source.startIndex...,in:source)) { match,_,_ in
                guard let match, let start = Range(match.range,in:source)?.lowerBound,
                      let open = Range(match.range(at:1),in:source)?.lowerBound else { return }
                var depth = 0
                for index in bytes[open...].prefix(8192).indices {
                    if bytes[index] == 123 { depth += 1 }
                    if bytes[index] == 125 {
                        depth -= 1
                        if depth == 0 {
                            let body = source[start...index]
                            if body.contains("goformId"), var scope = parser(String(body)), let command = scope.wrapper() {
                                result.insert(command)
                            }
                            break
                        }
                    }
                }
            }
        }
        // Legacy declarative services: only a sole, immutable descriptor,
        // never an arbitrary variable within a script or an unused band object.
        if source.utf8.count < 512,
           source.range(of:#"\A\s*(var|const|let)\s+[A-Za-z_$][\w$]*\s*=\s*\{[^{};]*\}\s*;?\s*\z"#,options:.regularExpression) != nil,
           var parser = FirmwareLiteral(source), let fields = parser.document(), fields.count == 1,
           let command = fields["goformId"]?.text,
           ["SET_BEARER_PREFERENCE"].contains(command) {
            result.insert(command)
        }
        return result
    }

    static func from(service:String,config:String,modules:[String] = [],complete:Bool = true,localConfig:String? = nil) -> Self {
        let primary = code(service)
        let sources = ([primary] + modules.map { code($0) }).compactMap { $0 }
        // A fully scanned file may still contain no usable static declaration.
        let documents = [config] + [localConfig].compactMap { $0 }
        let scanned = documents.compactMap { code($0,keepPaths:true) }
        let configs = scanned.compactMap(FirmwareConfig.init)
        let parsed = sources.count == modules.count + 1 && scanned.count == documents.count
        let valid = configs.count == documents.count
        let modes = configs.filter { $0.fields["AUTO_MODES"] != nil }
        let commands = Set(sources.flatMap { Self.commands(in:$0) })
        func supports(_ command:String) -> Bool { commands.contains(command) }
        let modeCommand = supports("SET_BEARER_PREFERENCE")
            || supports("SET_BEARER_PREFERENCE#forwarded")
        // A proven SET_BEARER_PREFERENCE wrapper is evidence enough for
        // the documented MC801A bearer values (WL_AND_5G, LTE_AND_5G,
        // Only_LTE) when the config list cannot be parsed; a parsed
        // AUTO_MODES list still wins. The router reply and the
        // net_select readback decide whether a change landed.
        let parsedModes = modeCommand && valid && modes.count == 1 ? modes[0].modes : []
        // Only the real wrapper shape (BearerPreference forwarded from
        // strBearerPreference, as in this model's service.js) earns
        // the documented-values fallback; a bare declarative literal
        // with an ambiguous config list stays blocked.
        let bearerWrapper = supports("SET_BEARER_PREFERENCE#forwarded")
            && modes.isEmpty && valid
        return Self(serviceRead:service.isEmpty ? .missing : (primary == nil ? .malformed : .read),
             lteBands:supports("BAND_SELECT"),
             nrBands:supports("WAN_PERFORM_NR5G_BAND_LOCK"),inspected:complete && parsed && !service.isEmpty,
             modeCommand:modeCommand,modes:bearerWrapper && parsedModes.isEmpty ? NetworkMode.documented : parsedModes,
             lteCell:supports("LTE_LOCK_CELL_SET"),nrCell:supports("NR5G_LOCK_CELL_SET"),
             // Bridge stays blocked: OPERATION_MODE is only a generic
             // pass-through in the reference, with no proven bridge
             // vocabulary (no opMode/LTE_BRIDGE anywhere in service.js).
             bridge:false,
             wan:supports("CONNECT_NETWORK") && supports("DISCONNECT_NETWORK"),
             dns:supports("ROUTER_DNS_SETTING"),reboot:supports("REBOOT_DEVICE"))
    }
}

struct DNSChoice: Equatable {
    let primary: String
    let secondary: String
    let automatic: Bool
    init?(primary: String, secondary: String, automatic: Bool) {
        let a = primary.trimmingCharacters(in:.whitespacesAndNewlines), b = secondary.trimmingCharacters(in:.whitespacesAndNewlines)
        guard automatic || (Self.validIPv4(a) && (b.isEmpty || Self.validIPv4(b))) else { return nil }
        self.primary = automatic ? "" : a; self.secondary = automatic ? "" : b; self.automatic = automatic
    }
    static func validIPv4(_ value:String) -> Bool {
        var address = in_addr()
        guard !value.utf8.contains(0),
              value.withCString({ inet_pton(AF_INET,$0,&address) }) == 1 else { return false }
        // 0/8, multicast 224/4 and reserved space above it can never
        // be a DNS server; sending one breaks name resolution for
        // every client until the setting is repaired.
        let first = UInt32(bigEndian: address.s_addr) >> 24
        return first != 0 && first < 224
    }
}

// The reference DNS command (setDnsSettings in service.js) is a single
// unconditional ROUTER_DNS_SETTING write. It mirrors dns_mode into
// ipv6_dns_mode and, only in manual mode, carries the four manual
// addresses. The IPv6 pair is read back first and resent unchanged:
// inventing or blanking it could silently change IPv6 DNS.
struct DNSSetting {
    static let fields = "dns_mode,prefer_dns_manual,standby_dns_manual,ipv6_dns_mode,ipv6_prefer_dns_manual,ipv6_standby_dns_manual"
    let body: [String:String]
    private static func validIPv6(_ value:String) -> Bool {
        var address = in6_addr()
        return !value.utf8.contains(0) && value.withCString { inet_pton(AF_INET6,$0,&address) } == 1
    }
    init?(fields f: [String:String],dns:DNSChoice) {
        let mode = dns.automatic ? "auto" : "manual"
        // Literal reference form: the builder mirrors dns_mode into
        // ipv6_dns_mode unconditionally. Any other pairing is a body
        // the reference never produces and the firmware is not proven
        // to accept. The reported IPv6 mode must still be known so
        // the confirmation can state what will change.
        let mode6 = f["ipv6_dns_mode"]?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard let mode6, ["auto","manual"].contains(mode6) else { return nil }
        var body = ["goformId":"ROUTER_DNS_SETTING","dns_mode":mode,"ipv6_dns_mode":mode]
        if !dns.automatic {
            // Manual IPv4 always carries its pair, as in the
            // reference builder. Gating it on the IPv6 mode dropped
            // the user's IPv4 addresses whenever IPv6 was auto,
            // while still reporting success. The reported IPv6
            // pair is resent unchanged in the same write, so it
            // must be known and valid first; an unreported pair
            // refuses the write instead of blanking IPv6 DNS.
            guard let rawPrimary6 = f["ipv6_prefer_dns_manual"],
                  let rawSecondary6 = f["ipv6_standby_dns_manual"]
            else { return nil }
            let primary6 = rawPrimary6.trimmingCharacters(in:.whitespacesAndNewlines)
            let secondary6 = rawSecondary6.trimmingCharacters(in:.whitespacesAndNewlines)
            guard primary6.isEmpty || Self.validIPv6(primary6),
                  secondary6.isEmpty || Self.validIPv6(secondary6),
                  !(primary6.isEmpty && secondary6.isEmpty)
            else { return nil }
            body["prefer_dns_manual"] = dns.primary
            body["standby_dns_manual"] = dns.secondary
            body["ipv6_prefer_dns_manual"] = primary6
            body["ipv6_standby_dns_manual"] = secondary6
        }
        // Automatic sends no addresses at all, exactly as the
        // reference builder does; IPv6 follows IPv4 to automatic.
        self.body = body
    }
}
struct ProbeSummary {
    let samples: [Double?]
    // Records decoded from storage are not trusted: impossible
    // samples (negative, non-finite, huge) become gaps so they
    // cannot produce inf or negative averages.
    var cleaned: [Double?] {
        samples.prefix(50).map { value in
            guard let value, value.isFinite, (0...10_000).contains(value) else { return nil }
            return value
        }
    }
    var average: Double? {
        let valid = cleaned.compactMap { $0 }
        return valid.isEmpty ? nil : valid.reduce(0,+)/Double(valid.count)
    }
    var jitter: Double? {
        // Only temporally adjacent replies count; a timeout between
        // two replies is a gap, not a jitter step.
        var diffs = [Double]()
        for (a,b) in zip(cleaned,cleaned.dropFirst()) {
            if let a, let b { diffs.append(abs(b-a)) }
        }
        guard !diffs.isEmpty else { return nil }
        return diffs.reduce(0,+)/Double(diffs.count)
    }
    var failurePercent: Double? {
        cleaned.isEmpty ? nil : 100*Double(cleaned.filter{$0 == nil}.count)/Double(cleaned.count)
    }
    /// Packet loss is the timeout share; `unavailable` probes abort the
    /// run and never enter the sample list, so they cannot inflate it.
    var packetLossPercent: Double? { failurePercent }
    var received: Int { cleaned.compactMap { $0 }.count }
    var sent: Int { cleaned.count }
    private var sorted: [Double] { cleaned.compactMap { $0 }.sorted() }
    var minimum: Double? { sorted.first }
    var maximum: Double? { sorted.last }
    var median: Double? {
        let values = sorted
        guard !values.isEmpty else { return nil }
        let middle = values.count / 2
        return values.count % 2 == 1 ? values[middle]
            : (values[middle - 1] + values[middle]) / 2
    }
    /// Nearest-rank P95: the value at ceil(0.95 * n), 1-based.
    var p95: Double? {
        let values = sorted
        guard !values.isEmpty else { return nil }
        let rank = Int((0.95 * Double(values.count)).rounded(.up))
        return values[min(values.count, max(1, rank)) - 1]
    }
}

struct AuditSelection: Equatable {
    let bands: Set<Int>
    let automatic: Bool
    var nrSource:NRMaskSource? = nil
    func result(_ fields:[String:String],nr:Bool) -> BandAudit {
        let radio = RadioSnapshot(fields:fields)
        let comparable = !nr || (nrSource != nil && nrSource == NRMaskReading(radio).source)
        return BandAudit(snapshot:radio,nr:nr,bands:bands,automatic:automatic,comparable:comparable)
    }
}

enum AdvancedCommand: Equatable, Identifiable {
    case mode(NetworkMode), dns(DNSChoice), lteCell(Int,Int,Bool), nrCell(Int,Int,Int,Int,Bool)
    case bridge(Bool), wan(Bool), reboot, resetBands
    var id: String {
        switch self {
        case .mode(let mode): return "mode-" + mode.rawValue
        case .dns(let dns): return "dns-" + (dns.automatic ? "auto" : dns.primary + "/" + dns.secondary)
        case .lteCell(let pci,let channel,let clear): return "lteCell-\(pci)-\(channel)-\(clear)"
        case .nrCell(let a,let b,let c,let d,let clear): return "nrCell-\(a)-\(b)-\(c)-\(d)-\(clear)"
        case .bridge(let on): return "bridge-\(on)"
        case .wan(let on): return "wan-\(on)"
        case .reboot: return "reboot"
        case .resetBands: return "resetBands"
        }
    }
    var title: String {
        switch self {
        case .mode(let mode): return "تغيير الوضع إلى " + mode.title
        case .dns(let dns): return dns.automatic ? "استعادة DNS التلقائي" : "تغيير DNS"
        case .lteCell(_,_,let clear): return clear ? "إلغاء قفل خلية 4G" : "قفل خلية 4G"
        case .nrCell(_,_,_,_,let clear): return clear ? "إلغاء قفل خلية 5G" : "قفل خلية 5G"
        case .bridge(let enabled): return enabled ? "تفعيل وضع الجسر" : "استعادة وضع الراوتر"
        case .wan(let connect): return connect ? "اتصال بيانات الشبكة" : "قطع بيانات الشبكة"
        case .reboot: return "إعادة تشغيل الراوتر"
        case .resetBands: return "استعادة ترددات 4G و5G"
        }
    }
    var warning: String {
        switch self {
        case .lteCell(let pci,let channel,let clear):
            return (clear ? "" : "PCI \(pci) · EARFCN \(channel)\n") + "قد ينقطع الاتصال وقد يحتاج الفيرموير إعادة التشغيل أو إعادة ضبط الراوتر لإلغاء القفل. لن تتم إعادة التشغيل تلقائيًا."
        case .nrCell(let pci,let channel,let band,let scs,let clear):
            return (clear ? "" : "PCI \(pci) · ARFCN \(channel) · n\(band) · SCS \(scs)\n") + "قد يؤدي قفل الخلية إلى انقطاع الاتصال. تأكد من القيم ودعم إصدار الفيرموير. أمر قفل 5G مذكور في ملفات الواجهة، غير مؤكد على الجهاز بعد."
        case .dns(let dns):
            return (dns.automatic ? "DNS التلقائي" : dns.primary + (dns.secondary.isEmpty ? "" : " / " + dns.secondary)) + "\nيُرسل بأمر DNS المباشر المذكور في ملفات واجهة الراوتر، غير مؤكد على الجهاز بعد. وضع IPv6 يتبع اختيارك كما في واجهة الراوتر: اليدوي يُبقي زوج IPv6 المبلّغ كما هو، والتلقائي يجعل IPv6 تلقائيًا أيضًا. قد ينقطع الإنترنت مؤقتًا."
        case .bridge:
            return "قد تفقد الوصول إلى الراوتر وتحتاج اتصال Ethernet لتعيد وضع الراوتر. لا تستخدمه دون معرفة طريقة الاستعادة. وضع الجسر مذكور في ملفات الواجهة، غير مؤكد على الجهاز بعد."
        case .resetBands:
            return "يُطبّق قناع التلقائي المعروف لهذا التطبيق على 4G ثم 5G بأمرين مستقلين؛ ليست قائمة قدرات مؤكدة للفيرموير. قد ينقطع الإنترنت."
        case .reboot: return "سينقطع اتصال جميع الأجهزة مؤقتًا. يتابع التطبيق عودة القراءة بعد طلب واحد، وقد تحتاج إلى إعادة الاتصال يدويًا."
        case .wan,.mode: return "قد ينقطع اتصال الإنترنت مؤقتًا. إن سقطت الجلسة قبل وصول الرد فقد يُعاد إرسال هذا الأمر القابل للتكرار مرة واحدة بعد إعادة تسجيل الدخول وإثبات هوية الراوتر نفسه."
        }
    }
    func readback(_ fields:[String:String]) -> String {
        guard !fields.isEmpty else { return "بانتظار قراءة جديدة من الراوتر" }
        func result(_ matched: Bool?) -> String {
            guard let matched else { return "لم تتوفر قراءة للتحقق" }
            return matched ? "الإعداد المبلّغ مطابق للطلب" : "الإعداد المبلّغ لم يطابق الطلب بعد"
        }
        switch self {
        case .mode(let mode):
            return result(NetworkMode.confirmed(fields).map { $0 == mode })
        case .dns(let dns):
            // Same normalization as the builder and the badge: a
            // reply of "Manual" or a padded address is a successful
            // apply, not a mismatch.
            func norm(_ key:String) -> String? {
                fields[key]?.trimmingCharacters(in:.whitespacesAndNewlines)
            }
            guard let mode = norm("dns_mode")?.lowercased(), !mode.isEmpty else { return result(nil) }
            guard ["auto","manual"].contains(mode) else { return result(nil) }
            if let mode6 = norm("ipv6_dns_mode")?.lowercased(), !mode6.isEmpty, mode6 != mode {
                return result(false)
            }
            if mode == "manual" {
                guard let a = norm("prefer_dns_manual"), let b = norm("standby_dns_manual"),
                      DNSChoice(primary:a,secondary:b,automatic:false) != nil else { return result(nil) }
                return result(!dns.automatic && a == dns.primary && b == dns.secondary)
            }
            return result(dns.automatic)
        case .lteCell(let pci,let channel,let clear):
            guard let p = fields["lte_pci_lock"], let c = fields["lte_earfcn_lock"] else { return result(nil) }
            let candidates = Set([Int(p),RadioNumber.hex(p).flatMap { Int(exactly:$0) }]
                .compactMap { $0 }.filter { (0...503).contains($0) })
            guard let earfcn = RadioSnapshot.channel(c,nr:false), candidates.count == 1,
                  let actual = candidates.first else { return result(nil) }
            return result(clear ? actual == 0 && earfcn == 0 : actual == pci && earfcn == channel)
        case .nrCell(let pci,let channel,let band,let scs,let clear):
            guard let raw = fields["nr5g_cell_lock"] else { return result(nil) }
            let parts = raw.components(separatedBy:",").compactMap { Int($0) }
            guard parts.count == 4, raw.components(separatedBy:",").count == 4,
                  raw == "0,0,0,0" || ((0...1007).contains(parts[0]) && (1...3279165).contains(parts[1]) &&
                  (1...1024).contains(parts[2]) && [15,30,60,120,240].contains(parts[3])) else { return result(nil) }
            return result(clear ? raw == "0,0,0,0" : raw == [pci,channel,band,scs].map{String($0)}.joined(separator:","))
        case .bridge(let enabled):
            guard let mode = fields["opms_wan_mode"], !mode.isEmpty else { return result(nil) }
            let value = mode.uppercased()
            return result(enabled ? value == "LTE_BRIDGE" : value == "PPP")
        case .wan(let connect):
            guard let status = fields["ppp_status"]?.lowercased(), !status.isEmpty else { return result(nil) }
            if ["disconnected","ppp_disconnected"].contains(status) { return result(!connect) }
            if ["connected","ppp_connected"].contains(status) { return result(connect) }
            return result(nil)
        case .reboot: return "عاد الرد من الراوتر؛ لم نتأكد من حدوث إعادة التشغيل"
        case .resetBands: return "راجع نتائج التحقق من قناعَي 4G و5G"
        }
    }
}

enum RouterOperation: String {
    case connection = "الاتصال"
    case status = "قراءة الحالة"
    case neighbor = "قراءة الجوار"
    case capability = "توافق الفيرموير"
    case bands = "تطبيق الترددات"
    case restart = "إعادة التشغيل"
}

enum DiagnosticState: String {
    case connected = "اتصال مؤكد"
    case disconnected = "غير متصل"
    case session = "جلسة الإدارة غير صالحة"
    case readFailed = "تعذّرت القراءة"
    case missingField = "المعلومة غير متاحة في الرد"
    case unknownData = "الصيغة أو الهوية غير مؤكدة"
    case fresh = "وصلت قراءة حديثة"
    case checking = "جارٍ التحقق"
    case unannounced = "الأمر غير معلن"
    case incompleteEvidence = "فحص الدعم غير مكتمل"
    case blocked = "لم يُرسل الطلب"
    case refused = "رفض الراوتر الطلب"
    case unconfirmed = "تعذّر تأكيد نتيجة الطلب"
    case accepted = "قُبل الطلب ولم تتأكد القراءة اللاحقة"
    case match = "القيمة بعد القراءة مطابقة"
    case different = "القيمة بعد القراءة مختلفة"
    case waiting = "بانتظار عودة الراوتر"
    case returned = "عاد الراوتر وتأكدت القراءة"
    case timeout = "انتهت المهلة دون تأكيد العودة"

    static func from(_ error:Error) -> Self {
        switch error {
        case RouterError.noSession, RouterError.loginRejected, RouterError.duplicateSession,
             RouterError.wrongPassword: return .session
        case RouterError.loginLocked: return .blocked
        case RouterError.staleReading, RouterError.changedNRCell,
             RouterError.tokenUnavailable, RouterError.invalidConfiguration,
             RouterError.invalidBands, RouterError.incompatibleDevice: return .blocked
        case RouterError.unsupported: return .unannounced
        case RouterError.capabilityReadFailed: return .incompleteEvidence
        case RouterError.rejected: return .refused
        case RouterError.invalidResponse: return .readFailed
        case is URLError: return .readFailed
        default: return .unconfirmed
        }
    }
}

struct DiagnosticReport {
    struct Event: Identifiable {
        let id = UUID()
        let time: Date
        let operation: RouterOperation
        let state: DiagnosticState
    }

    private(set) var events: [Event] = []
    mutating func record(_ operation:RouterOperation,_ state:DiagnosticState,at time:Date = Date()) {
        // Periodic sampling should not fill the report with the same outcome.
        if events.first(where:{ $0.operation == operation })?.state == state { return }
        events.insert(Event(time:time,operation:operation,state:state),at:0)
        if events.count > 32 { events.removeLast(events.count - 32) }
    }

    var summary: String {
        let iso = ISO8601DateFormatter()
        return (["ZTE Messi — تشخيص محلي"] + events.map {
            "\(iso.string(from:$0.time))   \($0.operation.rawValue)   \($0.state.rawValue)"
        }).joined(separator:"\n")
    }
}

struct RouterAdministration {
    // Device UI references document these fields on some MC-family builds.
    // A missing reply remains unknown. Read no credential, client list or SIM identifier.
    static let keys = [
        "apn_mode","m_profile_name","Current_index","wan_apn","ipv6_wan_apn","pdp_type","pdp_type_roaming",
        "ipv6_pdp_type","simcard_roam","modem_main_state","ConnectionMode",
        "wifi_access_sta_num","wifi_chip1_ssid1_ssid","wifi_chip2_ssid1_ssid",
        "wifi_chip1_ssid1_max_access_num","wifi_chip2_ssid1_max_access_num",
        "wifi_chip1_ssid1_access_sta_num","wifi_chip2_ssid1_access_sta_num","wifi_chip1_ssid1_wifi_coverage"
    ]
    private let fields: [String:String]
    let time: Date

    init(fields:[String:String],at time:Date) {
        self.fields = fields.filter { Self.keys.contains($0.key) }
        self.time = time
    }

    func text(_ key:String) -> String? {
        guard let value = fields[key]?.trimmingCharacters(in:.whitespacesAndNewlines), !value.isEmpty else { return nil }
        let clean = value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let result = String(String.UnicodeScalarView(clean).prefix(100))
        return result.isEmpty ? nil : result
    }

    func count(_ key:String) -> String? {
        guard let value = text(key).flatMap(Int.init), (0...4096).contains(value) else { return nil }
        return String(value)
    }

    var roaming: String? {
        switch text("simcard_roam") {
        case "Home": return "على الشبكة المحلية"
        case "Internal": return "تجوال محلي"
        case "International": return "تجوال دولي"
        default: return nil
        }
    }

    var modemState: String? {
        switch text("modem_main_state") {
        case "modem_online": return "المودم متصل"
        case "modem_offline": return "المودم غير متصل"
        case "modem_detected": return "تعرّف الراوتر على المودم"
        case "modem_undetected": return "المودم غير مكتشف"
        case "modem_sim_state": return "جارٍ التحقق من الشريحة"
        default: return nil
        }
    }
}
