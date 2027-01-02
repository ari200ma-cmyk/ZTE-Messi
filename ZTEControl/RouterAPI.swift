import Foundation
import CryptoKit

enum RouterError: LocalizedError {
    case incompatibleDevice, invalidAddress, invalidResponse, noChallenge, loginRejected, duplicateSession, wrongPassword, loginLocked(String), noSession, rejected(String), invalidBands, unsupported, capabilityReadFailed, invalidConfiguration, staleReading, changedNRCell, tokenUnavailable
    case activationInterrupted, dispatchedUnconfirmed
    var errorDescription: String? {
        switch self {
        case .incompatibleDevice: return "لم يتأكد طراز MC801A من معلومات الجهاز. التحكم بالترددات متوقف لحماية إعدادات الراوتر."
        case .invalidAddress: return "أدخل عنوان IPv4 محليًا صحيحًا، مثل 192.168.0.1"
        case .invalidResponse: return "لم يصل رد صالح من الراوتر. تأكد من اتصال Wi-Fi وإذن الشبكة المحلية."
        case .noChallenge: return "لم يرسل الراوتر رمز المصادقة LD. قد تختلف نسخة الفيرموير."
        case .loginRejected: return "رفض الراوتر تسجيل الدخول. تحقق من كلمة المرور وأغلق جلسات الإدارة الأخرى."
        case .duplicateSession: return "توجد جلسة إدارة أخرى مفتوحة على الراوتر. أغلقها ثم اتصل يدويًا؛ لن يُعاد تسجيل الدخول تلقائيًا."
        case .wrongPassword: return "كلمة مرور الإدارة غير صحيحة. لن يُعاد تسجيل الدخول تلقائيًا حتى لا يُقفل الدخول."
        case .loginLocked(let detail):
            let trimmed = detail.trimmingCharacters(in:.whitespacesAndNewlines)
            return "دخول الإدارة مقفل مؤقتًا بعد محاولات فاشلة."
                + (trimmed.isEmpty ? "" : " " + trimmed)
                + " انتظر انتهاء القفل ثم اتصل يدويًا."
        case .noSession: return "لا توجد جلسة إدارة مؤكدة. أعد الاتصال."
        case .activationInterrupted: return "انقطع الاتصال أثناء تغيير DNS. تحقّق من القراءة قبل أي محاولة أخرى."
        case .dispatchedUnconfirmed: return "أُرسل الطلب ولم يتأكد تنفيذه. تحقّق من حالة الراوتر قبل تكراره؛ لم يُعاد إرساله تلقائيًا."
        case .rejected(let reason): return "لم يؤكد الراوتر نجاح العملية: \(reason). تحقق قبل تكرارها."
        case .unsupported: return "لم تعلن واجهة الفيرموير عن هذا الأمر بصيغته المعروفة."
        case .capabilityReadFailed: return "تعذّر إكمال قراءة ملفات واجهة الفيرموير. أعد المحاولة للتحقق من الدعم."
        case .changedNRCell: return "لم يُرسل القفل. تغيّرت خلية 5G أو تعذّر تأكيدها. أعد تعبئة الخلية الحالية وراجع القيم."
        case .staleReading: return "انتهت صلاحية القراءة أو تغيّرت البيانات. لم يُرسل هذا الأمر. حدّث القراءة وأعد التأكيد."
        case .invalidConfiguration: return "البيانات المطلوبة غير مكتملة أو غير صالحة؛ لم تُرسل تعديلات."
        case .tokenUnavailable: return "لم يرسل الراوتر رمز توقيع الأمر RD. لم يُرسل الطلب؛ حدّث القراءة وأعد التأكيد."
        case .invalidBands: return "حدد ترددًا واحدًا على الأقل أو استخدم الوضع التلقائي."
        }
    }
}


/// User-facing Arabic text for any error that can reach the screen.
/// Raw `localizedDescription` leaks English for CancellationError and
/// URLError, so every display site goes through here instead:
/// RouterError keeps its own Arabic description, cancellation and
/// transport failures get Arabic wording by code, and anything else
/// collapses to one honest generic sentence (never the raw text).
func arabicErrorText(_ error: Error) -> String {
    if let routerError = error as? RouterError {
        return routerError.errorDescription
            ?? "حدث خطأ غير متوقع أثناء الاتصال بالراوتر. راجع الحالة قبل إعادة المحاولة."
    }
    if error is CancellationError {
        return "أُلغي الطلب قبل تأكيده. راجع الحالة قبل إعادة المحاولة."
    }
    if let failure = error as? RestartDispatchFailure {
        return arabicErrorText(failure.cause)
    }
    if let urlError = error as? URLError {
        switch urlError.code {
        case .cancelled:
            return "أُلغي الطلب قبل تأكيده. راجع الحالة قبل إعادة المحاولة."
        case .timedOut:
            return "انتهت مهلة انتظار رد الراوتر. تأكد من اتصال Wi-Fi ثم أعد المحاولة."
        case .notConnectedToInternet, .networkConnectionLost,
             .dataNotAllowed, .internationalRoamingOff:
            return "انقطع اتصال الشبكة بالراوتر. تأكد من اتصال Wi-Fi وإذن الشبكة المحلية."
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return "تعذّر الوصول إلى عنوان الراوتر. تأكد من العنوان ومن اتصال Wi-Fi بالراوتر نفسه."
        case .secureConnectionFailed, .serverCertificateUntrusted,
             .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid, .clientCertificateRejected,
             .clientCertificateRequired:
            return "تعذّر تأمين الاتصال بالراوتر. راجع الحالة قبل إعادة المحاولة."
        default:
            return "تعذّر إتمام الاتصال بالراوتر. تأكد من اتصال Wi-Fi ثم أعد المحاولة."
        }
    }
    return "حدث خطأ غير متوقع. راجع الحالة قبل إعادة المحاولة."
}

/// Arabic counted phrases (عدد وتمييز): one and two take their word
/// forms, 3–10 the plural, 11+ the singular. One shared helper so
/// «2 ثوانٍ» / «1 عينات» style mismatches cannot creep back per site.
enum ArabicCount {
    static func phrase(_ count: Int, one: String, two: String,
                       few: String, many: String) -> String {
        switch count {
        case 1: return one
        case 2: return two
        case 3...10: return "\(count) \(few)"
        default: return "\(count) \(many)"
        }
    }
    static func seconds(_ count: Int) -> String {
        phrase(count, one: "ثانية واحدة", two: "ثانيتان",
               few: "ثوانٍ", many: "ثانية")
    }
    static func samples(_ count: Int) -> String {
        phrase(count, one: "عينة واحدة", two: "عينتان",
               few: "عينات", many: "عينة")
    }
    static func addresses(_ count: Int) -> String {
        phrase(count, one: "عنوان واحد", two: "عنوانان",
               few: "عناوين", many: "عنوانًا")
    }
    /// «وجهة واحدة من 9 وجهات» / «3 من 9 وجهات»: the done count
    /// keeps its word form for one/two, the total carries the noun.
    static func destinations(done: Int, total: Int) -> String {
        let totalText = phrase(total, one: "وجهة واحدة", two: "وجهتان",
                               few: "وجهات", many: "وجهة")
        switch done {
        case 1: return "وجهة واحدة من " + totalText
        case 2: return "وجهتان من " + totalText
        default: return "\(done) من " + totalText
        }
    }
}

struct RestartDispatchFailure: Error {
    let dispatched: Bool
    let cause: Error
}

