import Foundation

// Gaming Ping / Servers / Speedtest catalog and pure measurement logic.
//
// Honesty rules encoded here (verified research, 2027-01-01):
// - No public Speedtest.net (Ookla license) or Fast.com (no API) server
//   can be embedded for the eight cities; the in-app speed test uses
//   Cloudflare's anycast endpoint and says so. M-Lab NDT7 is the open
//   alternative and is not claimed until implemented.
// - Cloudflare anycast answers from the nearest PoP; a single city
//   cannot be targeted. PoPs exist in Dammam, Riyadh, Jeddah, Manama,
//   Dubai, Doha and Kuwait City, but not Abu Dhabi. The actual PoP is
//   read back from the trace response and displayed.
// - Documented destinations live in GameServers.json (bundled
//   resource, schemaVersion 1, verified 2027-01-01) with region/city,
//   host, protocol/port, source + URL, server type and measurability
//   per entry; the fallback table below mirrors it and a gate checks
//   the two agree. Fortnite has three official ICMP ping hosts
//   (Bahrain/Mumbai/Israel). CS2 exposes Valve SDR relay addresses
//   live via GetSDRConfig (Dubai/Fujairah, up to two per PoP, never
//   stored); a relay is not a match server. Apex (AWS GameLift,
//   me-south-1) and Siege (Azure PlayFab QoS, UAE North) have real
//   UDP echo beacons with documented wire formats; a beacon measures
//   the hosting region, not a specific match server. Valorant, PUBG,
//   Call of Duty, Overwatch 2, League of Legends and Rocket League
//   have no trustworthy published destination, so they are shown as a
//   labelled region estimate to the nearest Cloudflare PoP, never as
//   the game's server. Methodology ideas only (no copied code, no
//   third-party servers) were taken from Cloudflare's MIT speed test,
//   LagLens (MIT statistics/diagnosis) and MIT UDP-echo designs.

enum GamingCity: String, CaseIterable, Identifiable, Codable {
    case riyadh, jeddah, dammam, kuwait, manama, doha, dubai, abuDhabi
    var id: String { rawValue }
    var title: String {
        switch self {
        case .riyadh: return "الرياض"
        case .jeddah: return "جدة"
        case .dammam: return "الدمام"
        case .kuwait: return "مدينة الكويت"
        case .manama: return "المنامة"
        case .doha: return "الدوحة"
        case .dubai: return "دبي"
        case .abuDhabi: return "أبوظبي"
        }
    }
    var country: String {
        switch self {
        case .riyadh, .jeddah, .dammam: return "السعودية"
        case .kuwait: return "الكويت"
        case .manama: return "البحرين"
        case .doha: return "قطر"
        case .dubai, .abuDhabi: return "الإمارات"
        }
    }
    /// Cloudflare PoP code for the city, nil when Cloudflare has no PoP
    /// there (Abu Dhabi): anycast then answers from a neighbouring PoP.
    var cloudflarePoP: String? {
        switch self {
        case .riyadh: return "RUH"
        case .jeddah: return "JED"
        case .dammam: return "DMM"
        case .kuwait: return "KWI"
        case .manama: return "BAH"
        case .doha: return "DOH"
        case .dubai: return "DXB"
        case .abuDhabi: return nil
        }
    }
    static func fromPoP(_ code: String) -> GamingCity? {
        allCases.first { $0.cloudflarePoP == code.uppercased() }
    }
}

enum GamingGame: String, CaseIterable, Identifiable, Codable {
    case valorant, cs2, pubg, fortnite, apex, callOfDuty, overwatch2, siege, leagueOfLegends, rocketLeague
    var id: String { rawValue }
    var title: String {
        switch self {
        case .valorant: return "Valorant"
        case .cs2: return "Counter-Strike 2"
        case .pubg: return "PUBG"
        case .fortnite: return "Fortnite"
        case .apex: return "Apex Legends"
        case .callOfDuty: return "Call of Duty"
        case .overwatch2: return "Overwatch 2"
        case .siege: return "Rainbow Six Siege"
        case .leagueOfLegends: return "League of Legends"
        case .rocketLeague: return "Rocket League"
        }
    }
    /// Steam app id for the live Valve SDR config, where one exists.
    var steamAppID: Int? {
        switch self {
        case .cs2: return 730
        default: return nil
        }
    }
    var evidenceNote: String {
        switch self {
        case .fortnite:
            return "ثلاث نقاط ping منسوبة إلى Epic (البحرين ومومباي وإسرائيل) وموثقة بحثيًا من مصدر ثالث، لا من وثائق Epic الرسمية. نقطة اختبار، ليست بالضرورة خادم مباراتك."
        case .cs2:
            return "عناوين وسيط Valve تُجلب حيًا من خدمة GetSDRConfig (دبي والفجيرة، حتى عنوانين لكل موقع). الوسيط ليس خادم مباراة، ولا يُعرض تقدير منطقة بدلًا منه."
        case .apex:
            return "منارة صدى UDP من Amazon GameLift في البحرين (me-south-1:7770)؛ المصدر يثبت المنارة والمنطقة، ولا يثبت أن Apex تستخدم هذا المضيف بعينه. تقيس منطقة الاستضافة لا خادم مباراة."
        case .siege:
            return "منارة جودة اتصال من Microsoft PlayFab في منطقة Azure بالإمارات (UDP 3075)؛ المصدر يثبت منارة المنطقة، ولا يثبت أن Siege تستخدم هذا المضيف بعينه. تقيس منطقة الاستضافة لا خادم مباراة."
        default:
            return "لا وجهة موثوقة منشورة لهذه اللعبة؛ المعروض تقدير منطقة إلى أقرب نقطة Cloudflare، وليس خادم مباراة."
        }
    }
}

/// What a measurement actually points at. The label is shown verbatim
/// in the UI and saved with the record so an estimate can never be
/// mistaken for a game server later.
enum GamingTargetKind: String, Codable {
    case officialICMP, valveRelay, udpBeacon, regionEstimate, cloudflareNearest, dnsResolver
    var label: String {
        switch self {
        case .officialICMP: return "نقطة اختبار منسوبة للعبة (ICMP) — توثيق بحثي من مصدر ثالث"
        case .valveRelay: return "وسيط Valve (ليس خادم مباراة)"
        case .udpBeacon: return "منارة صدى لمنطقة الاستضافة (ليست خادم مباراة)"
        case .regionEstimate: return "تقدير منطقة — ليس خادم مباراة"
        case .cloudflareNearest: return "أقرب نقطة Cloudflare إليك"
        case .dnsResolver: return "خادم أسماء عام (DNS)"
        }
    }
    var isEstimate: Bool { self == .regionEstimate }
}

/// Wire format of a documented UDP echo beacon.
enum BeaconKind: String, Codable {
    case gameLift, playFab
}

