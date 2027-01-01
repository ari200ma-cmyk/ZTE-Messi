import Foundation

enum MessiTab: Int {
    case home = 0, cells = 1, services = 2, settings = 3
}

struct DashboardEvidence {
    let fresh: Bool
    let primary: [MeasuredCell]
    let probe: GameRecord?
    let suggestion: String?

    init(fields:[String:String],records:[GameRecord],connected:Bool,updated:Date?,now:Date = Date()) {
        fresh = connected && (updated.map { (0...10).contains(now.timeIntervalSince($0)) } ?? false)
        guard fresh else {
            primary = []
            probe = nil
            suggestion = nil
            return
        }
        primary = MeasuredCell.current(fields).filter { $0.active && !$0.secondary }
        if let context = GameContext(fields) {
            probe = records.filter { $0.context == context && !$0.samples.isEmpty && (0...3600).contains(now.timeIntervalSince($0.date)) }.max { $0.date < $1.date }
        } else {
            probe = nil
        }
        if let cell = primary.first(where:{ ($0.metrics[.sinr] ?? 0) <= -0.05 }),
           let value = cell.metrics[.sinr] {
            let name = cell.band ?? (cell.nr ? "5G" : "4G")
            let measured = technicalNumber(value)
            suggestion = "في \(name)، قراءة نسبة الإشارة إلى التداخل هي \u{2066}\(measured) dB\u{2069}. جرّب مقارنة موضعين من شاشة التوجيه."
        } else {
            suggestion = nil
        }
    }
}

/// Radio measurements retain the sign before the digits when embedded in Arabic.
func technicalNumber(_ value:Double) -> String {
    value.formatted(.number.locale(Locale(identifier:"en_US_POSIX")).precision(.fractionLength(0...1)))
        .replacingOccurrences(of:"-",with:"−")
}
