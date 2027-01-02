import SwiftUI

/// Arabic spoken names shared by every signal tile, picker, and
/// gauge, so VoiceOver never has to guess at a Latin abbreviation.
extension SignalMetric {
    var spokenName: String {
        switch self {
        case .rsrp: return "الإشارة RSRP"
        case .rsrq: return "الجودة RSRQ"
        case .sinr: return "نسبة الإشارة SINR"
        case .rssi: return "الاستقبال RSSI"
        }
    }
    var spokenUnit: String { unit == "dBm" ? "ديسيبل ميلي واط" : "ديسيبل" }
}

/// Isolate a Latin or numeric run inside Arabic text so bidi
/// reordering cannot move it away from the words it belongs to.
func messiBidiIsolate(_ text: String) -> String {
    "\u{2066}" + text + "\u{2069}"
}

/// Re-announce a refusal that is identical to the one already
/// shown: `announceChanges`/`onChange` never fire when the text
/// does not change, so a repeated tap was silent. Call before
/// assigning; a changed text is announced by `announceChanges`.
@MainActor func messiAnnounceRepeat(current: String, new: String) {
    guard !new.isEmpty, current == new else { return }
    UIAccessibility.post(notification: .announcement, argument: new)
}

/// Apply an identifier only when one was supplied; an empty
/// identifier would be duplicated on every unidentified row.
/// An explicit modifier keeps the conditional out of the call
/// site's expression, which the type checker was timing out on.
struct MessiIdentifierModifier: ViewModifier {
    let identifier: String?
    @ViewBuilder func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

extension View {
    func messiAccessibilityIdentifier(_ identifier: String?)
        -> ModifiedContent<Self, MessiIdentifierModifier> {
        modifier(MessiIdentifierModifier(identifier: identifier))
    }
}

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
    /// Card outline, clearly visible on the dark canvas; decorative
    /// only, never the sole carrier of meaning.
    static let cardBorder = Color.white.opacity(0.24)
    /// Deep green-to-teal gradient for the floating bar's selected
    /// item, dark enough for white text (the bright accent is not).
    static let selectedDeep = Color(red: 0.13, green: 0.52, blue: 0.3)
    static let selectedTeal = Color(red: 0.08, green: 0.42, blue: 0.52)
    static var selectedGradient: LinearGradient {
        LinearGradient(colors: [selectedDeep, selectedTeal],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    enum Symbol {
        static let home = "house"
        static let cells = "dot.radiowaves.left.and.right"
        static let settings = "gearshape"
        static let bands = "slider.horizontal.3"
        static let signal = "waveform.path.ecg"
        static let router = "wifi.router"
        static let antenna = "antenna.radiowaves.left.and.right"
    }
}

extension View {
    /// Announce a transient message to VoiceOver when it appears:
    /// a notice Text inserted beside the tapped control is never
    /// spoken on its own, so refusal reasons were visual-only.
    func announceChanges(of value:String)
        -> ModifiedContent<Self, MessiAnnounceModifier> {
        modifier(MessiAnnounceModifier(value: value))
    }
    /// Standard dashboard card: padded panel with a hairline outline.
    func surface() -> ModifiedContent<Self, MessiSurfaceModifier> {
        modifier(MessiSurfaceModifier(stroke: MessiDesign.cardBorder, lineWidth: 1))
    }

    /// Card variant whose outline carries the section color, matching
    /// the approved mockups where each service group has its own tint.
    func surface(tint: Color) -> ModifiedContent<Self, MessiSurfaceModifier> {
        modifier(MessiSurfaceModifier(stroke: tint.opacity(0.65), lineWidth: 1.2))
    }
}

/// Explicit modifiers: the card/announce chains are type-checked
/// once against `Content`, not re-solved inside every screen body
/// they wrap (build #62 type-check timeouts).
struct MessiAnnounceModifier: ViewModifier {
    let value: String
    func body(content: Content) -> some View {
        content.onChange(of: value) { text in
            guard !text.isEmpty else { return }
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }
}

struct MessiSurfaceModifier: ViewModifier {
    let stroke: Color
    let lineWidth: CGFloat
    func body(content: Content) -> some View {
        content
            .padding(MessiDesign.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MessiDesign.panel, in: RoundedRectangle(cornerRadius: MessiDesign.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: MessiDesign.cardRadius)
                    .stroke(stroke, lineWidth: lineWidth)
            )
    }
}

/// Section heading with a tinted icon chip, used across the dashboard,
/// cells, services, and settings screens for one consistent hierarchy.
struct MessiSectionHeader: View {
    let title: String
    let icon: String
    var tint: Color = MessiDesign.accent

    private var iconChip: some View {
        Image(systemName: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 34, height: 34)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }
    var body: some View {
        HStack(spacing: 10) {
            iconChip
            Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }.accessibilityElement(children: .contain)
    }
}

/// Small state pill, e.g. «متصل الآن» beside the router name.
struct MessiStatusPill: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let text: String
    var tint: Color = MessiDesign.accent
    /// Spoken description with context when the visible text is a
    /// lone short word such as «نشط» or «مباشر».
    var spoken: String? = nil

    private var label: String { spoken ?? text }
    private var fixedHorizontal: Bool { typeSize < .xxLarge }
    private var fixedVertical: Bool { typeSize >= .xxLarge }
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7).accessibilityHidden(true)
            // From .xxLarge up a horizontally fixed pill can
            // overflow its row; let the text wrap there instead
            // of only at accessibility sizes.
            Text(text).font(.caption.weight(.semibold))
                .fixedSize(horizontal: fixedHorizontal,
                           vertical: fixedVertical)
                .accessibilityLabel(label)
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

    private var fillStyle: AnyShapeStyle {
        if enabled {
            return AnyShapeStyle(LinearGradient(colors: [tint, MessiDesign.accent],
                                                startPoint: .leading, endPoint: .trailing))
        }
        return AnyShapeStyle(MessiDesign.panel)
    }
    private var foreground: Color { enabled ? Color.black : Color.white }
    private var stroke: Color { enabled ? Color.clear : MessiDesign.cardBorder }
    func makeBody(configuration: Configuration) -> some View {
        let opacity: CGFloat = enabled && configuration.isPressed ? 0.8 : 1
        return configuration.label
            .foregroundStyle(foreground)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 16).fill(fillStyle))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(stroke, lineWidth: 1)
            )
            .opacity(opacity)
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
    func glowCard(tint: Color = MessiDesign.accent)
        -> ModifiedContent<Self, MessiGlowCardModifier> {
        modifier(MessiGlowCardModifier(tint: tint))
    }
}