struct GamingTarget: Identifiable, Equatable {
    let id: String
    let title: String
    let host: String
    let port: UInt16?
    let kind: GamingTargetKind
    let game: GamingGame?
    let city: GamingCity?
    /// Methods that are meaningful for this target, in display order.
    let methods: [ProbeKind]
    // Provenance from GameServers.json, shown in the UI so every
    // destination states where it came from and what it really is.
    let region: String?
    let sourceName: String?
    let sourceURL: String?
    let verifiedAt: String?
    let serverType: String?
    let beacon: BeaconKind?

    init(id: String, title: String, host: String, port: UInt16?,
         kind: GamingTargetKind, game: GamingGame?, city: GamingCity?,
         methods: [ProbeKind], region: String? = nil,
         sourceName: String? = nil, sourceURL: String? = nil,
         verifiedAt: String? = nil, serverType: String? = nil,
         beacon: BeaconKind? = nil) {
        self.id = id; self.title = title; self.host = host; self.port = port
        self.kind = kind; self.game = game; self.city = city
        self.methods = methods; self.region = region
        self.sourceName = sourceName; self.sourceURL = sourceURL
        self.verifiedAt = verifiedAt; self.serverType = serverType
        self.beacon = beacon
    }
    var targetDescription: String {
        if let port { return "\(host):\(port)" }
        return host
    }
    /// Endpoint as actually probed by `method`: ICMP has no port,
    /// UDP DNS is always 53 and TCP uses the target port (443 for
    /// the Cloudflare estimate). Showing the catalog port for every
    /// method would label an ICMP/DNS record as :443.
    func endpointDescription(method: ProbeKind) -> String {
        switch method {
        case .icmp: return host
        case .tcp: return "\(host):\(port ?? 443)"
        case .udpDNS: return "\(host):53"
        case .udpBeacon: return port.map { "\(host):\($0)" } ?? host
        }
    }
    /// Arabic display name for the stored server-type code; the raw
    /// code (pingHost, udpBeacon…) never reaches the screen.
    var serverTypeLabel: String? { serverType.map(GamingServerType.label) }
}

/// Arabic labels for the documented server-type codes.
enum GamingServerType {
    static func label(_ code: String) -> String {
        switch code {
        case "pingHost": return "نقطة اختبار موثقة بحثيًا (مصدر ثالث)"
        case "udpBeacon": return "منارة صدى لمنطقة الاستضافة"
        case "valveRelay": return "وسيط اتصال يُجلب حيًا"
        case "regionEstimate": return "تقدير منطقة"
        case "anycastPoP": return "نقطة توجيه للأقرب"
        case "dnsResolver": return "خادم أسماء عام"
        case "none": return "لا وجهة موثوقة"
        default: return "نوع وجهة موثق"
        }
    }
}

/// One documented destination row of GameServers.json. `host == nil`
/// means there is no trustworthy static destination: either none
/// exists (`availability == "none"`, `measurable == false`) or the
/// address is fetched live and never stored (`availability == "live"`,
/// CS2 relays). Server types are never conflated: pingHost,
/// udpBeacon and valveRelay are not match servers.
struct GameServerEntry: Codable, Equatable, Identifiable {
    let id: String
    let game: String
    let region: String
    let city: String?
    let host: String?
    let port: Int?
    let protocolName: String?
    let source: String
    let sourceURL: String?
    let verifiedAt: String
    let serverType: String
    let measurable: Bool
    let availability: String
    let note: String
    enum CodingKeys: String, CodingKey {
        case id, game, region, city, host, port, source, sourceURL
        case verifiedAt, serverType, measurable, availability, note
        case protocolName = "protocol"
    }
    var gameValue: GamingGame? { GamingGame(rawValue: game) }
    var serverTypeLabel: String { GamingServerType.label(serverType) }
}

struct GameServerDatabase: Codable {
    let schemaVersion: Int
    let verifiedAt: String
    let note: String
    let entries: [GameServerEntry]
}

enum GamingCatalog {
    static let sampleCount = 30
    static let sampleIntervalMS = 250
    /// Discovery probes every documented destination, so it uses
    /// fewer samples per destination to stay bounded in time.
    static let discoverySampleCount = 10
    /// GameLift beacons allow 3 transactions/second per sender
    /// IP+port; 400 ms spacing keeps a single flow under that.
    static let beaconIntervalMS = 400
    static let verifiedAt = "2027-01-01"

    /// Bundled GameServers.json when present and valid; the mirrored
    /// fallback table otherwise (Linux checks, damaged resource).
    /// A Python gate asserts both carry the same ids and hosts.
    static let entries: [GameServerEntry] = bundledEntries() ?? fallbackEntries

