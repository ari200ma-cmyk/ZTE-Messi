#if DEBUG
import SwiftUI

private struct UIToolkitSample: View {
    let usePartialReading: Bool

    private var fixture: [String:String] {
        let lte = ["network_type":"LTE","wan_active_channel":"1300","lte_pci":"1e","lte_rsrp":"-92","lte_snr":"11"]
        if usePartialReading { return lte }
        return lte.merging([
            "network_type":"ENDC","wan_active_band":"B3","nr5g_action_band":"n78",
            "nr5g_action_channel":"640000","nr5g_pci":"1a","Z5g_rsrp":"-97"
        ]) { _, sample in sample }
    }

    private func chart(for cell:MeasuredCell) -> some View {
        let date = Date(timeIntervalSince1970:1_700_000_000)
        let points = [-95.0,-94.0,-92.0].enumerated().map { offset, value in
            MetricSeries.Point(id:date.addingTimeInterval(Double(offset)*2),value:value)
        }
        let series = MetricSeries(points:cell.identified ? points : [])
        return SignalPlot(metric:.rsrp,value:cell.metrics[.rsrp],series:series,color:MessiDesign.lte,nr:false)
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Label("معاينة محلية · بيانات تجريبية",systemImage:MessiDesign.Symbol.signal).font(.headline)
                HStack {
                    BandTile(keyName:"B3",frequency:"1800 MHz",color:MessiDesign.lte,
                             chosen:true,activity:.active,tap:{})
                    BandTile(keyName:"n78",frequency:nil,color:MessiDesign.nr,
                             chosen:false,activity:.unobserved,tap:{})
                }
                ForEach(MeasuredCell.current(fixture).filter(\.active)) { cell in
                    SignalCard(cell:cell)
                    if !cell.nr { chart(for:cell) }
                }
            }.padding(16)
        }.background(MessiDesign.canvas)
            .preferredColorScheme(.dark)
            .environment(\.locale,Locale(identifier:"ar"))
            .environment(\.layoutDirection,.rightToLeft)
    }
}

struct UIToolkitPreviews: PreviewProvider {
    static var previews: some View {
        Group {
            UIToolkitSample(usePartialReading:false)
                .previewDisplayName("عربي RTL · حوامل ورسم")
            UIToolkitSample(usePartialReading:true)
                .dynamicTypeSize(.accessibility2)
                .previewLayout(.fixed(width:320,height:700))
                .previewDisplayName("٣٢٠ نقطة · نص كبير · قراءة جزئية")
        }
    }
}
#endif