struct MessiGlowCardModifier: ViewModifier {
    let tint: Color
    func body(content: Content) -> some View {
        content
            .padding(MessiDesign.cardPadding)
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
    var subtitle: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return version.isEmpty ? "\u{2066}ZTE MC801A\u{2069}"
            : "\u{2066}ZTE MC801A\u{2069} • الإصدار " + messiBidiIsolate(version)
    }
    private var antennaMark: some View {
        let gradient: LinearGradient = LinearGradient(
            colors: [MessiDesign.accent, MessiDesign.nr],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        return Image(systemName: MessiDesign.Symbol.antenna)
            .font(.title2.weight(.semibold)).foregroundStyle(MessiDesign.accent)
            .frame(width: 52, height: 52)
            .background(MessiDesign.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15)
                .stroke(gradient, lineWidth: 1.4))
            .accessibilityHidden(true)
    }
    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
        }
    }
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // Leading in RTL is the physical right, matching the
            // approved mockups: antenna mark first, then the title.
            antennaMark
            heading
            Spacer(minLength: 0)
        }.accessibilityElement(children: .contain)
    }
}

/// Circular signal gauge from the mockups: ring, value, unit, verdict.
struct MessiGauge: View {
    let metric: SignalMetric
    let value: Double?
    /// The ring color is fixed per metric as in the mockups
    /// (RSRP/RSRQ green, SINR/RSSI sky) so a metric reads the same
    /// on every carrier.
    var size: CGFloat = 96
    /// Carrier context prepended to the spoken label, and an
    /// identifier for the simplified dashboard gauges.
    var context: String? = nil
    var identifier: String? = nil
    @ScaledMetric(relativeTo: .title3) private var scaledSize: CGFloat = 96
    private var gaugeSize: CGFloat { scaledSize * size / 96 }
    private var fixedTint: Color {
        switch metric {
        case .rsrp, .rsrq: return MessiDesign.lte
        case .sinr, .rssi: return MessiDesign.nr
        }
    }
    private var fraction: Double {
        guard let value else { return 0 }
        let lo: Double, hi: Double
        switch metric {
        case .rsrp: lo = -125; hi = -75
        case .sinr: lo = -5; hi = 25
        case .rsrq: lo = -20; hi = -5
        case .rssi: lo = -110; hi = -50
        }
        return min(1, max(0, (value - lo) / (hi - lo)))
    }
    private var verdict: String {
        guard value != nil else { return "غير متاح" }
        if fraction > 0.66 { return "ممتاز" }
        if fraction > 0.4 { return "جيد" }
        if fraction > 0.2 { return "متوسط" }
        return "ضعيف"
    }
    private var verdictColor: Color {
        if value == nil { return Color.secondary }
        return fraction <= 0.2 ? MessiDesign.warning : fixedTint
    }
    private var spokenLabel: String {
        context.map { $0 + "، " + metric.spokenName } ?? metric.spokenName
    }
    private var spokenValue: String {
        guard let value else { return "غير متاح" }
        let amount: String = messiBidiIsolate(technicalNumber(value))
        return "\(amount) \(metric.spokenUnit)، \(verdict)"
    }
    private var trimFraction: CGFloat {
        CGFloat(0.75 * (value == nil ? 0 : max(0.02, fraction)))
    }
    private var valueText: String { value.map(technicalNumber) ?? "—" }
    private var ring: some View {
        let style: StrokeStyle = StrokeStyle(lineWidth: 7, lineCap: .round)
        return ZStack {
            Circle().trim(from: 0, to: 0.75)
                .stroke(Color.white.opacity(0.14), style: style)
                .rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: trimFraction)
                .stroke(fixedTint, style: style)
                .rotationEffect(.degrees(135))
            VStack(spacing: 1) {
                Text(metric.rawValue).font(.caption2.bold()).foregroundStyle(.secondary)
                Text(valueText)
                    .font(.system(.title3, design: .rounded).bold())
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(metric.unit).font(.caption2).foregroundStyle(.secondary)
            }.environment(\.layoutDirection, .leftToRight)
        }.frame(width: gaugeSize, height: gaugeSize)
    }
    private var verdictBadge: some View {
        Text(verdict).font(.caption2.weight(.semibold))
            .foregroundStyle(verdictColor)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(MessiDesign.panel, in: Capsule())
            .overlay(Capsule().stroke(fixedTint.opacity(0.65), lineWidth: 1))
            .offset(y: 10)
    }
    var body: some View {
        // One group of four gauges inside the quality card: no tile
        // per gauge. The arc sweeps 270 degrees with the gap at the
        // bottom, and the verdict badge overlaps the ring's foot.
        ZStack(alignment: .bottom) {
            ring
            verdictBadge
        }.frame(maxWidth: .infinity)
            .padding(.top, 6).padding(.bottom, 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
            .accessibilityValue(spokenValue)
            .messiAccessibilityIdentifier(identifier)
    }
}