    static func bundledEntries() -> [GameServerEntry]? {
        guard let url = Bundle.main.url(forResource: "GameServers", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let db = try? JSONDecoder().decode(GameServerDatabase.self, from: data),
              isValidDatabase(db)
        else { return nil }
        return db.entries
    }

    /// Strict shape check for the bundled database: a damaged or
    /// edited resource must fall back to the mirrored table instead
    /// of surfacing a guessed host, a wrong port/protocol pair or a
    /// stored live-relay address. Pure, so checks can exercise it.
    /// A `yyyy-MM-dd` calendar date. The database may be re-verified
    /// on a newer date than the mirrored fallback table: pinning the
    /// bundled JSON to one hardcoded date made a legitimate update
    /// silently fall back to the stale table, so validity requires a
    /// well-formed date and per-entry agreement with it instead.
    static func isValidVerifiedDate(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2,
              parts[2].count == 2,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let year = Int(parts[0]), let month = Int(parts[1]),
              let day = Int(parts[2]),
              (2020...2100).contains(year), (1...12).contains(month),
              (1...31).contains(day)
        else { return false }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let monthDays = [31, leap ? 29 : 28, 31, 30, 31, 30,
                         31, 31, 30, 31, 30, 31]
        return day <= monthDays[month - 1]
    }

    static func isValidDatabase(_ db: GameServerDatabase) -> Bool {
        guard db.schemaVersion == 1, isValidVerifiedDate(db.verifiedAt),
              !db.note.isEmpty, db.entries.count == 13,
              Set(db.entries.map(\.id)).count == db.entries.count,
              Set(db.entries.map(\.game)) == Set(GamingGame.allCases.map(\.rawValue)),
              db.entries.filter(\.measurable).count == 7
        else { return false }
        guard db.entries.allSatisfy({ isValidEntry($0, verifiedAt: db.verifiedAt) })
        else { return false }
        // Per-game distribution is part of the documented truth:
        // swapping measurability between games kept every count
        // above green while ranking a region estimate as documented.
        let expected: [GamingGame: (measurable: Int, type: String)] = [
            .fortnite: (3, "pingHost"), .cs2: (2, "valveRelay"),
            .apex: (1, "udpBeacon"), .siege: (1, "udpBeacon"),
            .valorant: (0, "none"), .pubg: (0, "none"),
            .callOfDuty: (0, "none"), .overwatch2: (0, "none"),
            .leagueOfLegends: (0, "none"), .rocketLeague: (0, "none"),
        ]
        // CS2's two live rows are measurable; the six estimate-only
        // games contribute one none row each, Fortnite three.
        return GamingGame.allCases.allSatisfy { game in
            guard let want = expected[game] else { return false }
            let rows = db.entries.filter { $0.game == game.rawValue }
            return rows.filter(\.measurable).count == want.measurable
                && rows.allSatisfy { $0.serverType == want.type }
        }
    }

    static func isValidEntry(_ entry: GameServerEntry,
                             verifiedAt: String = GamingCatalog.verifiedAt) -> Bool {
        guard entry.gameValue != nil, entry.verifiedAt == verifiedAt,
              !entry.id.isEmpty, !entry.region.isEmpty,
              !entry.source.isEmpty, !entry.note.isEmpty,
              entry.sourceURL.map({ $0.hasPrefix("https://") }) ?? true
        else { return false }
        switch entry.availability {
        case "static":
            guard entry.measurable, let host = entry.host,
                  isHostname(host) else { return false }
            switch entry.serverType {
            case "pingHost":
                return entry.protocolName == "ICMP" && entry.port == nil
            case "udpBeacon":
                return entry.protocolName == "UDP"
                    && entry.port.map({ (1...65535).contains($0) }) == true
            default:
                return false
            }
        case "live":
            // Live relays are fetched, never stored in the database.
            return entry.measurable && entry.host == nil && entry.port == nil
                && entry.game == GamingGame.cs2.rawValue
                && entry.serverType == "valveRelay"
                && entry.protocolName == "ICMP"
                && entry.sourceURL != nil
        case "none":
            return !entry.measurable && entry.host == nil
                && entry.port == nil && entry.protocolName == nil
                && entry.serverType == "none"
        default:
            return false
        }
    }

    /// A dotted hostname of DNS labels, never an IP literal: static
    /// destinations are documented names, and a bare address in the
    /// database would be an undocumented stored target.
    static func isHostname(_ host: String) -> Bool {
        guard host.count <= 253, host.contains("."),
              !PublicIPv4.isPublic(host) else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        // A private/reserved IPv4 literal (192.168.0.1) is not public,
        // so the guard above let it through as a "hostname" of numeric
        // labels. An all-numeric dotted string is an address, never a
        // documented name.
        guard !labels.allSatisfy({ label in
            !label.isEmpty && label.utf8.allSatisfy { (48...57).contains($0) }
        }) else { return false }
        return labels
            .allSatisfy { label in
                !label.isEmpty && label.count <= 63
                    && !label.hasPrefix("-") && !label.hasSuffix("-")
                    && label.utf8.allSatisfy {
                        (48...57).contains($0) || (65...90).contains($0)
                            || (97...122).contains($0) || $0 == 45
                    }
            }
    }

    static func entries(for game: GamingGame) -> [GameServerEntry] {
        entries.filter { $0.game == game.rawValue }
    }

    /// Static, measurable destinations of a game (Fortnite ping
    /// hosts, Apex/Siege UDP beacons). CS2 relays arrive live and
    /// are added by the engine; games without a destination get
    /// only the labelled region estimate here.
    static func targets(for game: GamingGame) -> [GamingTarget] {
        let real = entries(for: game).compactMap { target(from: $0) }
        if !real.isEmpty { return real }
        // CS2 has documented live relays: showing a region estimate
        // beside (or instead of) them would mix two different
        // measurements under one game. No relays fetched yet means
        // an honest empty state, never an estimate.
        if game == .cs2 { return [] }
        return [regionEstimate(for: game)]
    }

    static func hasDocumentedDestination(_ game: GamingGame) -> Bool {
        entries(for: game).contains { $0.measurable }
    }

    static func target(from entry: GameServerEntry) -> GamingTarget? {
        guard entry.measurable, entry.availability == "static",
              let host = entry.host, let game = entry.gameValue else { return nil }
        let isBeacon = entry.serverType == "udpBeacon"
        let beacon: BeaconKind? = game == .apex ? .gameLift : (game == .siege ? .playFab : nil)
        if isBeacon && beacon == nil { return nil }
        return GamingTarget(
            id: entry.id, title: "\(game.title) — \(entry.city ?? entry.region)",
            host: host, port: entry.port.flatMap { UInt16(exactly: $0) },
            kind: isBeacon ? .udpBeacon : .officialICMP, game: game,
            city: entry.city == "المنامة" ? .manama : (entry.city == "دبي" ? .dubai : nil),
            methods: isBeacon ? [.udpBeacon] : [.icmp],
            region: entry.region, sourceName: entry.source,
            sourceURL: entry.sourceURL, verifiedAt: entry.verifiedAt,
            serverType: entry.serverType, beacon: beacon)
    }

    static func regionEstimate(for game: GamingGame) -> GamingTarget {
        GamingTarget(id: "estimate-\(game.rawValue)", title: "\(game.title) — تقدير منطقة",
                     host: "1.1.1.1", port: 443, kind: .regionEstimate,
                     game: game, city: nil, methods: [.icmp, .tcp, .udpDNS],
                     region: "أقرب نقطة Cloudflare إليك",
                     sourceName: "Cloudflare — لا وجهة موثوقة منشورة لهذه اللعبة",
                     sourceURL: "https://speed.cloudflare.com/",
                     verifiedAt: verifiedAt, serverType: "regionEstimate")
    }

    static var cloudflareNearest: GamingTarget {
        GamingTarget(id: "cloudflare-nearest", title: "Cloudflare — أقرب نقطة",
                     host: "1.1.1.1", port: 443, kind: .cloudflareNearest,
                     game: nil, city: nil, methods: [.icmp, .tcp, .udpDNS],
                     region: "أقرب نقطة Cloudflare إليك",
                     sourceName: "Cloudflare", sourceURL: "https://speed.cloudflare.com/",
                     verifiedAt: verifiedAt, serverType: "anycastPoP")
    }

    static var dnsResolvers: [GamingTarget] {
        [GamingTarget(id: "dns-cloudflare", title: "خادم أسماء Cloudflare", host: "1.1.1.1",
                      port: 53, kind: .dnsResolver, game: nil, city: nil, methods: [.udpDNS],
                      sourceName: "Cloudflare", verifiedAt: verifiedAt, serverType: "dnsResolver"),
         GamingTarget(id: "dns-google", title: "خادم أسماء Google", host: "8.8.8.8",
                      port: 53, kind: .dnsResolver, game: nil, city: nil, methods: [.udpDNS],
                      sourceName: "Google", verifiedAt: verifiedAt, serverType: "dnsResolver"),
         GamingTarget(id: "dns-quad9", title: "خادم أسماء Quad9", host: "9.9.9.9",
                      port: 53, kind: .dnsResolver, game: nil, city: nil, methods: [.udpDNS],
                      sourceName: "Quad9", verifiedAt: verifiedAt, serverType: "dnsResolver")]
    }

    // Mirrored fallback of GameServers.json (same ids/hosts; the
    // JSON file carries the full notes). Kept so the catalog still
    // works if the bundled resource is missing, and so Linux checks
    // exercise the real table.
    static let fallbackEntries: [GameServerEntry] = [
        entry("valorant-none", .valorant, "الشرق الأوسط (تقدير منطقة فقط)", nil, nil, nil, nil,
              "بحث موثق 2027-01-01: لا اسم مضيف منشور لخادم Valorant", nil, "none", false, "none"),
        entry("cs2-dxb-relay", .cs2, "الخليج", "دبي", nil, nil, "ICMP",
              "خدمة Valve GetSDRConfig — العنوان يُجلب حيًا ولا يُخزَّن",
              "https://api.steampowered.com/ISteamApps/GetSDRConfig/v1/?appid=730",
              "valveRelay", true, "live"),
        entry("cs2-fuj-relay", .cs2, "الخليج", "الفجيرة", nil, nil, "ICMP",
              "خدمة Valve GetSDRConfig — العنوان يُجلب حيًا ولا يُخزَّن",
              "https://api.steampowered.com/ISteamApps/GetSDRConfig/v1/?appid=730",
              "valveRelay", true, "live"),
        entry("pubg-none", .pubg, "الشرق الأوسط (تقدير منطقة فقط)", nil, nil, nil, nil,
              "بحث موثق 2027-01-01: لا اسم مضيف منشور لخادم PUBG", nil, "none", false, "none"),
        entry("fortnite-bah", .fortnite, "الشرق الأوسط — البحرين", "المنامة",
              "ping-bah.ds.on.epicgames.com", nil, "ICMP",
              "نقطة بنق منسوبة إلى Epic وموثقة بحثيًا من مصدر ثالث (ExitLag)، لا وثائق Epic رسمية",
              "https://www.exitlag.com/blog/fortnite-middle-east-servers-2026/",
              "pingHost", true, "static"),
        entry("fortnite-mum", .fortnite, "جنوب آسيا — الهند", "مومباي",
              "ping-mum.ds.on.epicgames.com", nil, "ICMP",
              "نقطة بنق منسوبة إلى Epic وموثقة بحثيًا من مصدر ثالث (ExitLag)، لا وثائق Epic رسمية",
              "https://www.exitlag.com/blog/fortnite-middle-east-servers-2026/",
              "pingHost", true, "static"),
        entry("fortnite-il", .fortnite, "الشرق الأوسط — إسرائيل", nil,
              "ping-il.ds.on.epicgames.com", nil, "ICMP",
              "نقطة بنق منسوبة إلى Epic وموثقة بحثيًا من مصدر ثالث (ExitLag)، لا وثائق Epic رسمية",
              "https://www.exitlag.com/blog/fortnite-middle-east-servers-2026/",
              "pingHost", true, "static"),
        entry("apex-me-south-1-beacon", .apex, "AWS me-south-1 — البحرين", "المنامة",
              "gamelift-ping.me-south-1.api.aws", 7770, "UDP",
              "Amazon GameLift Servers UDP ping beacons (وثائق AWS)",
              "https://docs.aws.amazon.com/gameliftservers/latest/developerguide/reference-udp-ping-beacons.html",
              "udpBeacon", true, "static"),
        entry("callofduty-none", .callOfDuty, "الشرق الأوسط (تقدير منطقة فقط)", nil, nil, nil, nil,
              "بحث موثق 2027-01-01: لا اسم مضيف منشور لخادم Call of Duty", nil, "none", false, "none"),
        entry("overwatch2-none", .overwatch2, "الشرق الأوسط (تقدير منطقة فقط)", nil, nil, nil, nil,
              "بحث موثق 2027-01-01: لا اسم مضيف منشور لخادم Overwatch 2", nil, "none", false, "none"),
        entry("siege-uaenorth-beacon", .siege, "Azure UAE North — الإمارات", "دبي",
              "mpsqosprod.uaenorth.cloudapp.azure.com", 3075, "UDP",
              "Microsoft PlayFab QoS beacons (وثائق Microsoft Learn)",
              "https://learn.microsoft.com/en-us/xbox/playfab/multiplayer/servers/using-qos-beacons-to-measure-player-latency-to-azure",
              "udpBeacon", true, "static"),
        entry("league-none", .leagueOfLegends, "الشرق الأوسط (تقدير منطقة فقط)", nil, nil, nil, nil,
              "بحث موثق 2027-01-01: لا اسم مضيف منشور لخادم League of Legends", nil, "none", false, "none"),
        entry("rocket-none", .rocketLeague, "الشرق الأوسط (تقدير منطقة فقط)", nil, nil, nil, nil,
              "بحث موثق 2027-01-01: لا اسم مضيف منشور لخادم Rocket League", nil, "none", false, "none"),
    ]

    private static func entry(_ id: String, _ game: GamingGame, _ region: String,
                              _ city: String?, _ host: String?, _ port: Int?,
                              _ proto: String?, _ source: String, _ url: String?,
                              _ type: String, _ measurable: Bool,
                              _ availability: String) -> GameServerEntry {
        GameServerEntry(id: id, game: game.rawValue, region: region, city: city,
                        host: host, port: port, protocolName: proto, source: source,
                        sourceURL: url, verifiedAt: verifiedAt, serverType: type,
                        measurable: measurable, availability: availability,
                        // The fallback must satisfy the same validity
                        // shape as the JSON (non-empty note); the source
                        // line is the honest note available here, and
                        // the JSON carries the fuller per-entry note.
                        note: source)
    }
}

/// Documented UDP beacon wire formats. GameLift echoes the exact
/// payload back (non-empty, under 300 bytes). PlayFab requires the
/// message to start with 0xFFFF and replies with the first two bytes
/// flipped to 0x0000, the rest copied. A random nonce tail makes a
/// reply count only when it answers this probe.
enum BeaconPacket {
    static func payload(kind: BeaconKind, nonce: UInt64) -> [UInt8] {
        var tail = [UInt8]()
        for shift in stride(from: 56, through: 0, by: -8) {
            tail.append(UInt8(truncatingIfNeeded: nonce >> shift))
        }
        switch kind {
        case .gameLift: return Array("zte-messi-ping".utf8) + tail
        case .playFab: return [0xFF, 0xFF] + tail
        }
    }
    static func matches(_ reply: [UInt8], kind: BeaconKind, nonce: UInt64) -> Bool {
        let sent = payload(kind: kind, nonce: nonce)
        switch kind {
        case .gameLift: return reply == sent
        case .playFab:
            return reply.count == sent.count && reply.first == 0 && reply.dropFirst().first == 0
                && Array(reply.dropFirst(2)) == Array(sent.dropFirst(2))
        }
    }
}

/// One row of the unified discovery scan. Games without a documented
/// destination carry an explicit note and no samples, so they can
/// never be ranked as if measured.
struct DiscoveryResult: Identifiable, Equatable {
    let id: String
    var game: GamingGame? = nil
    let gameTitle: String
    let targetTitle: String
    let kindLabel: String
    let methodLabel: String
    let samples: [Double?]
    let note: String
    var unavailable: Bool = false
    /// Method actually used, so selecting the row restores it
    /// instead of keeping a method the target cannot use.
    var method: ProbeKind? = nil
    /// True when the discovery time budget ran out before this
    /// destination was measured: a partial scan, never ranked as
    /// if complete.
    var partial: Bool = false
    var summary: ProbeSummary { ProbeSummary(samples: samples) }
    var measured: Bool { !samples.isEmpty }
}

/// Time budget for one discovery scan. Worst case per destination
/// is samples x (timeout + interval); without a cap a scan of nine
/// destinations can run for minutes. Destinations past the budget
/// are reported partial instead of silently extending the scan.
enum GamingDiscoveryPlan {
    static let budgetSeconds: Double = 150
    /// Deterministic seeded permutation of destination indices.
    /// Measuring in fixed catalog order biases every scan the same
    /// way: early destinations always get the freshest link state
    /// and late ones always absorb budget exhaustion. Rotating the
    /// seed per scan spreads both effects across destinations over
    /// repeated scans while staying reproducible for a given seed.
    static func shuffledIndices(count: Int, seed: UInt64) -> [Int] {
        guard count > 1 else { return Array(0..<max(0, count)) }
        var indices = Array(0..<count)
        var state = seed &+ 0x9E3779B97F4A7C15
        func next() -> UInt64 {
            // SplitMix64: small, deterministic, no platform RNG.
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        for i in stride(from: count - 1, through: 1, by: -1) {
            let j = Int(next() % UInt64(i + 1))
            indices.swapAt(i, j)
        }
        return indices
    }
    static func worstCaseSeconds(targetCount: Int) -> Double {
        Double(targetCount * GamingCatalog.discoverySampleCount) * 2.4
    }
    static func remainingSeconds(startedAt: Date, now: Date) -> Double {
        max(0, budgetSeconds - now.timeIntervalSince(startedAt))
    }
    static func isExpired(startedAt: Date, now: Date) -> Bool {
        remainingSeconds(startedAt: startedAt, now: now) <= 0
    }
}

enum GamingRanking {
    /// Best first: measured destinations with replies, ordered by
    /// packet loss, then median ping, then jitter; then measured
    /// destinations with no replies; then games with no documented
    /// destination. Estimates are never mixed into this ranking.
    static func ranked(_ results: [DiscoveryResult]) -> [DiscoveryResult] {
        func group(_ r: DiscoveryResult) -> Int {
            if r.measured { return r.summary.received > 0 ? 0 : 1 }
            return r.unavailable ? 2 : 3
        }
        return results.sorted {
            let (ga, gb) = (group($0), group($1))
            if ga != gb { return ga < gb }
            let (a, b) = ($0.summary, $1.summary)
            if a.packetLossPercent != b.packetLossPercent {
                return (a.packetLossPercent ?? 100) < (b.packetLossPercent ?? 100)
            }
            if a.median != b.median { return (a.median ?? .infinity) < (b.median ?? .infinity) }
            if a.jitter != b.jitter { return (a.jitter ?? .infinity) < (b.jitter ?? .infinity) }
            return $0.targetTitle < $1.targetTitle
        }
    }

