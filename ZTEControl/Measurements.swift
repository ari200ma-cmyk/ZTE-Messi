import Foundation

enum SignalMetric: String, CaseIterable {
    case rsrp = "RSRP", sinr = "SINR", rsrq = "RSRQ", rssi = "RSSI"
    var unit: String { self == .rsrp || self == .rssi ? "dBm" : "dB" }
    var range: ClosedRange<Double> {
        switch self {
        case .rsrp: return -160 ... -30
        case .rsrq: return -40 ... 0
        case .sinr: return -30 ... 50
        case .rssi: return -160 ... -1
        }
    }
}

struct MeasuredCell: Identifiable {
    let band: String?
    let nr: Bool
    let channel: Int?
    let pci: Int?
    let cellID: String?
    let bandwidth: Double?
    let secondary: Bool
    let active: Bool
    let metrics: [SignalMetric:Double]
    var id: String {
        [secondary ? "S" : "P",band ?? (nr ? "n?" : "B?"),channel.map(String.init) ?? "?",pci.map(String.init) ?? "?",cellID ?? "?"].joined(separator:"/")
    }
    var identified: Bool { band != nil && pci != nil && channel != nil }
    var title: String {
        [nr ? "5G" : "4G",band ?? "التردد غير معروف","PCI",pci.map(String.init) ?? "—",nr ? "ARFCN" : "EARFCN",channel.map(String.init) ?? "—"].joined(separator:" ")
    }
    static func current(_ f:[String:String]) -> [Self] {
        let radio = RadioSnapshot(fields:f)
        var cells = [Self]()
        for nr in [false,true] {
            let band = nr ? radio.nr : radio.lte
            let keys: [SignalMetric:[String]] = nr
                ? [.rsrp:["Z5g_rsrp"],.rsrq:["Z5g_rsrq","Z5g_RSRQ"],.sinr:["Z5g_SINR"],.rssi:["Z5g_rssi","Z5g_RSSI"]]
                : [.rsrp:["lte_rsrp"],.rsrq:["lte_rsrq"],.sinr:["lte_snr"],.rssi:["lte_rssi"]]
            var metrics = [SignalMetric:Double]()
            for (metric,names) in keys {
                let readings = Set(names.compactMap { RadioNumber.double(f[$0],range:metric.range) })
                if readings.count == 1 { metrics[metric] = readings.first }
            }
            let ch = radio.channel(nr:nr)
            let pci = RouterProtocol.pci(f[nr ? "nr5g_pci" : "lte_pci"],nr:nr).flatMap { Int($0) }
            let ids = nr ? ["nr5g_cell_id","Z5g_CELL_ID"] : ["cell_id"]
            let idValues = Set(ids.compactMap { RadioNumber.hex(f[$0]) }.filter { $0 > 0 && $0 <= (nr ? 0xFFFFFFFFF : 0xFFFFFFF) })
            let cid = idValues.count == 1 ? idValues.first : nil
            let widths = Set(nr ? ["nr5g_action_bandwidth","nr5g_bandwidth"].compactMap { RadioNumber.double(f[$0],range:0.1...400) } : [])
            let width = nr ? (widths.count == 1 ? widths.first : nil) : radio.primaryBandwidth
            let active = nr ? radio.liveNR : radio.liveLTE
            guard band != nil || (active && !metrics.isEmpty) else { continue }
            // Reported metrics stay visible even when activity is not
            // confirmed; the header labels that state and `active` still
            // gates series, rows and game context.
            cells.append(Self(band:band,nr:nr,channel:ch,pci:pci,cellID:cid.map { String($0,radix:16) },bandwidth:width,
                              secondary:false,active:active,metrics:metrics))
        }
        var seen = Set<String>()
        let aggregated = radio.lteCAActive && cells.contains { !$0.nr && $0.active }
        for s in radio.secondary.prefix(16) {
            // Reported secondary signal stays visible even before CA
            // aggregation is confirmed; `active` still gates series, rows
            // and game context, and the header says activity is unconfirmed.
            var metrics = [SignalMetric:Double]()
            metrics[.rsrp] = s.rsrp
            metrics[.sinr] = s.sinr
            let cell = Self(band:"B\(s.band)",nr:false,channel:Int(s.channel),pci:s.pci.flatMap { Int($0) },
                            cellID:nil,
                            bandwidth:s.bandwidth,secondary:true,active:aggregated,metrics:metrics)
            if seen.insert(cell.id).inserted { cells.append(cell) }
        }
        return cells
    }
}