/// Band chip as in the mockups: filled tint when chosen.
struct MessiBandChip: View {
    let name: String
    let tint: Color
    let chosen: Bool
    let active: Bool
    var configured = false
    var unverified = false
    let tap: () -> Void
    private var strokeColor: Color {
        if chosen { return Color.white.opacity(0.75) }
        return tint.opacity(active ? 0.9 : 0.55)
    }
    private var strokeWidth: CGFloat { active ? 1.6 : 1.2 }
    private var spokenLabel: String {
        var label: String = "تردد " + name
        if configured { label += "، مطبّق" }
        if active { label += "، نشط" }
        if unverified { label += "، دعم الفيرموير غير مؤكد" }
        return label
    }
    private var fillStyle: AnyShapeStyle {
        if chosen {
            return AnyShapeStyle(LinearGradient(colors: [tint, tint.opacity(0.72)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing))
        }
        return AnyShapeStyle(MessiDesign.tile)
    }
    private var foreground: Color { chosen ? Color.black : Color.white }
    private var markerColor: Color { chosen ? Color.black.opacity(0.55) : tint }
    private var traits: AccessibilityTraits { chosen ? .isSelected : [] }
    var body: some View {
        Button(action: tap) {
            HStack(spacing: 3) {
                Text(name).font(.subheadline.bold().monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
                if unverified { Text("؟").font(.caption.bold()).accessibilityHidden(true) }
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 13).fill(fillStyle))
            .overlay(RoundedRectangle(cornerRadius: 13)
                .stroke(strokeColor, lineWidth: strokeWidth))
            // Active marker: a dot in the chip's top corner, as in
            // the mockups, instead of widening the label. The
            // configured mask gets a bottom bar instead, so the
            // applied mask is visible without seeding the draft as
            // if the user had chosen it.
            .overlay(alignment: .topTrailing) {
                if active {
                    Circle().fill(markerColor)
                        .frame(width: 6, height: 6)
                        .padding(5)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                if configured {
                    Capsule().fill(markerColor)
                        .frame(width: 18, height: 3)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 13))
        }.buttonStyle(.plain)
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityLabel(spokenLabel)
            .accessibilityAddTraits(traits)
    }
}

extension View {
    /// presentationBackground arrived in iOS 16.4 and the target is
    /// iOS 16.0: clear the sheet background where available and keep
    /// the system background on 16.0-16.3 instead of failing to build.
    @ViewBuilder func clearPresentationBackground() -> some View {
        if #available(iOS 16.4, *) {
            presentationBackground(.clear)
        } else {
            self
        }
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
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    private var headerIcon: some View {
        Image(systemName: "checkmark.square")
            .font(.largeTitle).foregroundStyle(MessiDesign.accent)
            .frame(width: 84, height: 84)
            .background(MessiDesign.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22)
                .stroke(MessiDesign.accent.opacity(0.7), lineWidth: 1.4))
            .accessibilityHidden(true)
    }
    private var heading: some View {
        VStack(spacing: 6) {
            Text("تأكيد التطبيق").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("سيتم تطبيق قفل الترددات التالي:")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center)
        }
    }
    private var noteText: some View {
        Text(note).font(.footnote).foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("confirm-note")
    }
    private var actionButtons: some View {
        HStack(spacing: 12) {
            Button {
                dismiss(); confirm()
            } label: {
                Label("تأكيد وتطبيق", systemImage: "checkmark.circle")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
            }.buttonStyle(ApplyBandStyle(tint: MessiDesign.accent))
                .accessibilityIdentifier("confirm-apply-bands")
            Button { dismiss() } label: {
                Text("إلغاء").font(.headline)
                    .frame(minWidth: 96, minHeight: 52)
                    .contentShape(RoundedRectangle(cornerRadius: 16))
            }
                .background(MessiDesign.tile, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .stroke(MessiDesign.cardBorder, lineWidth: 1.2))
                .accessibilityIdentifier("cancel-apply-bands")
        }
    }
    private var card: some View {
        VStack(spacing: 18) {
            headerIcon
            heading
            if both || !draft.isNR { bandRow(nr: false) }
            if both || draft.isNR { bandRow(nr: true) }
            noteText
            actionButtons
        }.padding(24)
            .frame(maxWidth: .infinity)
            .background(MessiDesign.panel, in: RoundedRectangle(cornerRadius: 28))
            .overlay(RoundedRectangle(cornerRadius: 28)
                .stroke(MessiDesign.accent.opacity(0.55), lineWidth: 1.2))
            .padding(.horizontal, 16)
            .padding(.vertical, 24)
    }
    var body: some View {
        // Centered card over a dimmed backdrop, as in the mockup,
        // instead of a full-width sheet surface.
        let detents: Set<PresentationDetent> = [.medium, .large]
        return ScrollView {
            card
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.45))
        .environment(\.layoutDirection, .rightToLeft)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .clearPresentationBackground()
    }
    private func chipLabel(_ band:Int,nr:Bool) -> String {
        let prefix: String = nr ? "n" : "B"
        let mark: String = nr && RouterProtocol.unverifiedNRBands.contains(band) ? " ؟" : ""
        return prefix + String(band) + mark
    }
    private func bandRowHeader(nr: Bool, tint: Color) -> some View {
        let generation: String = nr ? "5G" : "4G"
        return HStack {
            Text(generation).font(.caption.bold().monospacedDigit()).foregroundStyle(.black)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(tint, in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            Text("ترددات " + generation).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
    }
    @ViewBuilder private func bandRowContent(nr: Bool, tint: Color) -> some View {
        let choice = nr ? draft.nr : draft.lte
        let generation: String = nr ? "5G" : "4G"
        // Fixed-size chips in a fixed column count, ascending, so the
        // confirmation reads exactly like the selection grid.
        let columns: [GridItem] = Array(
            repeating: GridItem(.flexible(minimum: 64), spacing: 8),
            count: typeSize.isAccessibilitySize ? 2 : 4)
        if choice.automatic {
            Text("تلقائي").font(.headline).foregroundStyle(tint)
                .accessibilityLabel("ترددات " + generation + ": تلقائي")
                .accessibilityIdentifier(nr ? "confirm-nr-automatic" : "confirm-lte-automatic")
        } else if choice.values.isEmpty {
            Text("دون تغيير").font(.subheadline).foregroundStyle(.secondary)
                .accessibilityLabel("ترددات " + generation + ": دون تغيير")
                .accessibilityIdentifier(nr ? "confirm-nr-unchanged" : "confirm-lte-unchanged")
        } else {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(choice.values.sorted(), id: \.self) { band in
                    ConfirmBandChip(band: band, nr: nr, tint: tint,
                                    label: chipLabel(band, nr: nr))
                }
            }
        }
    }
    private func bandRow(nr: Bool) -> some View {
        let tint: Color = nr ? MessiDesign.nr : MessiDesign.lte
        return VStack(alignment: .leading, spacing: 8) {
            bandRowHeader(nr: nr, tint: tint)
            bandRowContent(nr: nr, tint: tint)
        }.accessibilityElement(children: .contain)
            .accessibilityIdentifier(nr ? "confirm-nr-bands" : "confirm-lte-bands")
    }
}