    /// The only row allowed to carry the «best» badge: the scan must
    /// have finished and the row must actually have replies. A
    /// partial scan or an all-timeout scan has no best server.
    static func bestID(_ results: [DiscoveryResult], completed: Bool) -> String? {
        guard completed else { return nil }
        return ranked(results).first { $0.measured && $0.summary.received > 0 }?.id
    }
}

/// Contiguous reply runs of a sample series. The chart draws one
/// line per run so a timeout breaks the line instead of being
/// bridged over as if the ping had continued through it.
enum GamingChartSegments {
    struct Point: Identifiable, Equatable {
        let index: Int
        let value: Double
        var id: Int { index }
    }
    static func segments(_ samples: [Double?]) -> [[Point]] {
        var runs: [[Point]] = []
        var current: [Point] = []
        for (index, sample) in samples.enumerated() {
            if let sample, sample.isFinite {
                current.append(Point(index: index, value: sample))
            } else if !current.isEmpty {
                runs.append(current); current = []
            }
        }
        if !current.isEmpty { runs.append(current) }
        return runs
    }
    static func timeoutIndices(_ samples: [Double?]) -> [Int] {
        samples.enumerated().compactMap { $0.element == nil ? $0.offset : nil }
    }
}

extension ProbeSummary {
    /// Samples that timed out (sent minus received).
    var timeoutCount: Int { sent - received }
    /// Stability, defined in the UI verbatim: the share of sent
    /// samples that replied within max(10 ms, 15% of the median) of
    /// the median. Loss therefore lowers stability, and a single
    /// spike cannot hide behind a good average.
    var stabilityPercent: Double? {
        guard sent > 0 else { return nil }
        guard let median else { return 0 }
        let tolerance = max(10, median * 0.15)
        let stable = cleaned.compactMap { $0 }
            .filter { abs($0 - median) <= tolerance }.count
        return 100 * Double(stable) / Double(sent)
    }
    static let stabilityDefinition =
        "الاستقرار: نسبة العينات المرسلة التي ردّت بقيمة قريبة من وسيط الردود، والقرب يعني ألا يبتعد الرد عن الوسيط أكثر من الأكبر بين 10 مللي ثانية و15% من الوسيط. العينة بلا رد أو غير الصالحة تُحسب غير مستقرة، وإذا لم يرد أي شيء فالاستقرار 0%. اختبار البنق يرسل "
        + ArabicCount.samples(GamingCatalog.sampleCount)
        + " والاكتشاف " + ArabicCount.samples(GamingCatalog.discoverySampleCount)
        + " لكل وجهة، والنسبة تُحسب من المرسل فعليًا."
}

/// Arabic diagnosis that relates a measurement to the router radio
/// snapshot without claiming causation: weak signal can accompany
/// bad ping, but routing, congestion and the destination itself are
/// equally possible causes and are named as such.
enum GamingDiagnosis {
    static func snapshotLines(cells: [MeasuredCell]) -> [String] {
        let active = cells.filter(\.active)
        guard !active.isEmpty else { return ["لا قراءة إشارة نشطة متاحة الآن."] }
        return active.map { cell in
            var parts = [cell.title]
            if let v = cell.metrics[.rsrp] { parts.append("RSRP \(Int(v.rounded())) dBm") }
            if let v = cell.metrics[.rsrq] { parts.append("RSRQ \(Int(v.rounded())) dB") }
            if let v = cell.metrics[.sinr] { parts.append("SINR \(Int(v.rounded())) dB") }
            if let v = cell.metrics[.rssi] { parts.append("RSSI \(Int(v.rounded())) dBm") }
            if let id = cell.cellID { parts.append("معرّف الخلية \(id)") }
            return parts.joined(separator: " · ")
        }
    }

