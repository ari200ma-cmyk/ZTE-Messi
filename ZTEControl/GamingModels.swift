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
// - Fortnite publishes an official ICMP point in Bahrain. CS2/Dota 2
//   expose Valve SDR relay addresses live via GetSDRConfig; a relay is
//   not a match server. Siege's PlayFab QoS endpoint is a grey area
//   and is deliberately not probed. Every other game has no published
//   hostname, so it is shown as a labelled region estimate measured to
//   the nearest Cloudflare PoP, never as the game's server.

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
    case fortnite, callOfDuty, valorant, cs2, pubg, rocketLeague, siege, dota2, leagueOfLegends, overwatch2
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fortnite: return "Fortnite"
        case .callOfDuty: return "Call of Duty"
        case .valorant: return "Valorant"
        case .cs2: return "Counter-Strike 2"
        case .pubg: return "PUBG"
        case .rocketLeague: return "Rocket League"
        case .siege: return "Rainbow Six Siege"
        case .dota2: return "Dota 2"
        case .leagueOfLegends: return "League of Legends"
        case .overwatch2: return "Overwatch 2"
        }
    }
    /// Steam app id for the live Valve SDR config, where one exists.
    var steamAppID: Int? {
        switch self {
        case .cs2: return 730
        case .dota2: return 570
        default: return nil
        }
    }
    var evidenceNote: String {
        switch self {
        case .fortnite:
            return "نقطة ICMP رسمية من Epic في البحرين (المنامة)."
        case .cs2, .dota2:
            return "عناوين Valve Relay تُجلب حيًا من GetSDRConfig (دبي/الفجيرة). الـRelay وسيط اتصال وليس خادم مباراة."
        case .siege:
            return "لا نقطة قياس منشورة رسميًا؛ نقطة PlayFab QoS (uaenorth) منطقة رمادية فلا تُستخدم. المعروض تقدير منطقة."
        default:
            return "لا اسم مضيف منشور لخادم اللعبة؛ المعروض تقدير منطقة إلى أقرب نقطة Cloudflare، وليس خادم اللعبة."
        }
    }
}

/// What a measurement actually points at. The label is shown verbatim
/// in the UI and saved with the record so an estimate can never be
/// mistaken for a game server later.
enum GamingTargetKind: String, Codable {
    case officialICMP, valveRelay, regionEstimate, cloudflareNearest, dnsResolver
    var label: String {
        switch self {
        case .officialICMP: return "نقطة ICMP رسمية للعبة"
        case .valveRelay: return "Valve Relay (ليس خادم مباراة)"
        case .regionEstimate: return "تقدير منطقة — ليس سيرفر اللعبة"
        case .cloudflareNearest: return "أقرب نقطة Cloudflare (Anycast)"
        case .dnsResolver: return "خادم DNS عام"
        }
    }
    var isEstimate: Bool { self == .regionEstimate }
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
    var targetDescription: String {
        if let port { return "\(host):\(port)" }
        return host
    }
}

enum GamingCatalog {
    static let sampleCount = 30
    static let sampleIntervalMS = 250

    static func targets(for game: GamingGame) -> [GamingTarget] {
        switch game {
        case .fortnite:
            return [GamingTarget(id: "fortnite-bah", title: "Fortnite — البحرين",
                                 host: "ping-bah.ds.on.epicgames.com", port: nil,
                                 kind: .officialICMP, game: game, city: .manama,
                                 methods: [.icmp])]
        case .cs2, .dota2:
            // Relay addresses are fetched live; until then only the
            // labelled region estimate is offered.
            return [regionEstimate(for: game)]
        default:
            return [regionEstimate(for: game)]
        }
    }

    static func regionEstimate(for game: GamingGame) -> GamingTarget {
        GamingTarget(id: "estimate-\(game.rawValue)", title: "\(game.title) — تقدير منطقة",
                     host: "1.1.1.1", port: 443, kind: .regionEstimate,
                     game: game, city: nil, methods: [.icmp, .tcp, .udpDNS])
    }