struct MetricSeries {
    struct Point: Identifiable {
        let id: Date
        let value: Double
    }
    let points: [Point]
    var best: Double? { points.map(\.value).max() }
    var delta: Double? {
        guard points.count >= 2, let last = points.last else { return nil }
        return last.value - points[points.count-2].value
    }
}
struct CellLog {
    struct Frame {
        let date: Date
        let cells: [MeasuredCell]
    }
    private(set) var frames: [Frame] = []
    mutating func record(_ fields:[String:String],at date:Date) {
        if let last = frames.last, date <= last.date { frames.removeAll() }
        frames.append(Frame(date:date,cells:MeasuredCell.current(fields)))
        if frames.count > 120 { frames.removeFirst(frames.count-120) }
    }
    func series(_ cell:MeasuredCell,_ metric:SignalMetric,window:TimeInterval) -> MetricSeries {
        guard let end = frames.last?.date, cell.identified else { return MetricSeries(points:[]) }
        var previous = end
        var points = [MetricSeries.Point]()
        // A gap, a missing metric or a change of cell breaks continuity.
        for frame in frames.reversed() {
            guard end.timeIntervalSince(frame.date) <= window, previous.timeIntervalSince(frame.date) <= 6,
                  let value = frame.cells.first(where:{ $0.id == cell.id && $0.active })?.metrics[metric] else { break }
            points.append(.init(id:frame.date,value:value))
            previous = frame.date
        }
        return MetricSeries(points:points.reversed())
    }
}

struct GameContext: Codable, Equatable {
    let mode: String
    let carriers: [String]
    let evidenceVersion: Int?
    var verified: Bool { evidenceVersion == 1 }
    init(mode: String, carriers: [String], evidenceVersion: Int?) {
        self.mode = mode; self.carriers = carriers
        self.evidenceVersion = evidenceVersion
    }
    /// Material equality for guarding a running measurement: the
    /// primary carrier(s) and the network mode must stay, but a
    /// secondary CA carrier appearing or dropping (and the LTE/LTE+
    /// label flipping with it) is routine aggregation churn, not a
    /// different measurement context. Full equality kept cancelling
    /// long measurements for that churn alone. Saved-record
    /// comparability still uses full equality.
    func materiallyMatches(_ other: GameContext) -> Bool {
        func normalizedMode(_ mode: String) -> String {
            var text = mode
            for (ca, plain) in [("LTE+", "LTE"), ("4G+", "4G"), ("5G+", "5G"),
                                ("LTE_CA", "LTE"), ("LTE-A", "LTE"), ("LTE CA", "LTE")] {
                text = text.replacingOccurrences(of: ca, with: plain)
            }
            return text
        }
        let mine = carriers.filter { $0.hasPrefix("P/") }
        let theirs = other.carriers.filter { $0.hasPrefix("P/") }
        guard !mine.isEmpty, !theirs.isEmpty else { return self == other }
        return normalizedMode(mode) == normalizedMode(other.mode)
            && mine.sorted() == theirs.sorted()
    }
    init?(_ fields:[String:String]) {
        let radio = RadioSnapshot(fields:fields)
        let active = MeasuredCell.current(fields).filter(\.active)
        guard let configured = NetworkMode.confirmed(fields), radio.attachment != .unknown,
              !active.isEmpty, active.allSatisfy(\.identified),
              active.contains(where:{ !$0.secondary }) else { return nil }
        if radio.attachment == .nsa && radio.dual != .active { return nil }
        if radio.attachment == .sa && (configured == .nsa || !radio.liveNR) { return nil }
        if radio.attachment == .nr && !radio.liveNR { return nil }
        // A verified context must not certify a contradictory pair:
        // LTE attachment under Only_5G, or SA/NSA/NR attachment
        // under Only_LTE/Only_WCDMA, means one of the two readings
        // is stale, so probe records would compare unlike contexts.
        switch configured {
        case .sa:
            guard radio.attachment == .sa || radio.attachment == .nr else { return nil }
        case .lte, .wcdma:
            guard radio.attachment == .lte || radio.attachment == .legacy else { return nil }
        case .nsa:
            guard radio.attachment == .nsa || radio.attachment == .lte else { return nil }
        case .auto, .autoAlt, .networkAuto:
            break
        }
        if radio.lteCAActive {
            let rawCount = fields["lte_multi_ca_scell_info"]?.split(separator:";").count ?? 0
            guard !radio.secondary.isEmpty, rawCount == 0 || rawCount == radio.secondary.count else { return nil }
        }
        evidenceVersion = 1
        mode = configured.rawValue + " · " + radio.mode
        // Saved contexts must not persist the cell ID: it can
        // approximate tower location and lives in UserDefaults.
        // Dropping the last id component makes pre-change records
        // incomparable, which is the safe direction.
        carriers = active.map { $0.id.split(separator:"/").dropLast().joined(separator:"/") }.sorted()
    }
}

