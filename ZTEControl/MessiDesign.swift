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