/// One staged band in the confirmation grid. A separate view so
/// its label/identifier strings are solved outside the grid's
/// ForEach closure (build #62 timeout at this chip).
private struct ConfirmBandChip: View {
    let band: Int
    let nr: Bool
    let tint: Color
    let label: String
    private var spokenLabel: String {
        let generation: String = nr ? "5G " : "4G "
        let prefix: String = nr ? "n" : "B"
        let warning: String = nr && RouterProtocol.unverifiedNRBands.contains(band)
            ? "، دعم فيرموير غير مؤكد" : ""
        return "تردد \(generation)\(prefix)\(band)\(warning)"
    }
    private var chipIdentifier: String {
        let prefix: String = nr ? "n" : "B"
        return "confirm-band-\(prefix)\(band)"
    }
    private var gradient: LinearGradient {
        LinearGradient(colors: [tint, tint.opacity(0.72)],
                       startPoint: .topLeading,
                       endPoint: .bottomTrailing)
    }
    var body: some View {
        Text(label)
            .font(.headline.monospacedDigit()).foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(gradient, in: RoundedRectangle(cornerRadius: 13))
            // No corner dot here: on the selection
            // grid that dot means the carrier is
            // active now, and a staged choice is
            // not active until it is applied.
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityLabel(spokenLabel)
            .accessibilityIdentifier(chipIdentifier)
    }
}