    static func lines(summary: ProbeSummary, cells: [MeasuredCell]) -> [String] {
        var out = [String]()
        let primary = cells.first { $0.active && !$0.secondary } ?? cells.first { $0.active }
        let rsrp = primary?.metrics[.rsrp]
        let sinr = primary?.metrics[.sinr]
        let rsrq = primary?.metrics[.rsrq]
        let weakSignal = (rsrp ?? 0) < -110 || (sinr ?? 99) < 0 || (rsrq ?? 0) < -15
        // Missing metrics are not evidence of a healthy signal: with
        // no RSRP/RSRQ/SINR at all the diagnosis must say it cannot
        // judge the signal instead of clearing it.
        let hasSignalMetrics = rsrp != nil || sinr != nil || rsrq != nil
        let loss = summary.packetLossPercent ?? 0
        let jitter = summary.jitter ?? 0
        let median = summary.median
        if summary.received == 0 && summary.sent > 0 {
            out.append("لم تصل أي ردود: قد يحجب المشغّل أو الوجهة هذا النوع من القياس، أو لا يوجد مسار إليها الآن. هذا وحده لا يثبت عطلًا في الراوتر.")
        } else if loss >= 5 {
            out.append("فقد الحزم مرتفع (\(Int(loss.rounded()))%): يظهر عادة تقطيعًا في اللعب حتى لو كان الوسيط جيدًا.")
        }
        if jitter >= 15 {
            out.append("التذبذب مرتفع (\(Int(jitter.rounded())) مللي ثانية): زمن الرد غير ثابت بين العينات.")
        }
        if let median, median >= 80 {
            out.append("الوسيط مرتفع (\(Int(median.rounded())) مللي ثانية) لهذه الوجهة تحديدًا؛ قارنه بوجهة أقرب قبل الحكم على الاتصال كله.")
        }
        if weakSignal {
            out.append("مؤشرات الإشارة الحالية ضعيفة نسبيًا (انظر لقطة RSRP/RSRQ/SINR أعلاه) وقد ترافق تذبذبًا أو فقدًا، لكنها لا تثبت وحدها أنها السبب؛ الازدحام ومسار المشغّل والوجهة أسباب محتملة أيضًا.")
        } else if hasSignalMetrics && (loss >= 5 || jitter >= 15 || (median ?? 0) >= 80) {
            out.append("مؤشرات الإشارة الحالية لا تبدو ضعيفة، فلا تفسّر وحدها هذه النتيجة؛ قد يكون السبب مسار المشغّل أو ازدحام الخلية أو الوجهة نفسها.")
        }
        if !hasSignalMetrics {
            out.append("لا قراءة RSRP/RSRQ/SINR متاحة للحكم على الإشارة في هذه اللحظة، فلا يُستنتج منها سلامة الإشارة ولا ضعفها.")
        }
        if out.isEmpty || (out.count == 1 && !hasSignalMetrics) {
            out.insert("النتيجة مستقرة ضمن هذه العينات. تذكّر أن القياس لوجهة واحدة ولحظة واحدة.", at: 0)
        }
        out.append("التشخيص ارتباطي لا سببي قاطع: جرّب وجهة أخرى ووقتًا آخر ومكانًا مختلفًا للراوتر قبل أي تغيير.")
        return out
    }
}

/// Public-IPv4 guard for every resolved or fetched address. A gaming
/// probe must never become a LAN scanner: private, loopback,
/// link-local, CGNAT, multicast and reserved space are all refused.
enum PublicIPv4 {
    static func isPublic(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        var octets = [Int]()
        for part in parts {
            guard !part.isEmpty, part.count <= 3,
                  part.utf8.allSatisfy({ (48...57).contains($0) }),
                  !(part.count > 1 && part.first == "0"),
                  let value = Int(part), (0...255).contains(value) else { return false }
            octets.append(value)
        }
        let (a, b, c) = (octets[0], octets[1], octets[2])
        switch a {
        case 0, 10, 127: return false
        case 100: return !(64...127).contains(b)          // CGNAT 100.64/10
        case 169: return b != 254                          // link-local
        case 172: return !(16...31).contains(b)
        // LAN, 192.0.0/24 + TEST-NET-1 192.0.2/24, 6to4 relay 192.88.99/24
        case 192: return !(b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99))
        case 198: return !(b == 18 || b == 19 || (b == 51 && c == 100)) // benchmarking, TEST-NET-2
        case 203: return !(b == 0 && c == 113)             // TEST-NET-3
        case 224...255: return false                       // multicast + reserved
        default: return true
        }
    }
}

/// One Valve SDR relay from GetSDRConfig. Only the Gulf pops the
/// research verified (Dubai `dxb`, Fujairah `fuj`) are surfaced.
struct ValveRelay: Identifiable, Equatable {
    let pop: String
    let cityTitle: String
    let ipv4: String
    let portRange: ClosedRange<Int>?
    var id: String { pop + "-" + ipv4 }
    func target(game: GamingGame?) -> GamingTarget {
        GamingTarget(id: "valve-\(pop)-\(ipv4)",
                     title: "وسيط Valve — \(cityTitle) (\(ipv4))",
                     host: ipv4, port: nil, kind: .valveRelay,
                     game: game, city: pop == "dxb" ? .dubai : nil,
                     methods: [.icmp], region: "الخليج — " + cityTitle,
                     sourceName: "خدمة Valve GetSDRConfig — عنوان حي لا يُخزَّن",
                     sourceURL: "https://api.steampowered.com/ISteamApps/GetSDRConfig/v1/?appid=730",
                     verifiedAt: GamingCatalog.verifiedAt, serverType: "valveRelay")
    }
    var target: GamingTarget { target(game: nil) }
}

enum ValveSDRConfig {
    static let gulfPops: [String: String] = ["dxb": "دبي", "fuj": "الفجيرة"]