struct GameRecord: Identifiable, Codable {
    let id: UUID
    let date: Date
    let target: String
    let kind: ProbeKind
    let context: GameContext?
    let label: String
    let samples: [Double?]
    // Gaming metadata, optional so gaming.v1 records written before
    // the catalog existed still decode (synthesized Codable uses
    // decodeIfPresent for optionals).
    let serverID: String?
    let serverTitle: String?
    let gameTitle: String?
    let cityTitle: String?
    let targetKind: GamingTargetKind?
    init(kind:ProbeKind,context:GameContext?,label:String,samples:[Double?]) {
        id = UUID()
        date = Date()
        // Endpoint as probed: ICMP has no port, UDP DNS is 53.
        target = kind == .icmp ? "1.1.1.1"
            : kind == .udpDNS ? "1.1.1.1:53" : "1.1.1.1:443"
        self.kind = kind
        self.context = context
        self.label = String(label.trimmingCharacters(in:.whitespacesAndNewlines).prefix(40))
        self.samples = samples
        serverID = nil; serverTitle = nil; gameTitle = nil
        cityTitle = nil; targetKind = nil
    }
    init(target:GamingTarget,kind:ProbeKind,context:GameContext?,label:String,samples:[Double?]) {
        id = UUID()
        date = Date()
        self.kind = kind
        self.context = context
        self.label = String(label.trimmingCharacters(in:.whitespacesAndNewlines).prefix(40))
        self.samples = samples
        gameTitle = target.game?.title
        cityTitle = target.city?.title ?? (target.kind == .valveRelay && Self.valvePop(fromID: target.id) == "fuj" ? "الفجيرة" : nil)
        targetKind = target.kind
        if target.kind == .valveRelay {
            // Valve relay addresses are fetched live and promised
            // never stored: keep only the pop (dxb/fuj) so records
            // stay comparable without persisting the address.
            let pop = Self.valvePop(fromID: target.id)
            let popTitle = target.city?.title ?? Self.valvePopTitle(pop)
            self.target = "وسيط Valve (\(popTitle)) — العنوان لا يُخزَّن"
            serverID = "valve-\(pop)"
            serverTitle = "وسيط Valve — \(popTitle)"
        } else {
            self.target = target.endpointDescription(method: kind)
            serverID = target.id
            serverTitle = target.title
        }
    }
    private init(id:UUID,date:Date,target:String,kind:ProbeKind,context:GameContext?,
                 label:String,samples:[Double?],serverID:String?,serverTitle:String?,
                 gameTitle:String?,cityTitle:String?,targetKind:GamingTargetKind?) {
        self.id = id; self.date = date; self.target = target; self.kind = kind
        self.context = context; self.label = label; self.samples = samples
        self.serverID = serverID; self.serverTitle = serverTitle
        self.gameTitle = gameTitle; self.cityTitle = cityTitle
        self.targetKind = targetKind
    }
    static func valvePop(fromID id:String) -> String {
        let parts = id.split(separator:"-")
        return parts.count >= 2 ? String(parts[1]) : "relay"
    }
    /// Display name for a relay pop; the raw code stays only in
    /// serverID, never in text the user reads.
    static func valvePopTitle(_ pop:String) -> String {
        switch pop {
        case "dxb": return "دبي"
        case "fuj": return "الفجيرة"
        default: return "نقطة ترحيل"
        }
    }
    /// Records written before the no-store rule may carry a relay
    /// address in target/serverID/serverTitle; scrubbing removes it
    /// while keeping the pop identity for comparison.
    var scrubbed: GameRecord {
        guard targetKind == .valveRelay else { return self }
        let pop = serverID.map(Self.valvePop(fromID:)) ?? "relay"
        let popTitle = cityTitle ?? Self.valvePopTitle(pop)
        let cleanTarget = "وسيط Valve (\(popTitle)) — العنوان لا يُخزَّن"
        let cleanID = "valve-\(pop)"
        let cleanTitle = "وسيط Valve — \(popTitle)"
        guard target != cleanTarget || serverID != cleanID
                || serverTitle != cleanTitle else { return self }
        return GameRecord(id:id,date:date,target:cleanTarget,kind:kind,
                          context:context,label:label,samples:samples,
                          serverID:cleanID,serverTitle:cleanTitle,
                          gameTitle:gameTitle,cityTitle:cityTitle,
                          targetKind:targetKind)
    }
    var needsScrub: Bool {
        scrubbed.target != target || scrubbed.serverID != serverID
            || scrubbed.serverTitle != serverTitle
    }
    var summary: ProbeSummary { ProbeSummary(samples:samples) }
    func comparable(_ other:Self) -> Bool {
        // Same game, same documented destination, same kind of
        // target, same method, same sample count, same verified
        // radio context. A region estimate to 1.1.1.1 must never
        // rank against a game destination that shares the address.
        kind == other.kind && target == other.target &&
        serverID == other.serverID && gameTitle == other.gameTitle &&
        targetKind == other.targetKind &&
        context?.verified == true && context == other.context &&
        !samples.isEmpty && samples.count == other.samples.count
    }
    func ranked(_ records:[Self]) -> [Self] {
        records.filter { comparable($0) && $0.summary.median != nil }.sorted {
            let a = $0.summary, b = $1.summary
            if a.failurePercent != b.failurePercent { return (a.failurePercent ?? 100) < (b.failurePercent ?? 100) }
            if a.median != b.median { return (a.median ?? .infinity) < (b.median ?? .infinity) }
            return (a.jitter ?? .infinity) < (b.jitter ?? .infinity)
        }
    }
}