    static var cloudflareNearest: GamingTarget {
        GamingTarget(id: "cloudflare-nearest", title: "Cloudflare — أقرب نقطة",
                     host: "1.1.1.1", port: 443, kind: .cloudflareNearest,
                     game: nil, city: nil, methods: [.icmp, .tcp, .udpDNS])
    }

    static var dnsResolvers: [GamingTarget] {
        [GamingTarget(id: "dns-cloudflare", title: "Cloudflare DNS", host: "1.1.1.1",
                      port: 53, kind: .dnsResolver, game: nil, city: nil, methods: [.udpDNS]),
         GamingTarget(id: "dns-google", title: "Google DNS", host: "8.8.8.8",
                      port: 53, kind: .dnsResolver, game: nil, city: nil, methods: [.udpDNS]),
         GamingTarget(id: "dns-quad9", title: "Quad9 DNS", host: "9.9.9.9",
                      port: 53, kind: .dnsResolver, game: nil, city: nil, methods: [.udpDNS])]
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
        let (a, b) = (octets[0], octets[1])
        switch a {
        case 0, 10, 127: return false
        case 100: return !(64...127).contains(b)          // CGNAT 100.64/10
        case 169: return b != 254                          // link-local
        case 172: return !(16...31).contains(b)
        case 192: return !(b == 168 || b == 0 || b == 88) // LAN, 192.0.0/24, 6to4 relay
        case 198: return !(b == 18 || b == 19 || b == 51) // benchmarking, TEST-NET-2
        case 203: return b != 0                            // TEST-NET-3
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
                     title: "Valve Relay — \(cityTitle)",
                     host: ipv4, port: nil, kind: .valveRelay,
                     game: game, city: pop == "dxb" ? .dubai : nil,
                     methods: [.icmp])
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
        // One representative relay per pop is enough for a ping target;
        // probing every relay would be a scan, not a measurement.
        var seen = Set<String>()
        return result.filter { seen.insert($0.pop).inserted }
            .sorted { $0.pop < $1.pop }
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
    static func matches(_ reply: [UInt8], id: UInt16) -> Bool {
        guard reply.count >= 12 else { return false }
        let replyID = UInt16(reply[0]) << 8 | UInt16(reply[1])
        return replyID == id && reply[2] & 0x80 != 0
    }
}

/// Cloudflare speed-test source disclosure and pure helpers. The
/// endpoints are the public ones Cloudflare's own speed test uses;
/// the result is labelled Cloudflare everywhere it appears.
enum CloudflareSpeed {
    static let sourceLabel = "Cloudflare (أقرب نقطة Anycast)"
    static let disclaimer = "قياس داخلي عبر Cloudflare. ليس Speedtest.net (ترخيص Ookla يمنع الدمج) ولا Fast.com (لا واجهة برمجية). النتيجة لأقرب نقطة Cloudflare إليك، وتظهر المدينة الفعلية بعد القياس."
    /// Sequential payload sizes; the whole test stays under ~75 MB.
    static let downloadSizes = [100_000, 1_000_000, 10_000_000, 25_000_000]
    static let uploadSizes = [100_000, 1_000_000, 10_000_000]
    static var maximumBytes: Int { downloadSizes.reduce(0, +) + uploadSizes.reduce(0, +) }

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
    let context: GameContext?
    init(source: String, colo: String?, downloadMbps: Double?, uploadMbps: Double?,
         latencyMS: Double?, jitterMS: Double?, context: GameContext?) {
        id = UUID()
        date = Date()
        self.source = source
        self.colo = colo
        cityTitle = colo.flatMap { GamingCity.fromPoP($0)?.title }
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.latencyMS = latencyMS
        self.jitterMS = jitterMS
        self.context = context
    }
}