    static func url(appID: Int) -> URL? {
        URL(string: "https://api.steampowered.com/ISteamApps/GetSDRConfig/v1/?appid=\(appID)")
    }

    /// Parses the live config defensively: unknown shape, non-public
    /// addresses and non-Gulf pops are dropped, never guessed.
    static func relays(from data: Data) -> [ValveRelay] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pops = root["pops"] as? [String: Any] else { return [] }
        var result = [ValveRelay]()
        for (pop, city) in gulfPops {
            guard let entry = pops[pop] as? [String: Any],
                  let relays = entry["relays"] as? [[String: Any]] else { continue }
            for relay in relays {
                guard let ipv4 = relay["ipv4"] as? String, PublicIPv4.isPublic(ipv4) else { continue }
                var range: ClosedRange<Int>?
                if let ports = relay["port_range"] as? [Int], ports.count == 2,
                   (1...65535).contains(ports[0]), (1...65535).contains(ports[1]),
                   ports[0] <= ports[1] {
                    range = ports[0]...ports[1]
                }
                result.append(ValveRelay(pop: pop, cityTitle: city, ipv4: ipv4, portRange: range))
            }
        }
        // A repeated address in the config would produce duplicate
        // relay/target/discovery identifiers (SwiftUI identity and
        // ranking both key on them); keep the first occurrence only.
        var seen = Set<String>()
        result = result.filter { seen.insert($0.id).inserted }
        // At most two relays per Gulf pop (the four documented
        // Dubai/Fujairah addresses); probing every relay in the
        // config would be a scan, not a measurement.
        var counts = [String: Int]()
        return result.filter { relay in
            let n = counts[relay.pop, default: 0]
            counts[relay.pop] = n + 1
            return n < 2
        }.sorted { ($0.pop, $0.ipv4) < ($1.pop, $1.ipv4) }
    }
}

