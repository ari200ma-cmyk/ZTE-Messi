import SwiftUI

/// Design tokens for the 0.8.8 dashboard redesign.
///
/// Visual layer only: no router state, command, or session logic lives
/// here. Colors are fixed sRGB values so `Tests/verify_ui_toolkit.py`
/// can prove the contrast of every text/background pair it checks.
enum MessiDesign {
    /// Near-black blue page background.
    static let canvas = Color(red: 0.02, green: 0.035, blue: 0.05)
    /// Raised card background, one step lighter than the canvas.
    static let panel = Color(red: 0.05, green: 0.09, blue: 0.12)
    /// Sage green for healthy state, primary actions, and selection.
    static let accent = Color(red: 0.45, green: 0.85, blue: 0.55)
    /// Muted sky for 5G/NR, distinct from the 4G green at a glance.
    static let nr = Color(red: 0.35, green: 0.8, blue: 0.95)
    /// Green for 4G/LTE.
    static let lte = Color(red: 0.4, green: 0.9, blue: 0.45)
    /// Amber for warnings that need attention but are not failures.
    static let warning = Color(red: 1.0, green: 0.72, blue: 0.3)
    /// Red reserved for destructive actions such as restart.
    static let danger = Color(red: 1.0, green: 0.45, blue: 0.45)

    static let cardPadding: CGFloat = 16
    static let cardRadius: CGFloat = 22
    /// Hairline card outline; decorative only, never carries meaning.
    static let cardBorder = Color.white.opacity(0.09)

    enum Symbol {
        static let home = "house"
        static let cells = "dot.radiowaves.left.and.right"
        static let settings = "gearshape"
        static let bands = "slider.horizontal.3"
        static let signal = "waveform.path.ecg"
        static let router = "wifi.router"
        static let advanced = "chart.xyaxis.line"
        static let antenna = "antenna.radiowaves.left.and.right"
    }
}

extension View {
    /// Standard dashboard card: padded panel with a hairline outline.
    func surface() -> some View {
        padding(MessiDesign.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MessiDesign.panel, in: RoundedRectangle(cornerRadius: MessiDesign.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: MessiDesign.cardRadius)
                    .stroke(MessiDesign.cardBorder, lineWidth: 1)
            )
    }

    /// Card variant whose outline carries the section color, matching
    /// the approved mockups where each service group has its own tint.
    func surface(tint: Color) -> some View {
        padding(MessiDesign.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MessiDesign.panel, in: RoundedRectangle(cornerRadius: MessiDesign.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: MessiDesign.cardRadius)
                    .stroke(tint.opacity(0.45), lineWidth: 1)
            )
    }
}

/// Section heading with a tinted icon chip, used across the dashboard,
/// cells, services, and settings screens for one consistent hierarchy.
struct MessiSectionHeader: View {
    let title: String
    let icon: String
    var tint: Color = MessiDesign.accent

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
    }
}

/// Small state pill, e.g. «متصل الآن» beside the router name.
struct MessiStatusPill: View {
    let text: String
    var tint: Color = MessiDesign.accent

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(text).font(.caption.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(tint.opacity(0.14), in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.4), lineWidth: 1))
    }
}

struct ApplyBandStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(enabled ? Color.black : Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(enabled ? tint : MessiDesign.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(enabled ? Color.clear : MessiDesign.cardBorder, lineWidth: 1)
            )
            .opacity(enabled && configuration.isPressed ? 0.8 : 1)
    }
}

extension MessiDesign {
    /// Service-group tints from the approved mockups. Text on these is
    /// always white or the tint itself on the dark panel.
    static let violet = Color(red: 0.72, green: 0.55, blue: 1.0)
    static let orange = Color(red: 1.0, green: 0.62, blue: 0.3)
    static let pink = Color(red: 1.0, green: 0.5, blue: 0.72)
    static let blue = Color(red: 0.45, green: 0.68, blue: 1.0)
    /// Raised inner tile inside a glowing card.
    static let tile = Color(red: 0.035, green: 0.07, blue: 0.1)
}

extension View {
    /// Approved-mockup card: gradient panel, tinted glowing outline.
    func glowCard(tint: Color = MessiDesign.accent) -> some View {
        padding(MessiDesign.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(colors: [tint.opacity(0.13), MessiDesign.panel, MessiDesign.tile],
                               startPoint: .topTrailing, endPoint: .bottomLeading),
                in: RoundedRectangle(cornerRadius: MessiDesign.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: MessiDesign.cardRadius)
                .stroke(tint.opacity(0.55), lineWidth: 1.2))
            .shadow(color: tint.opacity(0.22), radius: 14, x: 0, y: 0)
    }
}

/// Screen header from the mockups: title, «ZTE MC801A • الإصدار» and
/// the antenna mark in a glowing rounded square.
struct MessiScreenHeader: View {
    let title: String
    var subtitle: String = "ZTE MC801A • الإصدار " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
            }
            Spacer(minLength: 0)
            Image(systemName: MessiDesign.Symbol.antenna)
                .font(.title2.weight(.semibold)).foregroundStyle(MessiDesign.accent)
                .frame(width: 52, height: 52)
                .background(MessiDesign.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 15))
                .overlay(RoundedRectangle(cornerRadius: 15).stroke(MessiDesign.nr.opacity(0.6), lineWidth: 1.2))
                .accessibilityHidden(true)
        }
    }
}