// Session-local, strictly typed allowlist. Never retain the goform response.
struct PreviousSettings {
    private let router: UUID
    private let epoch: Int
    private(set) var lte: Set<Int>?
    private(set) var nr: Set<Int>?
    private(set) var nrSource:NRMaskSource?
    private(set) var mode: NetworkMode?
    enum Setting { case lte, nr, mode }
    func updating(_ setting:Setting,from snapshot:Self) -> Self {
        var result = self
        switch setting {
        case .lte: result.lte = snapshot.lte
        case .nr: result.nr = snapshot.nr; result.nrSource = snapshot.nrSource
        case .mode: result.mode = snapshot.mode
        }
        return result
    }
    init(router:UUID,epoch:Int,fields:[String:String]) {
        self.router = router
        self.epoch = epoch
        let radio = RadioSnapshot(fields:fields)
        func supported(_ nr:Bool) -> Set<Int>? {
            guard let bands = BandAudit.configured(radio,nr:nr), !bands.isEmpty,
                  bands.isSubset(of:Set(nr ? RouterProtocol.nrBands : RouterProtocol.lteBands)) else { return nil }
            return bands
        }
        lte = supported(false)
        nr = supported(true)
        nrSource = NRMaskReading(radio).source
        mode = NetworkMode.confirmed(fields)
    }
    func matches(_ current:UUID?,epoch:Int) -> Bool { router == current && self.epoch == epoch }
}