/// Fetch discipline for the live Valve config: a successful fetch
/// is reused for a short TTL instead of hitting Valve on every
/// screen visit or scan, and a failure backs off before retrying.
/// Relay addresses themselves are still never stored; only the
/// fetch timestamps live in memory.
enum ValveFetchPolicy {
    static let ttlSeconds: TimeInterval = 300
    static let failureBackoffSeconds: TimeInterval = 60
    static func isFresh(lastSuccess: Date?, now: Date) -> Bool {
        guard let lastSuccess else { return false }
        let age = now.timeIntervalSince(lastSuccess)
        return age >= 0 && age < ttlSeconds
    }
    static func isBackingOff(lastFailure: Date?, now: Date) -> Bool {
        guard let lastFailure else { return false }
        let age = now.timeIntervalSince(lastFailure)
        return age >= 0 && age < failureBackoffSeconds
    }
}

/// Minimal DNS A-query framing for the UDP DNS probe. The query name is
/// a fixed public name; only the transaction id is random, and a reply
/// counts only when id and QR bit match.
enum DNSProbePacket {
    static func query(id: UInt16, name: String = "cloudflare.com") -> [UInt8]? {
        var bytes: [UInt8] = [UInt8(id >> 8), UInt8(truncatingIfNeeded: id),
                              0x01, 0x00, 0x00, 0x01, 0x00, 0x00,
                              0x00, 0x00, 0x00, 0x00]
        for label in name.split(separator: ".", omittingEmptySubsequences: false) {
            guard !label.isEmpty, label.count <= 63,
                  label.utf8.allSatisfy({ $0 < 128 }) else { return nil }
            bytes.append(UInt8(label.count))
            bytes.append(contentsOf: label.utf8)
        }
        bytes.append(contentsOf: [0, 0x00, 0x01, 0x00, 0x01]) // root, A, IN
        return bytes
    }
    /// Response code of a reply that actually answers this query,
    /// nil when the datagram is not such an answer at all. Matching
    /// the transaction id alone is not enough: a stray, spoofed or
    /// truncated datagram could otherwise count as a reply. The
    /// question section must echo the queried name/type/class,
    /// QDCOUNT must be exactly one, a truncated (TC) answer is not
    /// a complete answer, and a success rcode must carry at least
    /// one structurally valid answer record. SERVFAIL / REFUSED
    /// (rcode != 0) is an explicit error answer, not a successful
    /// reply and not packet loss.
    static func responseCode(_ reply: [UInt8], id: UInt16,
                             name: String = "cloudflare.com") -> Int? {
        guard reply.count >= 12 else { return nil }
        let replyID = UInt16(reply[0]) << 8 | UInt16(reply[1])
        guard replyID == id, reply[2] & 0x80 != 0,
              reply[2] & 0x78 == 0, reply[2] & 0x02 == 0 else { return nil }
        let qdCount = Int(reply[4]) << 8 | Int(reply[5])
        let anCount = Int(reply[6]) << 8 | Int(reply[7])
        guard qdCount == 1 else { return nil }
        // Question: labels of the queried name, root, QTYPE A, QCLASS IN.
        var offset = 12
        let expected = name.lowercased().split(separator: ".").map(String.init)
        for label in expected {
            guard offset < reply.count, Int(reply[offset]) == label.count,
                  offset + 1 + label.count <= reply.count,
                  String(decoding: reply[(offset + 1)..<(offset + 1 + label.count)],
                         as: UTF8.self).lowercased() == label
            else { return nil }
            offset += 1 + label.count
        }
        guard offset + 5 <= reply.count, reply[offset] == 0,
              reply[offset + 1] == 0, reply[offset + 2] == 1,
              reply[offset + 3] == 0, reply[offset + 4] == 1
        else { return nil }
        offset += 5
        let rcode = Int(reply[3] & 0x0F)
        guard rcode == 0 else { return rcode }
        guard anCount >= 1 else { return nil }
        // Every answer record must parse inside the datagram, and at
        // least one must be an A or CNAME record for the query.
        var sawUsableAnswer = false
        for _ in 0..<anCount {
            guard let afterName = skipName(reply, at: offset) else { return nil }
            offset = afterName
            guard offset + 10 <= reply.count else { return nil }
            let type = Int(reply[offset]) << 8 | Int(reply[offset + 1])
            let recordClass = Int(reply[offset + 2]) << 8 | Int(reply[offset + 3])
            let rdLength = Int(reply[offset + 8]) << 8 | Int(reply[offset + 9])
            offset += 10
            guard offset + rdLength <= reply.count else { return nil }
            if recordClass == 1 && ((type == 1 && rdLength == 4) || type == 5) {
                sawUsableAnswer = true
            }
            offset += rdLength
        }
        return sawUsableAnswer ? rcode : nil
    }
    /// Offset just past a DNS name (labels and/or a compression
    /// pointer), nil when it runs past the datagram.
    private static func skipName(_ reply: [UInt8], at start: Int) -> Int? {
        var offset = start
        while offset < reply.count {
            let length = Int(reply[offset])
            if length == 0 { return offset + 1 }
            if length & 0xC0 == 0xC0 {
                return offset + 2 <= reply.count ? offset + 2 : nil
            }
            guard length & 0xC0 == 0, offset + 1 + length <= reply.count
            else { return nil }
            offset += 1 + length
        }
        return nil
    }
    static func matches(_ reply: [UInt8], id: UInt16) -> Bool {
        responseCode(reply, id: id) == 0
    }
}