/// Circular signal gauge from the mockups: ring, value, unit, verdict.
struct MessiGauge: View {
    let metric: SignalMetric
    let value: Double?
    let tint: Color
    private var fraction: Double {
        guard let value else { return 0 }
        let range = metric.range
        let lo: Double, hi: Double
        switch metric {
        case .rsrp: lo = -125; hi = -75
        case .sinr: lo = -5; hi = 25
        case .rsrq: lo = -20; hi = -5
        case .rssi: lo = -110; hi = -50
        }
        _ = range
        return min(1, max(0, (value - lo) / (hi - lo)))
    }
    private var verdict: String {
        guard value != nil else { return "غير متاح" }
        return fraction > 0.66 ? "ممتاز" : fraction > 0.4 ? "جيد" : fraction > 0.2 ? "متوسط" : "ضعيف"
    }
    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.1), lineWidth: 7)
                Circle().trim(from: 0, to: max(0.02, fraction))
                    .stroke(tint, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: tint.opacity(0.6), radius: 6)
                VStack(spacing: 1) {
                    Text(metric.rawValue).font(.caption2.bold()).foregroundStyle(.secondary)
                    Text(value.map(technicalNumber) ?? "—")
                        .font(.system(.title3, design: .rounded).bold()).lineLimit(1).minimumScaleFactor(0.6)
                    Text(metric.unit).font(.caption2).foregroundStyle(.secondary)
                }.environment(\.layoutDirection, .leftToRight)
            }.frame(width: 92, height: 92)
            Text(verdict).font(.caption2.weight(.semibold)).foregroundStyle(tint)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .background(tint.opacity(0.14), in: Capsule())
        }.frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(MessiDesign.tile, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(tint.opacity(0.3), lineWidth: 1))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(metric.rawValue)
            .accessibilityValue(value.map { technicalNumber($0) + " " + metric.unit + "، " + verdict } ?? "غير متاح")
    }
}

/// Band chip as in the mockups: filled tint when chosen.
struct MessiBandChip: View {
    let name: String
    let tint: Color
    let chosen: Bool
    let active: Bool
    var unverified = false
    let tap: () -> Void
    var body: some View {
        Button(action: tap) {
            HStack(spacing: 4) {
                Text(name).font(.subheadline.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                if unverified { Text("؟").font(.caption.bold()).accessibilityHidden(true) }
                if active { Circle().fill(chosen ? Color.black.opacity(0.55) : tint).frame(width: 6, height: 6) }
            }
            .foregroundStyle(chosen ? Color.black : Color.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(chosen ? tint : MessiDesign.tile, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13)
                .stroke(chosen ? Color.white.opacity(0.7) : tint.opacity(active ? 0.75 : 0.3),
                        lineWidth: active ? 1.6 : 1))
            .shadow(color: chosen ? tint.opacity(0.45) : .clear, radius: 8)
        }.buttonStyle(.plain)
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityLabel(name + (active ? "، نشط" : "") + (unverified ? "، دعم الفيرموير غير مؤكد" : ""))
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Confirmation sheet matching the approved mockup: selected 4G and 5G
/// bands as chips, «تأكيد وتطبيق» and «إلغاء». Presentation only; the
/// caller owns the proven apply path.
struct BandConfirmSheet: View {
    let draft: BandDraft
    let both: Bool
    let note: String
    let confirm: () -> Void
    let cancel: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.square")
                .font(.system(size: 44)).foregroundStyle(MessiDesign.accent)
                .frame(width: 84, height: 84)
                .background(MessiDesign.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(MessiDesign.accent.opacity(0.6), lineWidth: 1.4))
                .shadow(color: MessiDesign.accent.opacity(0.35), radius: 14)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("تأكيد التطبيق").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text("سيتم تطبيق قفل الترددات التالي:").foregroundStyle(.secondary)
            }
            if both || !draft.isNR { bandRow(nr: false) }
            if both || draft.isNR { bandRow(nr: true) }
            Text(note).font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button {
                    dismiss(); confirm()
                } label: {
                    Label("تأكيد وتطبيق", systemImage: "checkmark.circle")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                }.buttonStyle(ApplyBandStyle(tint: MessiDesign.accent))
                    .accessibilityIdentifier("confirm-apply-bands")
                Button("إلغاء") { dismiss(); cancel() }
                    .font(.headline).frame(minWidth: 96, minHeight: 52)
                    .background(MessiDesign.tile, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(MessiDesign.cardBorder, lineWidth: 1))
                    .accessibilityIdentifier("cancel-apply-bands")
            }
        }.padding(24)
        }
            .frame(maxWidth: .infinity)
            .background(MessiDesign.panel)
            .environment(\.layoutDirection, .rightToLeft)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
    }
    private func bandRow(nr: Bool) -> some View {
        let choice = nr ? draft.nr : draft.lte
        let tint = nr ? MessiDesign.nr : MessiDesign.lte
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(nr ? "5G" : "4G").font(.caption.bold().monospacedDigit()).foregroundStyle(.black)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(tint, in: RoundedRectangle(cornerRadius: 7))
                Text("ترددات " + (nr ? "5G" : "4G")).font(.subheadline.weight(.semibold))
                Spacer()
            }
            if choice.automatic {
                Text("تلقائي").font(.headline).foregroundStyle(tint)
            } else if choice.values.isEmpty {
                Text("دون تغيير").font(.subheadline).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 8)], spacing: 8) {
                    ForEach(choice.values.sorted(), id: \.self) { band in
                        Text((nr ? "n" : "B") + String(band) + (nr && RouterProtocol.unverifiedNRBands.contains(band) ? " ؟" : ""))
                            .font(.headline.monospacedDigit()).foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(tint, in: RoundedRectangle(cornerRadius: 13))
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
            }
        }.accessibilityElement(children: .contain)
            .accessibilityIdentifier(nr ? "confirm-nr-bands" : "confirm-lte-bands")
    }
}