struct CellRow: Identifiable {
    let id: String
    let generation: Int
    let band: String?
    let channel: Int?
    let pci: Int?
    let metrics: [SignalMetric:Double]
    let time: Date?
    static func nearby(_ raw:String?) -> [Self] { nearby(NeighborCell.parse(raw)) }
    static func nearby(_ cells:[NeighborCell],at date:Date? = nil) -> [Self] {
        cells.map { cell in
            var values = [SignalMetric:Double]()
            if !cell.hasUnverifiedFormat {
                values[.rsrp] = cell.rsrp
                values[.rsrq] = cell.rsrq
            }
            return Self(id:cell.id,generation:4,band:cell.band,channel:cell.channel,pci:cell.pci,metrics:values,time:date)
        }
    }
    static func rows(_ cells:[MeasuredCell],at date:Date? = nil) -> [Self] {
        cells.filter(\.active).map {
            Self(id:$0.id,generation:$0.nr ? 5 : 4,band:$0.band,channel:$0.channel,pci:$0.pci,metrics:$0.metrics,time:date)
        }
    }
    static func sorted(_ rows:[Self],by metric:SignalMetric,generation:Int) -> [Self] {
        rows.filter { generation == 0 || $0.generation == generation }.sorted {
            let a = $0.metrics[metric], b = $1.metrics[metric]
            if a == b { return $0.id < $1.id }
            return (a ?? -.infinity) > (b ?? -.infinity)
        }
    }
}

extension CellLog {
    var recentCells: [CellRow] {
        var latest = [String:CellRow]()
        for frame in frames.reversed() {
            for row in CellRow.rows(frame.cells.filter(\.identified),at:frame.date) where latest[row.id] == nil {
                latest[row.id] = row
            }
            if latest.count >= 128 { break }
        }
        return Array(latest.values.sorted {
            let a = $0.time ?? .distantPast, b = $1.time ?? .distantPast
            return a == b ? $0.id < $1.id : a > b
        }.prefix(128))
    }
}

// A prefilled lock is tied to the reported carrier, not to its changing signal.
struct NRLockTarget:Equatable, Sendable {
    let identity:String
    let pci:Int, channel:Int, band:Int

    init?(_ fields:[String:String]) {
        guard let cell = MeasuredCell.current(fields).first(where:{ $0.nr && $0.active && $0.identified }),
              let pci = cell.pci, let channel = cell.channel, let name = cell.band,
              let band = Int(name.dropFirst()), RouterProtocol.nrBands.contains(band) else { return nil }
        // nr5g_pci radix is unproven in service.js: a purely numeric
        // value whose decimal and hex readings differ cannot seed a lock.
        if let raw = fields["nr5g_pci"]?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased(),
           !raw.hasPrefix("0x"), raw.utf8.allSatisfy({ (48...57).contains($0) }),
           let dec = Int(raw), dec != pci { return nil }
        let ids = ["nr5g_cell_id","Z5g_CELL_ID"].compactMap { RadioNumber.hex(fields[$0]) }.filter { $0 > 0 }
        guard Set(ids).count <= 1, ids.allSatisfy({ $0 <= 0xFFFFFFFFF }) else { return nil }
        self.identity = cell.id
        self.pci = pci
        self.channel = channel
        self.band = band
    }
    func matches(pci:Int,channel:Int,band:Int) -> Bool {
        self.pci == pci && self.channel == channel && self.band == band
    }
}

enum NRLockSource:Equatable, Sendable {
    case manual
    case current(NRLockTarget)
}

struct NRLockDraft {
    var pci = "" { didSet { if pci != oldValue { scs = "" } } }
    var channel = "" { didSet { if channel != oldValue { scs = "" } } }
    var band = "" { didSet { if band != oldValue { scs = "" } } }
    var scs = ""
    private(set) var observed:NRLockTarget?
    var source:NRLockSource { observed.map(NRLockSource.current) ?? .manual }
    mutating func fill(from fields:[String:String]) {
        guard let target = NRLockTarget(fields) else { return }
        observed = target
        pci = String(target.pci)
        channel = String(target.channel)
        band = String(target.band)
        scs = ""
    }
    func matches(_ fields:[String:String]) -> Bool {
        guard let observed else { return true }
        return observed == NRLockTarget(fields)
    }
    var command:AdvancedCommand? {
        guard let p = Int(pci.trimmingCharacters(in:.whitespacesAndNewlines)), (0...1007).contains(p),
              let c = Int(channel.trimmingCharacters(in:.whitespacesAndNewlines)), (1...3279165).contains(c),
              let b = Int(band.trimmingCharacters(in:.whitespacesAndNewlines)), RouterProtocol.nrBands.contains(b),
              let s = Int(scs.trimmingCharacters(in:.whitespacesAndNewlines)), [15,30,60,120,240].contains(s),
              observed?.matches(pci:p,channel:c,band:b) != false else { return nil }
        return .nrCell(p,c,b,s,false)
    }
}