/// Cloudflare speed-test source disclosure and pure helpers. The
/// endpoints are the public ones Cloudflare's own speed test uses;
/// the result is labelled Cloudflare everywhere it appears.
enum CloudflareSpeed {
    static let sourceLabel = "Cloudflare — أقرب نقطة إليك"
    static let disclaimer = "قياس داخلي عبر Cloudflare لأقرب نقطة إليك، وتظهر المدينة الفعلية بعد القياس. ليس خدمة Speedtest.net (ترخيص Ookla يمنع دمج خوادمها) ولا Fast.com (لا واجهة برمجية)."
    /// Sequential payload sizes; the whole test stays under ~48 MB.
    static let downloadSizes = [100_000, 1_000_000, 10_000_000, 25_000_000]
    static let uploadSizes = [100_000, 1_000_000, 10_000_000]
    /// Payload bytes plus a fixed allowance for the trace, idle
    /// and loaded latency probes and HTTP overhead, so the data
    /// warning shown before the test never understates it.
    static var maximumBytes: Int {
        downloadSizes.reduce(0, +) + uploadSizes.reduce(0, +) + 1_000_000
    }
    /// Hard cap for a small HTTP response (trace / latency probe).
    static let smallResponseCap = 65_536

    /// Reported rate comes from the largest payload only; smaller
    /// payloads are ramp-up and taking the maximum across sizes
    /// would report a short burst as the line rate.
    static func reportedMbps(_ runs: [(bytes: Int, seconds: Double)]) -> Double? {
        guard let largest = runs.max(by: { $0.bytes < $1.bytes }) else { return nil }
        return mbps(bytes: largest.bytes, seconds: largest.seconds)
    }

    /// A download body is capped at the payload asked for and must
    /// deliver at least 90% of it: a padded/oversized body is
    /// refused outright and a badly truncated one is not a
    /// measurement of that size.
    static func isValidDownload(bytes: Int, expected: Int) -> Bool {
        expected > 0 && bytes <= expected && bytes * 10 >= expected * 9
    }
    static func isValidSmallResponse(bytes: Int) -> Bool {
        (0...smallResponseCap).contains(bytes)
    }

    /// Loaded-latency samples count only when the probe both
    /// started and finished while the large download was still in
    /// flight; a probe finishing after it (the tail) measured an
    /// idle link and must not dilute the loaded figure.
    static func loadedSamples(
        _ probes: [(started: UInt64, finished: UInt64, value: Double?)],
        downloadFinished: UInt64
    ) -> [Double?] {
        probes.filter { $0.finished <= downloadFinished }.map(\.value)
    }

    /// Loaded-vs-idle wording that stays true when the loaded
    /// median is lower than idle (measurement noise on a fast
    /// link): a negative difference is never phrased as «higher
    /// by -5 ms».
    static func loadedDifferenceLine(idle: Double, loaded: Double,
                                     sampleCount: Int) -> String {
        let difference = Int((loaded - idle).rounded())
        let samples = "(" + ArabicCount.samples(sampleCount) + " تحت الحمل)"
        if difference > 0 {
            return "فرق الحمل: زمن الاستجابة تحت الحمل أعلى من قبل الحمل بـ\(difference) مللي ثانية تقريبًا \(samples)."
        }
        if difference < 0 {
            return "فرق الحمل: زمن الاستجابة تحت الحمل لم يرتفع عن قبل الحمل في هذه العينات (الفرق \(difference) مللي ثانية) \(samples)."
        }
        return "فرق الحمل: زمن الاستجابة تحت الحمل مساوٍ تقريبًا لقبل الحمل في هذه العينات \(samples)."
    }

    static func downloadURL(bytes: Int) -> URL? {
        URL(string: "https://speed.cloudflare.com/__down?bytes=\(bytes)")
    }
    static var uploadURL: URL? { URL(string: "https://speed.cloudflare.com/__up") }
    static var traceURL: URL? { URL(string: "https://speed.cloudflare.com/cdn-cgi/trace") }

    static func mbps(bytes: Int, seconds: Double) -> Double? {
        guard bytes > 0, seconds > 0, seconds.isFinite else { return nil }
        return Double(bytes) * 8 / seconds / 1_000_000
    }

    /// Parses `colo=DXB` (and ignores everything else, including the
    /// client IP the trace also returns — it is never stored).
    static func colo(fromTrace text: String) -> String? {
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2, parts[0] == "colo" {
                let code = parts[1].trimmingCharacters(in: .whitespaces).uppercased()
                return code.isEmpty ? nil : code
            }
        }
        return nil
    }
}

struct SpeedRecord: Identifiable, Codable {
    let id: UUID
    let date: Date
    let source: String
    let colo: String?
    let cityTitle: String?
    let downloadMbps: Double?
    let uploadMbps: Double?
    let latencyMS: Double?
    let jitterMS: Double?
    // Idle = HTTP latency before any load; Loaded = HTTP latency
    // probed while the download payload was in flight (bufferbloat
    // signal). Optional so older speedtest.v1 records still decode.
    let idleLatencyMS: Double?
    let idleJitterMS: Double?
    let loadedLatencyMS: Double?
    let loadedJitterMS: Double?
    let loadedSampleCount: Int?
    let context: GameContext?
    init(source: String, colo: String?, downloadMbps: Double?, uploadMbps: Double?,
         latencyMS: Double?, jitterMS: Double?, context: GameContext?,
         idleLatencyMS: Double? = nil, idleJitterMS: Double? = nil,
         loadedLatencyMS: Double? = nil, loadedJitterMS: Double? = nil,
         loadedSampleCount: Int? = nil) {
        id = UUID()
        date = Date()
        self.source = source
        self.colo = colo
        cityTitle = colo.flatMap { GamingCity.fromPoP($0)?.title }
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.latencyMS = latencyMS
        self.jitterMS = jitterMS
        self.idleLatencyMS = idleLatencyMS
        self.idleJitterMS = idleJitterMS
        self.loadedLatencyMS = loadedLatencyMS
        self.loadedJitterMS = loadedJitterMS
        self.loadedSampleCount = loadedSampleCount
        self.context = context
    }
}