struct RouterProtocol {
    static let lteAutoMask: UInt64 = 0xA3E2AB0908DF
    static let lteBands = (1...64).filter { (lteAutoMask & (UInt64(1) << ($0 - 1))) != 0 }
    static let nrAutoBands = [1,2,3,5,7,8,20,28,38,41,50,51,66,70,71,74,75,76,77,78,79,80,81,82,83,84]
    // n40 is a separately documented Saudi NR band absent from the script's AUTO list.
    // Manual selection uses the same comma-separated lock format; firmware support remains unverified.
    static let nrBands = (nrAutoBands + [40]).sorted()
    // NR bands whose firmware lock support is unproven; the UI labels
    // them instead of presenting them as confirmed.
    static let unverifiedNRBands: Set<Int> = [40]
    // Saudi presets are suggestions; selecting one never sends a router command.
    // Sources: ITU workshop (2022), CST auction (2024), observed STC n77.
    static let saudiNRCores: [String: Set<Int>] = [
        "STC": [40,77,78],
        "Mobily": [41,77,78],
        "Zain": [41,78]
    ]
    // Licensed additional low-band spectrum; hardware/deployment not established.
    static let saudiNRExploratory: [String: Set<Int>] = [
        "STC": [71], "Mobily": [28], "Zain": [71]
    ]
    static let nrFrequencyLabels: [Int:String] = [
        1:"2100 MHz", 2:"1900 MHz", 3:"1800 MHz", 5:"850 MHz",
        7:"2600 MHz", 8:"900 MHz", 20:"800 MHz", 28:"700 MHz",
        38:"2600 MHz", 40:"2300 MHz", 41:"2500 MHz", 50:"1500 MHz",
        51:"1500 MHz", 71:"600 MHz", 74:"1500 MHz",
        77:"3.3–4.2 GHz", 78:"3.3–3.8 GHz", 79:"4.4–5.0 GHz"
    ]
    static func firmwareLabel(_ fields:[String:String]) -> String? {
        ["software_version","wa_inner_version"].compactMap {
            fields[$0]?.trimmingCharacters(in:.whitespacesAndNewlines)
        }.first { !$0.isEmpty && !["N/A","UNKNOWN","-","—"].contains($0.uppercased()) }
    }
    static func isTarget(_ fields: [String:String]) -> Bool {
        let modelKeys = ["model_name","product_name","hardware_version"]
        let modelName = (fields["model_name"] ?? "").trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        let target = #"(?<![A-Z0-9])MC801A(?![A-Z0-9])"#
        if !modelName.isEmpty && modelName.range(of:target,options:.regularExpression) == nil { return false }
        guard let family = try? NSRegularExpression(pattern:#"(?<![A-Z0-9])(?:MC|MF|MU)[0-9]{2,}[A-Z0-9]*"#) else { return false }
        var modelConfirmed = false
        for key in modelKeys {
            let text = (fields[key] ?? "").uppercased()
            for match in family.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
                guard let range = Range(match.range,in:text) else { return false }
                let model = text[range]
                guard model == "MC801A" || (key == "hardware_version" && model == "MC801AHW") else { return false }
                modelConfirmed = true
            }
        }
        // A WEB build identifier can refer to A1 on an MC801A. Only reject
        // contradictory model tokens in actual device/firmware fields.
        for key in ["wa_inner_version","software_version","cr_version"] {
            let text = (fields[key] ?? "").uppercased()
            if text.range(of:#"MC(?!801A(?:V[0-9]|[^A-Z0-9]|$))[0-9]{2,}"#,options:.regularExpression) != nil ||
               text.range(of:#"(?:MF|MU)[0-9]{2,}"#,options:.regularExpression) != nil { return false }
        }
        if modelConfirmed { return true }
        return ["wa_inner_version","software_version","cr_version"].contains {
            (fields[$0] ?? "").uppercased().range(of:#"MC801A(?=V[0-9]|[^A-Z0-9]|$)"#,options:.regularExpression) != nil
        }
    }
    static func pci(_ raw: String?, nr: Bool) -> String? {
        if !nr { return RadioNumber.ltePCI(raw).map(String.init) }
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        if s.hasPrefix("0x") { s.removeFirst(2) }
        guard let value = Int(s, radix: 16), (0...(nr ? 1007 : 503)).contains(value) else { return nil }
        return String(value)
    }
    static func lteMask(_ bands: Set<Int>, auto: Bool) throws -> String {
        if auto { return "0x" + String(lteAutoMask, radix: 16).uppercased() }
        guard !bands.isEmpty, bands.isSubset(of: Set(lteBands)) else { throw RouterError.invalidBands }
        let mask = bands.reduce(UInt64(0)) { $0 | (UInt64(1) << ($1 - 1)) }
        return "0x" + String(mask, radix: 16).uppercased()
    }
    static func nrMask(_ bands: Set<Int>, auto: Bool) throws -> String {
        guard auto || (!bands.isEmpty && bands.isSubset(of: Set(nrBands))) else { throw RouterError.invalidBands }
        return (auto ? nrAutoBands : bands.sorted()).map { String($0) }.joined(separator: ",")
    }
    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02X", $0) }.joined()
    }
    static func md5(_ text: String) -> String {
        Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func loginHash(password: String, challenge: String) -> String {
        sha256(sha256(password) + challenge)
    }
    // This model's own service.js (B15) always signs goform writes with
    // AD = MD5(MD5(wa_inner_version + cr_version) + RD), lowercase hex.
    // WEB_ATTR_IF_SUPPORT_SHA256 governs the login password hash only;
    // inferring a SHA256 AD from it made the router reject writes and
    // drop the session, so MD5 is the first and only AD form here.
    static func actionToken(inner: String, firmware: String, rd: String) -> String {
        md5(md5(inner + firmware) + rd)
    }
    static func localURL(address: String) throws -> URL {
        let raw = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4,
              parts.allSatisfy({ !$0.isEmpty && $0.count <= 3 && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              parts.allSatisfy({ Int($0) != nil }),
              let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]), let d = Int(parts[3]),
              [a,b,c,d].allSatisfy({ (0...255).contains($0) }),
              (a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)),
              let url = URL(string: "http://\(a).\(b).\(c).\(d)") else { throw RouterError.invalidAddress }
        return url
    }
    static func form(_ values: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encoded(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        return values.sorted { $0.key < $1.key }.map { encoded($0.key) + "=" + encoded($0.value) }.joined(separator: "&")
    }
}

/// Read-only interpretation of a single goform response; no inferred bands or bandwidth.
struct RadioSnapshot {
    let fields: [String:String]
    struct Secondary: Equatable, Identifiable {
        let band: Int
        let channel: String
        let bandwidth: Double?
        var pci: String? = nil
        var pciRaw: String? = nil
        var rsrp: Double? = nil
        var sinr: Double? = nil
        var identity: String = ""
        var id: String { identity.isEmpty ? "\(band)-\(channel)-\(pci ?? "")" : identity }
    }
    enum Attachment { case lte, sa, nsa, nr, legacy, unknown }
    var attachment: Attachment {
        switch mode {
        case "LTE","LTE+","4G","4G+","ONLY_LTE","LTE-A","LTE_CA","4G LTE": return .lte
        case "SA","NR5G-SA","NR5G_SA","5G-SA","5G SA","5G_SA","SA-5G","NR-SA","5GSA": return .sa
        case "ENDC","EN-DC","LTE-NSA","5G NSA","5G_NSA","5G-NSA","NR5G-NSA","NR5G_NSA","NSA","LTE+NR","LTE+5G",
             "LTE+NR5G","4G+5G","5G+4G","NSA-5G","5GNSA","NR-NSA","LTE/NR","5G/LTE": return .nsa
        case "5G","5G+","NR5G","NR": return .nr
        // Explicitly known non-LTE/NR states: stale carrier fields in the
        // same reply must not resurrect a carrier the router left.
        case "WCDMA","3G","2G","GSM","EDGE","UMTS","HSPA","HSPA+","NO_SERVICE","NO SERVICE",
             "DISCONNECTED","OFFLINE","SEARCHING","ONLY_WCDMA","ONLY_GSM": return .legacy
        default: return .unknown
        }
    }
    enum DualState: Equatable { case active, waiting, single, unknown }
    private func clean(_ key: String) -> String {
        (fields[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static let lteBandRegex = try? NSRegularExpression(pattern:"^(?:LTE BAND\\s*|B)?([0-9]{1,2})$")
    private static let nrBandRegex = try? NSRegularExpression(pattern:"^(?:NR5G BAND\\s*|NR BAND\\s*|N)?([0-9]{1,3})$")
    private func band(_ text: String, prefix: String) -> String? {
        let normalized = text.uppercased()
        guard let regex = prefix == "B" ? Self.lteBandRegex : Self.nrBandRegex,
              let m = regex.firstMatch(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)),
              let range = Range(m.range(at: 1), in: normalized),
              let n = Int(normalized[range]), n > 0 else { return nil }
        return prefix + String(n)
    }
    var lte: String? { band(clean("wan_active_band"), prefix: "B") ?? band(clean("lte_ca_pcell_band"), prefix: "B") }
    var nr: String? { band(clean("nr5g_action_band"), prefix: "n") }
    var mode: String { clean("network_type").uppercased() }
    var modeUncertain:Bool {
        !NetworkMode.reported(fields).isEmpty && NetworkMode.confirmed(fields) == nil
    }
    var configuredMode: String { NetworkMode.confirmed(fields)?.rawValue ?? "" }
    var configuredModeLabel: String {
        if modeUncertain { return "غير مؤكد · راجع قراءات وضع الشبكة" }
        switch NetworkMode.confirmed(fields) {
        case .auto,.autoAlt,.networkAuto: return "تلقائي"
        case .some(let mode): return mode.title
        case nil: return "غير معروف"
        }
    }
    var modeBlocksDual: Bool {
        // Only a confirmed single-generation configured mode blocks
        // applying both masks. An automatic or unconfirmed configured
        // mode stays open whatever the momentary attachment is (LTE
        // only, no service, ...): the user may set both masks and let
        // the router attach when coverage allows.
        switch NetworkMode.confirmed(fields) {
        case .lte,.sa,.wcdma: return true
        default: return false
        }
    }
    static func channel(_ text:String?,nr:Bool) -> Int? {
        guard let text, let n = Int(text.trimmingCharacters(in:.whitespacesAndNewlines)),
              (nr ? 1...3279165 : 0...262143).contains(n) else { return nil }
        return n
    }
    func channel(nr:Bool) -> Int? {
        let raw = clean(nr ? "nr5g_action_channel" : "wan_active_channel")
        return Self.channel(!nr && raw.isEmpty ? clean("lte_ca_pcell_arfcn") : raw,nr:nr)
    }
    // Carrier activity follows the reported attachment and carrier evidence
    // in this reply. The configured preference fields (net_select,
    // net_select_mode, current_network_mode) are differently scoped and can
    // legitimately disagree on real firmware; that disagreement must not
    // blank signal readings, bands and neighbours. Write paths keep their
    // own mode-uncertainty guards (modeUncertain, NRMaskReading, dual).
    var liveLTE: Bool {
        if [.lte,.nsa].contains(attachment) {
            if !clean("wan_active_channel").isEmpty || !clean("lte_ca_pcell_arfcn").isEmpty {
                return channel(nr:false) != nil
            }
            return RadioNumber.double(fields["lte_rsrp"],range:SignalMetric.rsrp.range) != nil
        }
        // Unrecognised network_type vocabulary: a complete serving-carrier
        // identity plus a valid RSRP in the same reply is still evidence.
        guard attachment == .unknown, lte != nil, channel(nr:false) != nil,
              RouterProtocol.pci(fields["lte_pci"],nr:false) != nil else { return false }
        return RadioNumber.double(fields["lte_rsrp"],range:SignalMetric.rsrp.range) != nil
    }
    var liveNR: Bool {
        guard nr != nil, channel(nr:true) != nil,
              RadioNumber.double(fields["Z5g_rsrp"],range:SignalMetric.rsrp.range) != nil else { return false }
        if [.sa,.nsa,.nr].contains(attachment) { return true }
        guard attachment == .unknown else { return false }
        return RouterProtocol.pci(fields["nr5g_pci"],nr:true) != nil
    }
    var dual: DualState {
        if modeUncertain { return .unknown }
        if modeBlocksDual { return .single }
        if attachment == .nsa { return liveLTE && lte != nil && liveNR ? .active : .waiting }
        if attachment == .sa || attachment == .lte { return .single }
        return .unknown
    }
    var lteCAActive: Bool { liveLTE && clean("wan_lte_ca").lowercased() == "ca_activated" }
    var primaryBandwidth: Double? { positiveBandwidth(clean("lte_ca_pcell_bandwidth")) }
    private func positiveBandwidth(_ raw: String) -> Double? {
        guard let n = Double(raw), n.isFinite, n > 0, n <= 400 else { return nil }
        return n
    }
    var secondary: [Secondary] {
        // Assumed field positions (not proven by service.js, which
        // only forwards this field): 0:index, 1:PCI, 3:band, 4:EARFCN, 5:MHz.
        // Keep repeated bands: intra-band CA is a distinct carrier.
        var seen = Set<String>()
        var result: [Secondary] = []
        let records = clean("lte_multi_ca_scell_info").split(separator:";").prefix(16)
        let signalRecords = clean("lte_multi_ca_scell_sig_info").split(separator:";")
        for (index,record) in records.enumerated() {
            let values = record.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard values.count >= 6, let b = Int(values[3]), (1...88).contains(b),
                  let arfcn = Self.channel(values[4],nr:false) else { continue }
            let key = "\(values[0])|\(values[1])|\(b)|\(arfcn)"
            guard seen.insert(key).inserted else { continue }
            // Signal records are matched positionally only when the
            // counts agree exactly; otherwise RSRP/SINR could be
            // attributed to the wrong carrier, so they stay blank.
            let sig = signalRecords.count == records.count
                ? signalRecords[index].split(separator:",",omittingEmptySubsequences:false).map(String.init) : []
            let rsrp = sig.count >= 3 ? RadioNumber.double(sig[0],range:SignalMetric.rsrp.range) : nil
            let sinr = sig.count >= 3 ? RadioNumber.double(sig[2],range:-30 ... 50) : nil
            result.append(Secondary(band:b,channel:String(arfcn),bandwidth:positiveBandwidth(values[5]),pci:RouterProtocol.pci(values[1],nr:false),pciRaw:values[1],rsrp:rsrp,sinr:sinr,identity:key))
        }
        // Some builds report only one secondary through the older fields.
        if records.isEmpty, let b = Int(clean("lte_ca_scell_band")), (1...88).contains(b),
           let legacy = Self.channel(clean("lte_ca_scell_arfcn"),nr:false) {
            result.append(Secondary(band: b, channel: String(legacy), bandwidth: positiveBandwidth(clean("lte_ca_scell_bandwidth"))))
        }
        return result
    }
    var reportedLTEBandwidth: Double? {
        // Never present configured-but-inactive secondary carriers as active bandwidth.
        guard lteCAActive, let primary = primaryBandwidth, !secondary.isEmpty,
              secondary.allSatisfy({ $0.bandwidth != nil }) else { return nil }
        return secondary.reduce(primary) { $0 + ($1.bandwidth ?? 0) }
    }
}

// Diagnostics hold only numeric timing/status. Never store request URLs, bodies, headers, or cookies.
struct RouterRequestMetrics: Equatable, Sendable {
    let durationMS: Int
    let httpStatus: Int?
    init?(duration: TimeInterval, httpStatus: Int?) {
        guard duration.isFinite, duration >= 0, duration <= 86400 else { return nil }
        durationMS = Int((duration * 1000).rounded())
        self.httpStatus = httpStatus.flatMap { (100...599).contains($0) ? $0 : nil }
    }
}

final class LocalOnlyDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let metricsLock = NSLock()
    private var latest: RouterRequestMetrics?
    func record(_ sample: RouterRequestMetrics) {
        metricsLock.lock()
        latest = sample
        metricsLock.unlock()
    }
    func metricsSnapshot() -> RouterRequestMetrics? {
        metricsLock.lock()
        defer { metricsLock.unlock() }
        return latest
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let status = (metrics.transactionMetrics.last?.response as? HTTPURLResponse)?.statusCode
        if let sample = RouterRequestMetrics(duration: metrics.taskInterval.duration, httpStatus: status) {
            record(sample)
        }
    }
    // Never follow redirects; a router response must not forward authentication data elsewhere.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor RouterAPI {
    typealias Fields = [String: String]
    private let base: URL
    private let session: URLSession
    private let transportDelegate: LocalOnlyDelegate
    private var generation = 0
    private var authorization: (@Sendable () async -> Bool)?
    private var authorizedAt:Date?
    private var authorizedRadio = Fields()
    private var authorizationRevision = 0
    private static let radioKeys = ["network_type","net_select","net_select_mode","current_network_mode",
                                    "lte_band_lock","nr5g_band_mask","nr5g_nsa_band_lock","nr5g_sa_band_lock"]
    func authorize(reading:Date?,context:Fields,preserveRevision:Bool = false,using check:@escaping @Sendable () async -> Bool) {
        // A fresh window for the second generation of a combined write
        // keeps the revision, so the LTE acceptance receipt stays valid.
        if !preserveRevision { authorizationRevision += 1 }
        authorizedAt = reading
        authorizedRadio = context.filter { Self.radioKeys.contains($0.key) }
        authorization = check
    }
    private var authenticated = false
    private var stok = ""
    // Kept in memory only so a session the router drops can be
    // re-established once; only an idempotent confirmed command, or one
    // not yet dispatched, is then retried. Cleared on explicit
    // disconnect, never persisted or logged.
    private var credential: String?
    private var lastIdentity = Fields()
    // Consecutive polling replies whose loginfo is not "ok". The web UI
    // tolerates three and ends the session on the fourth; mirror that.
    private var loginfoStrikes = 0
    // Automatic re-login must never fight a duplicate session, a wrong
    // password, or a login lock: each extra attempt can extend the lock.
    private enum LoginBlock { case duplicate, wrongPassword, locked(until:Date?,detail:String) }
    private var loginBlock: LoginBlock?
    private var loginInProgress = false
    private static let identityFields = "hardware_version,web_version,wa_inner_version,cr_version,software_version,model_name,product_name"
    private var identity = Fields()
    private var targetVerified:Bool { !identity.isEmpty }
    private var actionInProgress = false
    private static func identityValues(_ fields:Fields) -> Fields {
        let allowed = Set(identityFields.components(separatedBy:","))
        return fields.filter { allowed.contains($0.key) }
            .mapValues { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
            .filter { !$0.value.isEmpty }
    }
    // A transiently missing identity field must not destroy a healthy
    // session: compare only fields present on both sides, require the
    // model/inner-version fields the verified identity carries, and
    // treat a short reply as incomplete (re-read) rather than a
    // different device. A present field that differs, or observed
    // fields that contradict the MC801A target, is a mismatch.
    private enum IdentityVerdict { case match, incomplete, mismatch }
    private static func identityVerdict(expected:Fields,observed:Fields) -> IdentityVerdict {
        if observed.isEmpty { return .incomplete }
        let common = Set(expected.keys).intersection(observed.keys)
        // A present field that differs is a different device even when
        // another identity field is missing from the same reply.
        if common.contains(where:{ expected[$0] != observed[$0] }) { return .mismatch }
        for key in ["model_name","wa_inner_version"] where expected[key] != nil && observed[key] == nil {
            return .incomplete
        }
        if common.isEmpty && !expected.isEmpty {
            // No overlap to compare: incomplete, unless the reply
            // explicitly names a different model.
            return observed["model_name"] != nil && !RouterProtocol.isTarget(observed)
                ? .mismatch : .incomplete
        }
        if !RouterProtocol.isTarget(observed),
           ["model_name","product_name","hardware_version","software_version","wa_inner_version"]
               .contains(where:{ observed[$0] != nil }) { return .mismatch }
        if expected.isEmpty {
            return RouterProtocol.isTarget(observed) ? .match : .mismatch
        }
        return common.isEmpty ? .incomplete : .match
    }
    // Read identity against the verified pin, re-reading once when the
    // reply is merely incomplete. Mismatch invalidates; incomplete
    // throws invalidResponse and leaves the session untouched.
    private func verifiedIdentity(expected:Fields) async throws -> Fields {
        for attempt in 0...1 {
            let observed = Self.identityValues(try await read(Self.identityFields))
            switch Self.identityVerdict(expected:expected,observed:observed) {
            case .match: return observed
            case .mismatch:
                invalidateSession()
                throw RouterError.incompatibleDevice
            case .incomplete:
                if attempt == 1 { throw RouterError.invalidResponse }
            }
        }
        throw RouterError.invalidResponse
    }
    private var advancedCapabilities = RouterCapabilities()
    #if os(macOS)
    typealias Simulation = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private var simulation: Simulation?
    func simulate(using handler: @escaping Simulation) { simulation = handler }
    #endif
    // loginfo is requested in polling only: on this firmware its value
    // is "ok" while the management session is alive (not yes/no). A
    // polling reply that reports anything else counts as one strike;
    // three consecutive strikes end the session, mirroring the web
    // UI's counter. An explicit denial in a reply that was not asked
    // for loginfo still invalidates immediately.
    static let statusFields = "lte_pci,wan_ipaddr,pm_sensor_mdm,pm_modem_5g,nr5g_pci,nr5g_action_channel,nr5g_action_band,Z5g_SINR,Z5g_rsrp,Z5g_rsrq,Z5g_RSRQ,Z5g_rssi,Z5g_RSSI,nr5g_action_bandwidth,wan_active_band,wan_active_channel,wan_lte_ca,lte_multi_ca_scell_info,network_type,lte_rsrq,lte_rssi,lte_rsrp,lte_snr,lte_ca_pcell_band,lte_ca_pcell_bandwidth,lte_ca_scell_band,lte_ca_scell_bandwidth,lte_ca_pcell_arfcn,lte_ca_scell_arfcn,ppp_status,net_select,net_select_mode,current_network_mode,lte_band_lock,nr5g_band_mask,lte_ca_scell_present,lte_ca_scell_ca_activated,cell_id,nr5g_cell_id,Z5g_CELL_ID,ngbr_cell_info,lte_pci_lock,lte_earfcn_lock,nr5g_cell_lock,nr5g_nsa_band_lock,nr5g_sa_band_lock,lte_multi_ca_scell_sig_info,realtime_rx_thrpt,realtime_tx_thrpt,realtime_rx_bytes,realtime_tx_bytes,realtime_time,monthly_rx_bytes,monthly_tx_bytes,dns_mode,prefer_dns_manual,standby_dns_manual,ipv6_dns_mode,ipv6_prefer_dns_manual,ipv6_standby_dns_manual,network_provider_fullname,network_provider,opms_wan_mode,ip_passthrough_enabled,nr5g_bandwidth,loginfo"
    init(address: String) throws {
        base = try RouterProtocol.localURL(address: address)
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 12
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false // manage only the router's stok in memory
        // Single-session firmware rotates stok and can drop the session
        // when parallel requests race it; serialize transport requests.
        config.httpMaximumConnectionsPerHost = 1
        let delegate = LocalOnlyDelegate()
        transportDelegate = delegate
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }
    func metricsSnapshot() -> RouterRequestMetrics? { transportDelegate.metricsSnapshot() }
    // Stream with a hard byte cap: a wrong or hostile device on the
    // LAN must not be able to exhaust memory before any size check.
    private func cappedData(_ req:URLRequest,cap:Int,oversized:Error) async throws -> (Data,URLResponse) {
        #if os(macOS)
        guard let simulation else { throw RouterError.invalidResponse }
        let (data,response) = try await simulation(req)
        guard data.count <= cap else { throw oversized }
        return (data,response)
        #else
        do {
            let (bytes,response) = try await session.bytes(for:req)
            if response.expectedContentLength > Int64(cap) { throw oversized }
            var data = Data()
            data.reserveCapacity(min(cap,65_536))
            for try await byte in bytes {
                data.append(byte)
                if data.count > cap { throw oversized }
            }
            return (data,response)
        } catch let error as URLError where error.code == .cancelled && Task.isCancelled {
            throw CancellationError()
        }
        #endif
    }
    private func invalidateSession() {
        generation += 1
        authenticated = false
        stok = ""
        if !identity.isEmpty { lastIdentity = identity }
        identity.removeAll()
        // The confirmed-write authorization is preserved across a dropped
        // session so recoverSession() can re-prove the same identity and
        // retry the command the user confirmed. It stays time-bounded
        // (30s), closure-checked against the confirmed reading, and the
        // revision bump invalidates anything staged before the drop.
        authorizationRevision += 1
        loginfoStrikes = 0
    }
    // Both goform and JS resources can return an HTTP 200 logout envelope.
    // MIME is not reliable on embedded web servers.
    private func checkSession(_ http:HTTPURLResponse, object:[String:Any]?, tolerateLoginfo:Bool = false) throws {
        let loginfo = (object?["loginfo"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if let loginfo, loginfo == "ok" { loginfoStrikes = 0 }
        var denied = loginfo != nil && loginfo! != "ok"
        if denied && tolerateLoginfo && authenticated && http.statusCode == 200 {
            // Polling asked for loginfo: tolerate three contrary readings,
            // end the session on the fourth consecutive one.
            loginfoStrikes += 1
            if loginfoStrikes < 4 { denied = false }
        }
        guard authenticated && ([401,403].contains(http.statusCode) || denied) else { return }
        // A write the router accepted (result success) landed even if the
        // same reply says the session is now gone; report the success and
        // let the next command re-login instead of resending this one.
        let accepted = http.statusCode == 200 && (object?["result"] as? String) == "success"
        invalidateSession()
        if !accepted { throw RouterError.noSession }
    }
    func hasSession() -> Bool { authenticated && !stok.isEmpty }
    func disconnect() {
        credential = nil
        lastIdentity = [:]
        loginBlock = nil
        invalidateSession()
        session.invalidateAndCancel()
    }
    // Best-effort LOGOUT, proven in the reference (logout builds
    // {isTest,goformId:"LOGOUT"} and posts it signed like any write).
    // Never re-logs in to log out, never retries, and every failure is
    // swallowed: the local disconnect that follows always runs. The
    // confirmed-write authorization is bypassed because ending the
    // session is not a settings change; identity is still re-proved
    // from the token read before anything is sent.
    func logoutBestEffort() async {
        guard authenticated, targetVerified, !stok.isEmpty else { return }
        let expected = identity
        let work = Task {
            let token = try await self.read("wa_inner_version,cr_version")
            let inner = [token["wa_inner_version"],expected["wa_inner_version"]]
                .compactMap { $0 }
                .first { !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
            guard let inner else { return }
            if let expectedInner = expected["wa_inner_version"],
               inner.trimmingCharacters(in:.whitespacesAndNewlines) != expectedInner { return }
            let firmware = token["cr_version"] ?? expected["cr_version"] ?? ""
            if let expectedCR = expected["cr_version"], !firmware.isEmpty, !expectedCR.isEmpty,
               firmware != expectedCR { return }
            let rd = (try await self.read("RD",multiData:false))["RD"] ?? ""
            guard !rd.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
            var body = ["goformId":"LOGOUT","isTest":"false"]
            body["AD"] = RouterProtocol.actionToken(inner:inner,firmware:firmware,rd:rd)
            _ = try await self.request(write:true,values:body,bypassAuthorization:true)
        }
        // Cap the whole attempt so a hung router cannot stall the
        // disconnect; the local teardown invalidates the session anyway.
        let timeout = Task { try? await Task.sleep(for:.seconds(3)); work.cancel() }
        _ = await work.result
        timeout.cancel()
    }
    private func request(write:Bool, values:Fields, isLogin:Bool = false, bypassAuthorization:Bool = false, onDispatch:(() -> Void)? = nil) async throws -> Fields {
        try Task.checkCancellation()
        let original = generation
        let revision = authorizationRevision
        if write && !isLogin && !bypassAuthorization, let authorization {
            let allowed = await authorization()
            guard generation == original else { throw RouterError.noSession }
            guard allowed, revision == authorizationRevision else {
                throw RouterError.staleReading
            }
        }
        guard generation == original else { throw RouterError.noSession }
        if write && !isLogin && (!authenticated || !targetVerified || stok.isEmpty) { throw RouterError.noSession }
        try Task.checkCancellation()
        let endpoint = write ? "goform/goform_set_cmd_process" : "goform/goform_get_cmd_process"
        let url = base.appendingPathComponent(endpoint)
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        if !write {
            // The web UI cache-busts every goform GET with _=<ms>; a
            // cached RD or status reply must never be replayed.
            var query = values
            query["_"] = String(Int(Date().timeIntervalSince1970 * 1000))
            components.percentEncodedQuery = RouterProtocol.form(query)
        }
        var req = URLRequest(url: components.url!)
        req.httpMethod = write ? "POST" : "GET"
        req.setValue(base.absoluteString + "/", forHTTPHeaderField: "Referer")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue("application/json, */*", forHTTPHeaderField: "Accept")
        req.setValue("stok=" + stok, forHTTPHeaderField: "Cookie")
        if write {
            req.setValue(base.absoluteString, forHTTPHeaderField: "Origin")
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data(RouterProtocol.form(values).utf8)
        }
        req.httpShouldHandleCookies = false
        if write && !isLogin && !bypassAuthorization { try requireFreshAuthorization() }
        onDispatch?()
        let (data, response) = try await cappedData(req,cap:1_000_000,oversized:RouterError.invalidResponse)
        // A write reply that already arrived is reported as-is even if
        // the task was cancelled or the session generation moved on:
        // discarding an accepted reply would invite a duplicate command.
        if !write {
            try Task.checkCancellation()
            guard generation == original else { throw RouterError.noSession }
        }
        guard let http = response as? HTTPURLResponse else { throw RouterError.invalidResponse }
        let object = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
        // A write reply from an older generation is reported as-is
        // but must not mutate the newer session: checkSession could
        // invalidate it and the reply's stok would overwrite the
        // current token.
        let staleGeneration = generation != original
        let wasAuthenticated = authenticated
        if !staleGeneration {
            try checkSession(http,object:object,tolerateLoginfo:(values["cmd"] ?? "").components(separatedBy:",").contains("loginfo"))
        }
        let sessionInvalidated = wasAuthenticated && !authenticated
        guard http.statusCode == 200, let object else { throw RouterError.invalidResponse }
        let headers = http.allHeaderFields.reduce(into: [String:String]()) { result, pair in
            result[String(describing: pair.key)] = String(describing: pair.value)
        }
        if !staleGeneration, !sessionInvalidated,
           let token = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url).first(where: { $0.name == "stok" }) {
            // Some firmware quotes the stok value; echoing the quotes back
            // is tolerated by reads but can fail write authentication.
            stok = token.value.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t"))
        }
        // A JSON boolean must never become "1" (a band mask!), and a
        // JSON number for a hex-semantic field must not be
        // re-parsed as hex text: 30 would become PCI 48.
        let hexKeys:Set<String> = ["lte_band_lock","lte_pci","nr5g_pci","cell_id",
                                   "nr5g_cell_id","Z5g_CELL_ID","lte_pci_lock","lte_earfcn_lock"]
        return object.reduce(into: Fields()) { acc, pair in
            if let s = pair.value as? String { acc[pair.key] = s }
            else if let n = pair.value as? NSNumber,
                    CFGetTypeID(n) != CFBooleanGetTypeID(),
                    !hexKeys.contains(pair.key) { acc[pair.key] = n.stringValue }
        }
    }
    private func read(_ cmd: String, multiData:Bool = true) async throws -> Fields {
        var values = ["isTest":"false","cmd":cmd]
        if multiData { values["multi_data"] = "1" }
        return try await request(write: false, values: values)
    }
    func login(password: String, automatic:Bool = false) async throws {
        // The actor re-enters at every await, so without this guard
        // two overlapping logins would both post LOGIN and race on
        // stok/credential/loginBlock; the second could hit the
        // duplicate-session reply or consume a lock attempt.
        guard !loginInProgress else { throw RouterError.noSession }
        loginInProgress = true
        defer { loginInProgress = false }
        // Login itself is not a confirmed write; the write-authorization
        // closure (which requires an in-flight confirmed command) must not
        // veto re-login during polling recovery.
        if automatic, let loginBlock {
            switch loginBlock {
            case .duplicate: throw RouterError.duplicateSession
            case .wrongPassword: throw RouterError.wrongPassword
            case .locked(let until,let detail):
                // Unknown expiry (result "5" with unreadable counters)
                // must not clear the block: automatic re-login could
                // extend the firmware lock. Manual login clears it.
                if until == nil || Date() < until! { throw RouterError.loginLocked(detail) }
                self.loginBlock = nil
            }
        }
        if !automatic { loginBlock = nil }
        let savedAuthorization = authorization
        authorization = nil
        defer { authorization = savedAuthorization }
        invalidateSession()
        let challenge = try await read("LD",multiData:false)
        guard let ld = challenge["LD"], !ld.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw RouterError.noChallenge }
        stok = ""
        // service.js posts LOGIN to goform_set_cmd_process; a GET login
        // is not the form this firmware answers reliably.
        let response = try await request(write: true, values: ["isTest":"false","goformId":"LOGIN","password":RouterProtocol.loginHash(password: password, challenge: ld)], isLogin: true)
        switch response["result"] {
        case "0","4":
            guard !stok.isEmpty else { throw RouterError.loginRejected }
            authenticated = true
            credential = password
            loginBlock = nil
            loginfoStrikes = 0
        case "2":
            // Another management session is open. Never retry
            // automatically: that would fight the other session.
            loginBlock = .duplicate
            throw RouterError.duplicateSession
        case "3":
            // Wrong password only: login_lock_time may be a configured
            // duration, so it never proves a lock without result "5".
            loginBlock = .wrongPassword
            throw RouterError.wrongPassword
        case "5":
            let lock = await loginLockState()
            let block = lock ?? LoginBlock.locked(until:nil,detail:"")
            loginBlock = block
            throw RouterError.loginLocked(lockDetail(block))
        default:
            throw RouterError.loginRejected
        }
    }
    private func lockDetail(_ block:LoginBlock) -> String {
        if case .locked(_,let detail) = block { return detail }
        return ""
    }
    // After a failed login, read the firmware's own counters. A positive
    // login_lock_time means further attempts are locked out; automatic
    // re-login then stops until the lock expires.
    private func loginLockState() async -> LoginBlock? {
        guard let fields = try? await read("psw_fail_num_str,login_lock_time") else { return nil }
        let failures = Int(fields["psw_fail_num_str"]?.trimmingCharacters(in:.whitespacesAndNewlines) ?? "")
        let lock = Int(fields["login_lock_time"]?.trimmingCharacters(in:.whitespacesAndNewlines) ?? "") ?? 0
        guard lock > 0 else { return nil }
        var detail = ""
        if let failures, failures > 0 { detail += "عداد محاولات الدخول: \(failures). " }
        if lock <= 86400 {
            detail += "المتبقي نحو " + ArabicCount.seconds(lock) + "."
            return .locked(until:Date().addingTimeInterval(TimeInterval(lock)),detail:detail)
        }
        // No evidence this field is ever a Unix timestamp; an
        // out-of-range value means a lock with unknown expiry.
        return .locked(until:nil,detail:detail)
    }
    // Re-establish a session the router dropped (single-session firmware
    // ends it on a rejected write, a timeout, or another login) and prove
    // it is the same router before any confirmed command is retried. The
    // write authorization the user confirmed is preserved across the
    // re-login; identity mismatch fails closed.
    func recoverSession() async throws {
        guard let credential else { throw RouterError.noSession }
        let expected = lastIdentity
        let savedAuthorization = authorization
        let savedAt = authorizedAt
        let savedRadio = authorizedRadio
        let savedCapabilities = advancedCapabilities
        let savedRevision = authorizationRevision
        try await login(password: credential, automatic: true)
        authorizationRevision = savedRevision
        authorization = savedAuthorization
        authorizedAt = savedAt
        authorizedRadio = savedRadio
        advancedCapabilities = savedCapabilities
        let verified = try await verifiedIdentity(expected:expected)
        // Keep verified fields the recovery reply omitted; present
        // fields were compared above.
        identity = expected.merging(verified) { _,new in new }
        lastIdentity = identity
    }
    // Re-login transparently when the router dropped the session between
    // commands, so a confirmed change is not lost to a dead session.
    private func ensureSession() async throws {
        if !authenticated { try await recoverSession() }
    }
    func status() async throws -> Fields {
        guard authenticated else { throw RouterError.noSession }
        let fields = try await read(Self.statusFields)
        guard !stok.isEmpty else {
            throw RouterError.noSession
        }
        // A short or blank telemetry reply alone is not an authentication failure.
        let signals = ["network_type","lte_rsrp","nr5g_action_band","wan_active_band","wan_active_channel"]
        guard signals.contains(where:{ !(fields[$0] ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty })
        else { throw RouterError.invalidResponse }
        return fields
    }
    func administration() async throws -> Fields {
        guard authenticated else { throw RouterError.noSession }
        guard targetVerified else { throw RouterError.incompatibleDevice }
        let allowed = Set(RouterAdministration.keys)
        // loginfo is requested in polling only, where contrary readings
        // are tolerated up to the web UI's four-strike counter.
        let values = try await read(RouterAdministration.keys.joined(separator:","))
        return values.filter { allowed.contains($0.key) }
    }
    func info(retryingAfterInterruption:Bool = false) async throws -> Fields {
        guard authenticated else { throw RouterError.noSession }
        if targetVerified {
            // Compare against the verified pin: a present field that
            // differs fails closed, a merely incomplete reply is
            // re-read once and then reported invalid without ending
            // the session. Never silently bind an existing
            // authorization to another router.
            let verified = try await verifiedIdentity(expected:identity)
            identity = identity.merging(verified) { _,new in new }
            lastIdentity = identity
            return identity
        }
        let values = try await read(Self.identityFields)
        let verified = Self.identityValues(values)
        if retryingAfterInterruption && verified.isEmpty {
            throw RouterError.invalidResponse
        }
        if RouterProtocol.isTarget(verified) {
            identity = verified
            lastIdentity = verified
        }
        return values
    }
    private func requireFreshAuthorization() throws {
        // Thirty seconds: a confirmed write re-reads identity, radio state
        // and a fresh RD, and may re-login once if the router dropped the
        // session. Mask stability is re-validated on every attempt, which
        // is the real protection; ten seconds expired mid-write on slow
        // firmware.
        guard authorization != nil, let authorizedAt, (0...30).contains(Date().timeIntervalSince(authorizedAt)) else {
            throw RouterError.staleReading
        }
    }
    // An accepted POST allows only its requested LTE value in addition to
    // the pre-change value. It is not a readback or a new authorization.
    struct LTEAcceptance:Sendable {
        fileprivate let router:ObjectIdentifier
        fileprivate let revision:Int
        fileprivate let mask:UInt64
    }
    private static func maskValue(_ raw:String) -> UInt64? {
        var digits = raw.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if digits.hasPrefix("0x") { digits.removeFirst(2) }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return UInt64(digits,radix:16)
    }
    private func validateRadio(_ keys:Fields, command:String, after accepted:LTEAcceptance?) throws {
        let nr = command == "WAN_PERFORM_NR5G_BAND_LOCK"
        if let accepted {
            guard nr, accepted.router == ObjectIdentifier(self), accepted.revision == authorizationRevision else {
                throw RouterError.staleReading
            }
        }
        // A missing optional key does not erase the authorized reading. An
        // explicitly changed field cannot be supplied from that older reading.
        // Each command compares only the fields it depends on:
        // network_type and the configured-mode fields legitimately flip
        // between reads on real firmware, and comparing the whole radio
        // snapshot vetoed unrelated commands (cell lock, WAN, DNS,
        // reboot) on changes they do not depend on. Identity, session
        // and fresh authorization are still enforced for every write.
        let relevant: [String]
        switch command {
        case "BAND_SELECT": relevant = ["lte_band_lock"]
        case "WAN_PERFORM_NR5G_BAND_LOCK":
            relevant = ["lte_band_lock","nr5g_band_mask","nr5g_nsa_band_lock","nr5g_sa_band_lock"]
        case "SET_BEARER_PREFERENCE":
            // net_select is the configured bearer preference; the
            // operator-selection and current-mode fields are
            // differently scoped and flip without a bearer change.
            relevant = ["net_select"]
        case "LTE_LOCK_CELL_SET","NR5G_LOCK_CELL_SET","CONNECT_NETWORK",
             "OPERATION_MODE","ROUTER_DNS_SETTING","REBOOT_DEVICE":
            relevant = []
        default: relevant = Self.radioKeys
        }
        var radio = authorizedRadio
        for key in Self.radioKeys {
            guard let raw = keys[key] else { continue }
            let before = (authorizedRadio[key] ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            let now = raw.trimmingCharacters(in:.whitespacesAndNewlines)
            if relevant.contains(key) {
                if key == "lte_band_lock", !now.isEmpty || !before.isEmpty {
                    guard let value = Self.maskValue(now),
                          value == Self.maskValue(before) || value == accepted?.mask else { throw RouterError.staleReading }
                } else if now != before { throw RouterError.staleReading }
            }
            radio[key] = now
        }
        if nr {
            let current = NRMaskReading(RadioSnapshot(fields:radio))
            if current.conflictDetected { throw RouterError.staleReading }
            // An NSA-to-SA (or reverse) source switch since confirmation
            // changes which lock the mask lands in; stop instead of writing.
            let before = NRMaskReading(RadioSnapshot(fields:authorizedRadio))
            if let old = before.source, let new = current.source, old != new {
                throw RouterError.staleReading
            }
        }
    }
    private func targetReached(_ fields:Fields,args:Fields) -> Bool {
        switch args["goformId"] {
        case "BAND_SELECT":
            guard let target = args["lte_band_mask"].flatMap(Self.maskValue),
                  let current = fields["lte_band_lock"].flatMap(Self.maskValue) else { return false }
            return target == current
        case "WAN_PERFORM_NR5G_BAND_LOCK":
            guard let target = args["nr5g_band_mask"] else { return false }
            let wanted = Set(target.split(separator:",").compactMap { Int($0) })
            return !wanted.isEmpty && NRMaskReading(RadioSnapshot(fields:fields)).bands == wanted
        default: return false
        }
    }
    private func attemptAction(_ args:Fields,after accepted:LTEAcceptance?,observedNR:NRLockTarget?,checkTarget:Bool,onDispatch:(() -> Void)?) async throws -> Fields {
        guard authenticated else { throw RouterError.noSession }
        guard targetVerified else { throw RouterError.incompatibleDevice }
        try requireFreshAuthorization()
        let original = generation, expected = identity, revision = authorizationRevision
        var requested = Self.radioKeys
        if observedNR != nil {
            requested += ["nr5g_pci","nr5g_action_channel","nr5g_action_band","nr5g_cell_id","Z5g_CELL_ID","Z5g_rsrp"]
        }
        // Identity and radio state in one read. loginfo stays in the
        // polling read, where its four-strike counter applies.
        var keys = try await read(Self.identityFields + "," + requested.joined(separator:","))
        var current = Self.identityValues(keys)
        if Self.identityVerdict(expected:expected,observed:current) == .incomplete {
            // One re-read for a transiently short identity reply; the
            // radio fields from the first read stay in keys.
            let reread = try await read(Self.identityFields + "," + requested.joined(separator:","))
            keys.merge(reread) { _,new in new }
            current = Self.identityValues(keys)
        }
        switch Self.identityVerdict(expected:expected,observed:current) {
        case .match: break
        case .incomplete: throw RouterError.invalidResponse
        case .mismatch:
            invalidateSession()
            throw RouterError.incompatibleDevice
        }
        if let observedNR {
            let observedFields = try await status()
            guard NRLockTarget(observedFields) == observedNR else { throw RouterError.changedNRCell }
            keys.merge(observedFields) { _,new in new }
        }
        // A retry after a dropped session first checks whether the
        // confirmed mask already landed; resending is then unnecessary.
        if checkTarget, targetReached(keys,args:args) { return ["result":"success"] }
        try validateRadio(keys,command:args["goformId"] ?? "",after:accepted)
        // Token fields as service.js requests them: inner/cr first,
        // then a separate cmd=RD read (no multi_data) immediately
        // before the POST. Values are used raw, never trimmed: the
        // firmware hashes the exact strings it reported.
        // cr_version is legitimately empty on some builds and must not
        // block the write; only the inner version and RD are required.
        let token = try await read("wa_inner_version,cr_version")
        keys.merge(token) { _,new in new }
        try validateRadio(keys,command:args["goformId"] ?? "",after:accepted)
        let inner = [token["wa_inner_version"],expected["wa_inner_version"]]
            .compactMap { $0 }
            .first { !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
        if let expectedInner = expected["wa_inner_version"], let inner,
           inner.trimmingCharacters(in:.whitespacesAndNewlines) != expectedInner {
            invalidateSession()
            throw RouterError.incompatibleDevice
        }
        guard let inner else { throw RouterError.tokenUnavailable }
        // cr_version may be legitimately empty, but a missing key means
        // the token read was incomplete: fall back to the identity value
        // instead of hashing an empty string into a wrong AD.
        let firmware = token["cr_version"] ?? expected["cr_version"] ?? ""
        if let expectedCR = expected["cr_version"], !firmware.isEmpty, !expectedCR.isEmpty,
           firmware != expectedCR {
            invalidateSession()
            throw RouterError.incompatibleDevice
        }
        try Task.checkCancellation()
        guard generation == original, authenticated, !stok.isEmpty, Self.identityVerdict(expected:expected,observed:identity) == .match else { throw RouterError.noSession }
        guard revision == authorizationRevision else { throw CancellationError() }
        try requireFreshAuthorization()
        if let observedNR, NRLockTarget(keys) != observedNR { throw RouterError.changedNRCell }
        let rd = (try await read("RD",multiData:false))["RD"] ?? ""
        guard !rd.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw RouterError.tokenUnavailable }
        try Task.checkCancellation()
        guard generation == original, authenticated, !stok.isEmpty else { throw RouterError.noSession }
        guard revision == authorizationRevision else { throw CancellationError() }
        try requireFreshAuthorization()
        var body = args
        body["isTest"] = "false"
        body["AD"] = RouterProtocol.actionToken(inner: inner, firmware: firmware, rd: rd)
        return try await request(write:true,values:body,onDispatch:onDispatch)
    }
    private func sendAction(_ args:Fields,after accepted:LTEAcceptance? = nil,observedNR:NRLockTarget? = nil,onDispatch:(() -> Void)? = nil) async throws -> Fields {
        try await ensureSession()
        guard targetVerified else { throw RouterError.incompatibleDevice }
        try requireFreshAuthorization()
        guard !actionInProgress else { throw RouterError.invalidConfiguration }
        actionInProgress = true
        defer { actionInProgress = false }
        let command = args["goformId"] ?? ""
        // Idempotent setting commands may be retried once after
        // re-login; reboot and APN activation may not. A rejected
        // reply is not resent: AD has one form (MD5) on this model.
        let idempotent = ["BAND_SELECT","WAN_PERFORM_NR5G_BAND_LOCK","SET_BEARER_PREFERENCE",
                          "LTE_LOCK_CELL_SET","NR5G_LOCK_CELL_SET","CONNECT_NETWORK","DISCONNECT_NETWORK","OPERATION_MODE","ROUTER_DNS_SETTING"].contains(command)
        var recovered = false
        var everDispatched = false
        while true {
            var dispatched = false
            do {
                return try await attemptAction(args,after:accepted,
                                               observedNR:observedNR,checkTarget:recovered) {
                    dispatched = true
                    everDispatched = true
                    onDispatch?()
                }
            } catch RouterError.staleReading where everDispatched {
                // A stale-reading verdict after an actual dispatch must
                // never claim nothing was sent.
                throw RouterError.dispatchedUnconfirmed
            } catch is CancellationError where everDispatched {
                throw RouterError.dispatchedUnconfirmed
            } catch RouterError.noSession where dispatched && !idempotent {
                // The request already reached the router; resending a
                // reboot or APN command after re-login could apply it
                // twice. Report it sent-but-unconfirmed instead.
                throw RouterError.dispatchedUnconfirmed
            } catch RouterError.noSession where !hasSession() && !recovered {
                // The router dropped the session before or during the
                // write (single-session firmware does this on rejection,
                // timeout, or another login). Re-login once, prove the
                // same identity, and retry the confirmed command; the
                // retry first checks whether the mask already landed.
                // A duplicate/locked/wrong-password login throws its own
                // error here and is never retried automatically.
                recovered = true
                try await recoverSession()
            }
        }
        throw RouterError.noSession
    }
    private func action(_ args:Fields,after accepted:LTEAcceptance? = nil) async throws {
        let answer = try await sendAction(args,after:accepted)
        guard answer["result"] == "success" else { throw RouterError.rejected("رفض أو رد غير معروف") }
    }
    func requireReadbackCapabilities() throws -> RouterCapabilities {
        guard authenticated && targetVerified else { throw RouterError.noSession }
        return advancedCapabilities
    }
    func requireBands(lte:Bool,nr:Bool) async throws {
        try await ensureSession()
        guard targetVerified else { throw RouterError.incompatibleDevice }
        // A verified MC801A that itself reports a band-lock mask proves the
        // feature exists; the fragile firmware-JS grammar must not be the
        // sole gate for the core band commands. Identity, session, fresh
        // authorization and mask stability are still enforced in sendAction,
        // and the router's success reply plus readback decide the result.
        func reported(_ key:String) -> Bool {
            !(authorizedRadio[key] ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
        let lteEvidence = reported("lte_band_lock")
        let nrEvidence = ["nr5g_band_mask","nr5g_nsa_band_lock","nr5g_sa_band_lock"].contains(where:reported)
        func supported(_ result:RouterCapabilities) -> Bool {
            (!lte || result.lteBands || lteEvidence) && (!nr || result.nrBands || nrEvidence)
        }
        if supported(advancedCapabilities) { return }
        if !advancedCapabilities.inspected { _ = try await discoverCapabilities(includeRestart:false) }
        guard supported(advancedCapabilities) else {
            throw advancedCapabilities.inspected ? RouterError.unsupported : RouterError.capabilityReadFailed
        }
    }
    @discardableResult
    func setLTE(_ bands:Set<Int>, auto:Bool) async throws -> LTEAcceptance {
        let revision = authorizationRevision
        try await requireBands(lte:true,nr:false)
        let mask = try RouterProtocol.lteMask(bands,auto:auto)
        guard revision == authorizationRevision, let value = Self.maskValue(mask) else { throw RouterError.staleReading }
        try await action(["goformId":"BAND_SELECT","is_gw_band":"0","gw_band_mask":"0","is_lte_band":"1","lte_band_mask":mask])
        return LTEAcceptance(router:ObjectIdentifier(self),revision:authorizationRevision,mask:value)
    }
    func setNR(_ bands:Set<Int>, auto:Bool, after accepted:LTEAcceptance? = nil) async throws {
        let revision = authorizationRevision
        try await requireBands(lte:false,nr:true)
        guard revision == authorizationRevision else { throw RouterError.staleReading }
        let mask = try RouterProtocol.nrMask(bands,auto:auto)
        try await action(["goformId":"WAN_PERFORM_NR5G_BAND_LOCK","nr5g_band_mask":mask],after:accepted)
    }
    private func readFirmwareText(_ path: String) async throws -> String? {
        try Task.checkCancellation()
        guard authenticated, targetVerified, !stok.isEmpty else { throw RouterError.noSession }
        let original = generation
        let url = base.appendingPathComponent(path)
        var req = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData)
        req.setValue(base.absoluteString + "/",forHTTPHeaderField:"Referer")
        req.setValue("stok=" + stok,forHTTPHeaderField:"Cookie")
        req.httpShouldHandleCookies = false
        let (data,response) = try await cappedData(req,cap:4_000_000,oversized:ServiceRead.oversized)
        try Task.checkCancellation()
        guard generation == original else { throw RouterError.noSession }
        guard let http = response as? HTTPURLResponse else { throw RouterError.invalidResponse }
        let envelope = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
        try checkSession(http,object:envelope)
        if let envelope, !envelope.isEmpty { throw ServiceRead.wrongContent }
        if [404,410].contains(http.statusCode) { return nil }
        guard http.statusCode == 200 else { throw ServiceRead.http(http.statusCode) }
        guard data.count <= 4_000_000 else { throw ServiceRead.oversized }
        guard let text = String(data:data,encoding:.utf8) else { throw ServiceRead.encoding }
        let clean = text.trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{FEFF}")))
        guard !clean.hasPrefix("<"), !["text/html","application/xhtml+xml","application/json"].contains(http.mimeType?.lowercased() ?? ""),
              !data.contains(0) else { throw ServiceRead.wrongContent }
        return clean.isEmpty ? nil : clean
    }

    func discoverCapabilities(includeRestart:Bool = true) async throws -> RouterCapabilities {
        try await ensureSession()
        guard targetVerified else { throw RouterError.incompatibleDevice }
        let original = generation
        let previousCapabilities = advancedCapabilities
        var complete = true
        var serviceFailure:ServiceRead?
        func load(_ name:String) async throws -> String? {
            do {
                // A 404/empty optional asset (config, entry bundle or a
                // referenced module) is a complete answer: that file
                // does not exist on this firmware. Only service.js
                // itself being absent (checked below) or a read error
                // makes the scan incomplete; otherwise a firmware
                // without main/home/app bundles could never finish
                // inspection and every unannounced command would be
                // reported as an incomplete read instead of absent.
                return try await readFirmwareText(name)
            } catch RouterError.noSession { throw RouterError.noSession }
            catch is CancellationError { throw CancellationError() }
            catch {
                if name == "js/service.js" { serviceFailure = (error as? ServiceRead) ?? .unavailable }
                complete = false
                return nil
            }
        }

        let service = try await load("js/service.js")
        let mainConfig = try await load("js/config/config.js") ?? ""
        var config = mainConfig, localConfig:String?
        switch RouterCapabilities.deviceConfig(in:mainConfig) {
        case .absent: break
        case .invalid: config = ""; complete = false
        case .path(let path):
            if let local = try await load(path) { localConfig = local }
            else { config = ""; complete = false }
        }
        let primary = RouterCapabilities.from(service:service ?? "",config:config,localConfig:localConfig)
        var modules = [String]()
        if !primary.lteBands || !primary.nrBands || !primary.dns || !primary.wan
            || !primary.lteCell || !primary.modeCommand || primary.modes.isEmpty
            || (includeRestart && !primary.reboot) {
            // Firmware layouts vary. Read its known entry bundles and explicitly
            // referenced local JS assets only. Do not run JavaScript or probe writes.
            var pending = ["js/main.js","js/home.js","js/app.js"]
            pending += RouterCapabilities.modules(in:(service ?? "") + "\n" + config + "\n" + (localConfig ?? ""))
            var seen:Set<String> = ["js/service.js","js/config/config.js"]
            var pendingIndex = 0
            while pendingIndex < pending.count && seen.count < 10 {
                let path = pending[pendingIndex]; pendingIndex += 1
                guard seen.insert(path).inserted else { continue }
                if let asset = try await load(path) {
                    modules.append(asset)
                    pending += RouterCapabilities.modules(in:asset).filter { !seen.contains($0) }
                }
            }
            if pending[pendingIndex...].contains(where:{ !seen.contains($0) }) { complete = false }
        }
        try Task.checkCancellation()
        guard generation == original, authenticated, targetVerified else { throw RouterError.noSession }
        var result = modules.isEmpty ? primary : RouterCapabilities.from(service:service ?? "",config:config,modules:modules,localConfig:localConfig)
        result.inspected = result.inspected && complete && service != nil
        result.rebootInModule = result.reboot && !primary.reboot
        if let serviceFailure { result.serviceRead = serviceFailure }
        // An incomplete scan must not erase capabilities a previous
        // complete scan proved on this same router; a complete scan
        // replaces them outright.
        result = previousCapabilities.merged(with:result)
        advancedCapabilities = result
        return result
    }
    func setNetworkMode(_ mode: NetworkMode) async throws {
        guard advancedCapabilities.modes.contains(mode) else { throw RouterError.unsupported }
        try await action(["goformId":"SET_BEARER_PREFERENCE","BearerPreference":mode.rawValue])
    }
    func setLTECell(pci:Int, channel:Int, clear:Bool) async throws {
        guard advancedCapabilities.lteCell else { throw RouterError.unsupported }
        guard clear || ((0...503).contains(pci) && (0...262143).contains(channel) && (pci != 0 || channel != 0)) else { throw RouterError.invalidConfiguration }
        try await action(["goformId":"LTE_LOCK_CELL_SET","lte_pci_lock":clear ? "0" : String(pci),"lte_earfcn_lock":clear ? "0" : String(channel)])
    }
    func setNRCell(pci:Int, channel:Int, band:Int, scs:Int, clear:Bool, observed:NRLockTarget? = nil) async throws {
        guard advancedCapabilities.nrCell else { throw RouterError.unsupported }
        guard clear || ((0...1007).contains(pci) && (1...3279165).contains(channel) && RouterProtocol.nrBands.contains(band) && [15,30,60,120,240].contains(scs)) else { throw RouterError.invalidConfiguration }
        let value = clear ? "0,0,0,0" : [pci,channel,band,scs].map { String($0) }.joined(separator:",")
        if let observed {
            guard !clear, observed.matches(pci:pci,channel:channel,band:band) else { throw RouterError.changedNRCell }
        }
        let reply = try await sendAction(["goformId":"NR5G_LOCK_CELL_SET","nr5g_cell_lock":value],observedNR:observed)
        guard reply["result"] == "success" else { throw RouterError.rejected("رفض أو رد غير معروف") }
    }
    func setDNS(_ dns: DNSChoice, shouldContinue: @Sendable () async -> Bool) async throws {
        // Read the current DNS fields first (the IPv6 pair is resent
        // unchanged), recovering a dropped session like every command.
        try await ensureSession()
        guard advancedCapabilities.dns, authenticated, targetVerified else { throw RouterError.unsupported }
        let current = try await read(DNSSetting.fields)
        guard let change = DNSSetting(fields:current,dns:dns) else { throw RouterError.invalidConfiguration }
        guard await shouldContinue() else { throw CancellationError() }
        try await action(change.body)
    }
    func connectWAN(_ connect:Bool) async throws {
        guard advancedCapabilities.wan else { throw RouterError.unsupported }
        // The web UI sends notCallback=true with both WAN commands
        // (n.notCallback=!0 in service.js); mirror that.
        try await action(["goformId":connect ? "CONNECT_NETWORK" : "DISCONNECT_NETWORK","notCallback":"true"])
    }
    func setBridge(_ enabled: Bool) async throws {
        guard advancedCapabilities.bridge else { throw RouterError.unsupported }
        try await action(["goformId":"OPERATION_MODE","opMode":enabled ? "LTE_BRIDGE" : "PPP","ethernet_port_specified":"1"])
    }
    func reboot() async throws {
        var dispatched = false
        do {
            guard advancedCapabilities.reboot else { throw RouterError.unsupported }
            let reply = try await sendAction(["goformId":"REBOOT_DEVICE"]) { dispatched = true }
            switch reply["result"] {
            case "success": return
            case "failure", "0": throw RouterError.rejected("رفض الراوتر إعادة التشغيل")
            default: throw RouterError.invalidResponse
            }
        } catch {
            throw RestartDispatchFailure(dispatched:dispatched,cause:error)
        }
    }

}
