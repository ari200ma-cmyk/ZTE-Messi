import SwiftUI

enum MessiDesign {
    static let canvas = Color(red: 0.045, green: 0.075, blue: 0.105)
    static let panel = Color(red: 0.085, green: 0.135, blue: 0.18)
    static let accent = Color(red: 0.22, green: 0.83, blue: 0.77)
    static let nr = Color(red: 0.72, green: 0.63, blue: 1.0)
    static let lte = Color.green

    static let cardPadding: CGFloat = 16
    static let cardRadius: CGFloat = 22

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
    func surface() -> some View {
        padding(MessiDesign.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MessiDesign.panel, in: RoundedRectangle(cornerRadius: MessiDesign.cardRadius))
    }
}

struct ApplyBandStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    let tint: Color

    func makeBody(configuration:Configuration) -> some View {
        configuration.label
            .foregroundStyle(enabled ? Color.black : Color.white)
            .padding(.horizontal,12)
            .padding(.vertical,4)
            .background(enabled ? tint : MessiDesign.panel,in:RoundedRectangle(cornerRadius:12))
            .opacity(enabled && configuration.isPressed ? 0.8 : 1)
    }
}
