import SwiftUI
import Charts

private func reading(_ value:Double?) -> String {
    value.map(technicalNumber) ?? "—"
}

/// Spoken carrier context shared by headers, tiles, and plots so a
/// lone metric never floats without the carrier it belongs to.
private func carrierContext(_ cell:MeasuredCell) -> String {
    let generation: String = cell.nr ? "5G" : "4G"
    let role: String = cell.secondary ? "ثانوي" : "رئيسي"
    let activity: String = cell.active ? "نشط" : "لم يتأكد نشاطه"
    let band: String = cell.band ?? "غير معروف"
    var parts: [String] = ["حامل \(generation) \(role) \(activity)",
        "التردد \(band)"]
    if let pci = cell.pci { parts.append("PCI \(pci)") }
    if let channel = cell.channel {
        let kind: String = cell.nr ? "ARFCN" : "EARFCN"
        parts.append("القناة \(kind) \(channel)")
    }
    return parts.joined(separator:"، ")
}
private func carrierKey(_ cell:MeasuredCell) -> String {
    let generation: String = cell.nr ? "5G" : "4G"
    let band: String = cell.band ?? "unknown"
    let channel: String = cell.channel.map(String.init) ?? "unknown"
    let pci: String = cell.pci.map(String.init) ?? "unknown"
    let suffix: String = cell.secondary ? "-secondary" : ""
    return "\(generation)-\(band)-\(channel)-\(pci)\(suffix)"
}
/// Arabic cell-count grammar: خلية واحدة / خليتان / خلايا / خلية.
private func cellCountText(_ count:Int) -> String {
    switch count {
    case 0: return "لا خلايا"
    case 1: return "خلية واحدة"
    case 2: return "خليتان"
    case 3...10: return "\(count) خلايا"
    default: return "\(count) خلية"
    }
}

struct DiagnosticReportView: View {
    @ObservedObject var store: RouterStore
    private var connectionLabel: String {
        if store.connected == nil { return "غير متصل بالراوتر" }
        if let reason = store.readOnlyReason { return reason }
        if store.lastUpdate == nil { return "بانتظار قراءة موثوقة" }
        return store.readingFresh ? "متصل" : "قراءة سابقة"
    }

    private func lastReliableRow(_ date:Date) -> some View {
        let spoken: String = "آخر قراءة موثوقة، " +
            FixtureClock.display(date).formatted(date:.omitted,time:.shortened)
        return LabeledContent("آخر قراءة موثوقة") {
            Text(FixtureClock.display(date),style:.time).monospacedDigit()
        }.font(.footnote)
            .accessibilityElement(children:.combine)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier("diagnostic-last-reliable")
    }
    private func latestEventText(_ event:DiagnosticReport.Event) -> some View {
        let title: String = event.operation.rawValue + " · " + event.state.rawValue
        let spoken: String = "أحدث حدث تشخيصي: " + event.operation.rawValue +
            "، " + event.state.rawValue
        return Text(title)
            .font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal:false,vertical:true)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier("diagnostic-latest-event")
    }
    private func eventRow(_ item:DiagnosticReport.Event) -> some View {
        let spoken: String = item.operation.rawValue + "، " + item.state.rawValue +
            "، " + FixtureClock.display(item.time).formatted(date:.omitted,time:.shortened)
        return LabeledContent(item.operation.rawValue) {
            VStack(alignment:.trailing,spacing:2) {
                Text(item.state.rawValue)
                Text(FixtureClock.display(item.time),style:.time).monospacedDigit().foregroundStyle(.secondary)
            }
        }.font(.footnote).padding(.vertical,5)
            .accessibilityElement(children:.combine)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier("diagnostic-event-" + item.id.uuidString)
    }
    private var historyDisclosure: some View {
        DisclosureGroup {
            ForEach(store.diagnosticReport.events) { item in
                eventRow(item)
            }
            ShareLink(item:store.diagnosticReport.summary) {
                Label("مشاركة تقرير منقّح",systemImage:"square.and.arrow.up")
                    .frame(minHeight:44).contentShape(Rectangle())
            }.accessibilityIdentifier("share-diagnostic-report")
            Text("يتضمن التقرير نوع العملية والوقت والنتيجة فقط.").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityIdentifier("diagnostic-share-note")
        } label: {
            Text("السجل المختصر").frame(minHeight:44).contentShape(Rectangle())
        }.font(.subheadline).accessibilityIdentifier("diagnostic-history-disclosure")
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            MessiSectionHeader(title:"حالة الاتصال والقراءة",icon:"stethoscope",tint:MessiDesign.accent)
            Label(connectionLabel,systemImage:"wifi")
                .font(.subheadline)
                .accessibilityIdentifier("diagnostic-connection")
            if let date = store.lastReliableRead {
                lastReliableRow(date)
            }
            if let event = store.diagnosticReport.events.first {
                latestEventText(event)
                historyDisclosure
            }
        }.surface(tint:MessiDesign.accent)
    }
}

struct HomeActions: View {
    @ObservedObject var store: RouterStore
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Three fixed tiles: eager stack, never lazy, so
        // band-speed exists before any scrolling (build #56).
        return Group {
          if typeSize.isAccessibilitySize {
            VStack(spacing:6) { tiles }
          } else {
            HStack(spacing:6) { tiles }
          }
        }.buttonStyle(.plain)
    }
    @ViewBuilder private var tiles: some View {
            Button { store.tab = MessiTab.settings.rawValue } label: { tile("الجهاز","info.circle") }
                .accessibilityLabel("معلومات الجهاز").accessibilityIdentifier("band-device")
            NavigationLink { GamingCenterView(store:store,initialSection:.speed) } label: { tile("السرعة","speedometer") }
                .accessibilityLabel("السرعة والألعاب").accessibilityIdentifier("band-speed")
            NavigationLink { AimingView(store:store) } label: { tile("التوجيه",MessiDesign.Symbol.antenna) }
                .accessibilityLabel("توجيه الأنتينا").accessibilityIdentifier("band-aim")
    }

    private func tile(_ text:String,_ icon:String) -> some View {
        ViewThatFits(in:.horizontal) {
            Label(text,systemImage:icon).fixedSize()
            Text(text).fixedSize(horizontal:false,vertical:true)
        }.font(.subheadline.weight(.medium)).foregroundStyle(MessiDesign.accent)
            .frame(maxWidth:.infinity,minHeight:44).padding(.horizontal,4)
            .contentShape(RoundedRectangle(cornerRadius:10))
            .background(MessiDesign.panel,in:RoundedRectangle(cornerRadius:10))
    }
}

/// The one gaming center: live traffic plus the shared hub.
struct GamingCenterView: View {
    @ObservedObject var store:RouterStore
    var initialSection:GamingHubView.Section = .ping
    var body: some View {
        ScrollView {
            VStack(spacing:14) {
                TrafficCard(meter:store.traffic,fresh:store.readingFresh,measuring:store.gamingBusy || store.probing,titleIdentifier:"gaming-traffic-title",lockedIdentifier:"gaming-traffic-fast-locked",resetIdentifier:"gaming-traffic-reset",fastIdentifier:"gaming-traffic-fast",reset:store.resetPeaks)
                GamingHubView(store:store,initialSection:initialSection)
            }.padding(.horizontal,16).padding(.top,8).padding(.bottom,32)
        }.accessibilityIdentifier("main-scroll-gaming")
        .navigationTitle("السرعة والألعاب").background(MessiDesign.canvas)
    }
}

private struct CarrierHeader: View {
    let cell: MeasuredCell
    private var color: Color { cell.nr ? MessiDesign.nr : MessiDesign.lte }
    private var headerIdentifier: String {
        let generation: String = cell.nr ? "5G" : "4G"
        let suffix: String = cell.secondary ? "-" + cell.id : ""
        return "aim-header-" + generation + suffix
    }
    private var headerSubtitle: String {
        let role: String = cell.secondary ? "ثانوي" : "رئيسي"
        let activity: String = cell.active ? " · نشط" : " · لم يتأكد النشاط"
        let width: String = cell.bandwidth.map { reading($0) + " MHz" }
            ?? "العرض غير متاح"
        return role + activity + " · " + width
    }
    private var spokenHeader: String {
        var label: String = carrierContext(cell) + "، " + headerSubtitle
            .replacingOccurrences(of:"MHz",with:"ميغاهرتز")
        if !cell.secondary, !cell.nr, let tower = TowerIdentity(hex:cell.cellID) {
            label += "، المحطة \(tower.eNodeB)، القطاع \(tower.sector)"
        }
        return label
    }
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Text(cell.title).font(.subheadline.bold().monospacedDigit()).foregroundStyle(color)
                .environment(\.layoutDirection,.leftToRight)
                .accessibilityLabel(spokenHeader)
                .accessibilityIdentifier(headerIdentifier)
            Text(headerSubtitle)
                .font(.caption)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityHidden(true)
            if !cell.secondary, !cell.nr, let tower = TowerIdentity(hex:cell.cellID) {
                Text("المحطة \(tower.eNodeB) · القطاع \(tower.sector)").font(.caption).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }
}

struct CarrierList: View {
    @ObservedObject var store:RouterStore
    @Environment(\.dynamicTypeSize) private var typeSize
    private var cells: [MeasuredCell] { MeasuredCell.current(store.fields) }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                if !cells.isEmpty && !store.readingFresh {
                    Text("قراءة سابقة · القيم أدناه ليست لحظية").font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal:false,vertical:true)
                        .accessibilityIdentifier("carrier-list-stale")
                }
                if cells.isEmpty {
                    Text("لا توجد قراءة حالية للحوامل")
                        .accessibilityLabel("قراءات الحوامل: لا توجد قراءة حالية")
                        .accessibilityIdentifier("carrier-list-empty")
                        .surface()
                }
                ForEach(cells) { cell in
                    VStack(alignment:.leading,spacing:12) {
                        CarrierHeader(cell:cell)
                        if typeSize.isAccessibilitySize {
                            VStack(spacing:12) {
                                ForEach(Array(stride(from:0,to:SignalMetric.allCases.count,by:2)),id:\.self) { start in
                                    HStack(spacing:12) {
                                        ForEach(SignalMetric.allCases[start..<min(start+2,SignalMetric.allCases.count)],id:\.self) { metric in
                                            carrierTile(cell,metric)
                                        }
                                    }
                                }
                            }
                        } else {
                            HStack(spacing:12) {
                                ForEach(SignalMetric.allCases,id:\.self) { metric in
                                    carrierTile(cell,metric)
                                }
                            }
                        }
                    }.surface(tint:cell.nr ? MessiDesign.nr : MessiDesign.lte)
                }
            }.padding()
        }.background(MessiDesign.canvas).navigationTitle("قراءات الحوامل")
    }
}

extension CarrierList {
    fileprivate func carrierTile(_ cell:MeasuredCell,_ metric:SignalMetric) -> some View {
        let value = cell.metrics[metric]
        let spoken: String = carrierContext(cell) + "، " + metric.spokenName
        let spokenValue: String = value.map {
            messiBidiIsolate(technicalNumber($0)) + " " + metric.spokenUnit
        } ?? "غير متاح"
        return VStack(spacing:4) {
            if let value {
                Gauge(value:value,in:metric.range) {
                    Text(metric.rawValue)
                } currentValueLabel: { Text(reading(value)).minimumScaleFactor(0.6) }
                .gaugeStyle(.accessoryCircular)
                .tint(cell.nr ? MessiDesign.nr : MessiDesign.lte)
                Text(metric.unit).font(.caption2)
            } else {
                Text("—").font(.title2)
                Text("غير متاح").font(.caption2)
            }
            Text(metric.rawValue).font(.caption.bold())
        }.frame(maxWidth:.infinity)
            .accessibilityElement(children:.combine)
            .accessibilityLabel(spoken)
            .accessibilityValue(spokenValue)
            .accessibilityIdentifier("carrier-\(carrierKey(cell))-\(metric.rawValue)")
    }
}

struct AimingView: View {
    @ObservedObject var store:RouterStore
    // The hero gauge grows with Dynamic Type like MessiGauge
    // instead of crushing its inner texts into a fixed 128pt ring.
    @ScaledMetric(relativeTo:.title3) private var gaugeSize: CGFloat = 128
    @State private var seconds = 10
    @State private var secondaries = true
    @State private var aiming = false
    @State private var bestRSRP: Double?
    @State private var bestCellID: String?
    private func missingIdentityFields(_ cell:MeasuredCell) -> String {
        var fields: [String] = []
        if cell.band == nil { fields.append("التردد") }
        if cell.pci == nil { fields.append("PCI") }
        if cell.channel == nil { fields.append("القناة") }
        return fields.joined(separator:"، ")
    }
    private var aimFields: [String:String] {
        DashboardFixture.enabled ? DashboardFixture.fields : store.fields
    }
    private var aimCells: [MeasuredCell] {
        MeasuredCell.current(aimFields)
            .filter { $0.active || ($0.secondary && secondaries) }
            .filter { secondaries || !$0.secondary }
    }
    private var aimPrimary: MeasuredCell? {
        aimCells.first { !$0.secondary && $0.active } ?? aimCells.first { $0.active }
    }
    @ViewBuilder private func aimControls(cells:[MeasuredCell]) -> some View {
                Text("نافذة القياس").font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
                Picker("نافذة القياس",selection:$seconds) {
                    ForEach([10,30,60],id:\.self) { Text("\($0) ث").tag($0) }
                }.pickerStyle(.segmented).controlSize(.large).frame(minHeight:44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("نافذة القياس")
                    .accessibilityIdentifier("aim-window-picker")
                Toggle(isOn:$secondaries) {
                    Text("إظهار الحوامل الثانوية")
                        .frame(minHeight:44).contentShape(Rectangle())
                }
                    .accessibilityIdentifier("aim-secondaries-toggle")
                if DashboardFixture.enabled {
                    Text("معاينة محلية · بيانات تجريبية").font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("aim-fixture-note")
                }
                if cells.isEmpty {
                    Text("بانتظار قراءة من الراوتر").accessibilityIdentifier("aim-empty").surface()
                } else if !DashboardFixture.enabled && !store.readingFresh {
                    Text("قراءة سابقة · القيم أدناه ليست لحظية").font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal:false,vertical:true)
                        .accessibilityIdentifier("aim-stale-reading")
                }
    }
    private func aimCellCard(_ cell:MeasuredCell,history:CellLog) -> some View {
        let tint: Color = cell.nr ? MessiDesign.nr : MessiDesign.lte
        return VStack(alignment:.leading,spacing:12) {
                        CarrierHeader(cell:cell)
                        if !cell.identified {
                            Text("حقول مطلوبة لربط القراءات · " + missingIdentityFields(cell)).font(.caption)
                                .fixedSize(horizontal:false,vertical:true)
                                .accessibilityLabel(carrierContext(cell) +
                                    "، حقول مطلوبة لربط القراءات: " + missingIdentityFields(cell))
                                .accessibilityIdentifier("aim-missing-identity-" + carrierKey(cell))
                        }
                        // Four fixed plots, eager 2x2: lazy rows
                        // hid aim-plot-* until scrolled (build #55).
                        VStack(spacing:10) {
                            ForEach(Array(stride(from:0,to:SignalMetric.allCases.count,by:2)),id:\.self) { start in
                                HStack(spacing:10) {
                                    ForEach(SignalMetric.allCases[start..<min(start+2,SignalMetric.allCases.count)],id:\.self) { metric in
                                        SignalPlot(metric:metric,value:cell.metrics[metric],
                                                   series:history.series(cell,metric,window:Double(seconds)),
                                                   color:cell.nr ? MessiDesign.nr : MessiDesign.lte,nr:cell.nr,
                                                   suffix:cell.secondary ? "-" + cell.id : "",
                                                   context:carrierContext(cell))
                                    }
                                }
                            }
                        }
                    }.surface(tint:tint)
    }
    var body: some View {
        let history: CellLog = DashboardFixture.enabled ? DashboardFixture.log : store.cellLog
        let cells: [MeasuredCell] = aimCells
        let primary: MeasuredCell? = aimPrimary
        return ScrollView {
            VStack(alignment:.leading,spacing:14) {
                MessiScreenHeader(title:"توجيه الأنتينا")
                hero(primary)
                guidance
                aimControls(cells:cells)
                ForEach(cells) { cell in
                    aimCellCard(cell,history:history)
                }
                Text("حرّك الراوتر ببطء وقارن القراءات. السهم يوضح الفرق عن القراءة السابقة، ولا يحدد اتجاه البرج. ينقطع الرسم إذا غابت القراءة أو تغيّرت الخلية.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("aim-guidance-note")
            }.padding(.horizontal,16).padding(.top,8).padding(.bottom,32)
        }.background(MessiDesign.canvas).navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .onChange(of:store.connected?.id) { _ in
            aiming = false; bestRSRP = nil; bestCellID = nil
        }
        .onChange(of:store.lastUpdate) { _ in
            guard aiming else { return }
            let cells = MeasuredCell.current(store.fields).filter { $0.active && !$0.secondary }
            if let hero = cells.first, let value = hero.metrics[.rsrp] {
                if bestCellID != hero.id { bestCellID = hero.id; bestRSRP = value }
                else { bestRSRP = max(bestRSRP ?? value,value) }
            }
        }
    }

    private func heroRSRPSpoken(_ cell:MeasuredCell?,_ rsrp:Double?) -> String {
        let value: String = rsrp.map {
            messiBidiIsolate(technicalNumber($0)) + " " + SignalMetric.rsrp.spokenUnit
        } ?? "غير متاحة"
        let band: String = cell?.band.map { "، التردد " + $0 } ?? ""
        return "قوة الإشارة RSRP " + value + band
    }
    private func heroRSRPCaption(_ cell:MeasuredCell?) -> String {
        let band: String = cell.map { " · " + ($0.band ?? "") } ?? ""
        return "dBm · RSRP" + band
    }
    private func heroSummary(tint:Color,quality:String?,fresh:Bool,rsrp:Double?,
                             rsrpSpoken:String,rsrpCaption:String) -> some View {
        let title: String = fresh ? "قوة الإشارة الآن" : "قوة الإشارة في آخر قراءة"
        let valueText: String = rsrp.map(technicalNumber) ?? "—"
        return VStack(alignment:.leading,spacing:6) {
                    HStack(spacing:8) {
                        Text(title).font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal:false,vertical:true)
                        if fresh {
                            MessiStatusPill(text:"مباشر",tint:tint,spoken:"قوة إشارة مباشرة")
                        }
                        if let quality {
                            MessiStatusPill(text:quality,tint:tint,spoken:"جودة الإشارة " + quality)
                        }
                    }
                    Text(valueText)
                        .font(.system(.largeTitle,design:.rounded).bold())
                        .foregroundStyle(tint).environment(\.layoutDirection,.leftToRight)
                        .accessibilityLabel(rsrpSpoken)
                        .accessibilityIdentifier("aim-hero-rsrp")
                    Text(rsrpCaption)
                        .font(.caption).foregroundStyle(.secondary)
                        .environment(\.layoutDirection,.leftToRight)
                        .accessibilityHidden(true)
                    if let bestRSRP {
                        heroBestRow(bestRSRP)
                    }
        }
    }
    private func heroBestRow(_ best:Double) -> some View {
        let visible: String = messiBidiIsolate(technicalNumber(best) + " dBm")
        let spoken: String = messiBidiIsolate(technicalNumber(best))
        return Text("أفضل قراءة منذ بدء التتبّع: \(visible)")
            .font(.caption.weight(.semibold)).foregroundStyle(MessiDesign.accent)
            .fixedSize(horizontal:false,vertical:true)
            .accessibilityLabel("أفضل قراءة إشارة RSRP منذ بدء التتبع: \(spoken) ديسيبل ميلي واط")
            .accessibilityIdentifier("aim-best-rsrp")
    }
    private func heroGauge(rsrp:Double?,tint:Color) -> some View {
        let trim: CGFloat = CGFloat(0.75 * gaugeFraction(rsrp))
        let valueText: String = rsrp.map(technicalNumber) ?? "—"
        let gradient: LinearGradient = LinearGradient(
            colors:[MessiDesign.lte,MessiDesign.nr],
            startPoint:.leading,endPoint:.trailing)
        let style: StrokeStyle = StrokeStyle(lineWidth:10,lineCap:.round)
        return ZStack {
                    Circle().trim(from:0,to:0.75)
                        .stroke(Color.white.opacity(0.14),
                                style:style)
                        .rotationEffect(.degrees(135))
                    Circle().trim(from:0,to:trim)
                        .stroke(gradient,style:style)
                        .rotationEffect(.degrees(135))
                    VStack(spacing:2) {
                        Image(systemName:"cellularbars").foregroundStyle(tint)
                        Text("RSRP").font(.caption2.bold()).foregroundStyle(.secondary)
                        Text(valueText)
                            .font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                        Text("dBm").font(.caption2).foregroundStyle(.secondary)
                    }.environment(\.layoutDirection,.leftToRight)
        }.frame(width:min(gaugeSize,260),height:min(gaugeSize,260)).accessibilityHidden(true)
    }
    @ViewBuilder private func heroFooter(_ cell:MeasuredCell?,rsrp:Double?,sinr:Double?,
                                         startDisabled:Bool,hint:String) -> some View {
            HStack(spacing:10) {
                aimStat("RSRP",rsrp,"dBm",MessiDesign.lte).accessibilityHidden(true)
                aimStat("SINR",sinr,"dB",MessiDesign.nr,
                        context:cell.map(carrierContext) ?? "الحامل الأساسي",
                        identifier:"aim-hero-sinr")
            }
            Button {
                aiming.toggle()
                if aiming { bestRSRP = rsrp }
            } label: {
                Label(aiming ? "إيقاف التتبّع" : "تتبّع أفضل قراءة",
                      systemImage:aiming ? "stop.fill" : "play.fill")
                    .font(.headline).frame(maxWidth:.infinity,minHeight:54)
            }.buttonStyle(ApplyBandStyle(tint:MessiDesign.accent))
                .disabled(startDisabled)
                .accessibilityHint(hint)
                .accessibilityIdentifier("aim-start-stop")
            Text(hint)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityIdentifier("aim-hero-hint")
    }
    private func hero(_ cell:MeasuredCell?) -> some View {
        let rsrp = cell?.metrics[.rsrp]
        let sinr = cell?.metrics[.sinr]
        let tint: Color = (cell?.nr ?? false) ? MessiDesign.nr : MessiDesign.lte
        let quality: String? = heroQuality(rsrp)
        let fresh: Bool = store.readingFresh || DashboardFixture.enabled
        let startDisabled: Bool = (cell == nil || !fresh) && !aiming
        let hint: String = heroHint(cell,fresh:fresh)
        let rsrpSpoken: String = heroRSRPSpoken(cell,rsrp)
        let rsrpCaption: String = heroRSRPCaption(cell)
        let summary = heroSummary(tint:tint,quality:quality,fresh:fresh,rsrp:rsrp,
                                  rsrpSpoken:rsrpSpoken,rsrpCaption:rsrpCaption)
        let gauge = heroGauge(rsrp:rsrp,tint:tint)
        return VStack(alignment:.leading,spacing:14) {
            // Side by side at the approved width; stacked on narrow
            // screens instead of crushing the summary column.
            ViewThatFits(in:.horizontal) {
                HStack(alignment:.center,spacing:14) {
                    summary
                    Spacer(minLength:0)
                    gauge
                }.frame(minWidth:340)
                VStack(alignment:.leading,spacing:12) {
                    summary
                    gauge.frame(maxWidth:.infinity)
                }
            }
            heroFooter(cell,rsrp:rsrp,sinr:sinr,startDisabled:startDisabled,hint:hint)
        }.glowCard(tint:tint)
    }
    private func heroQuality(_ rsrp:Double?) -> String? {
        guard let rsrp else { return nil }
        if rsrp >= -80 { return "ممتازة" }
        if rsrp >= -95 { return "جيدة" }
        if rsrp >= -110 { return "متوسطة" }
        return "ضعيفة"
    }
    private func heroHint(_ cell:MeasuredCell?,fresh:Bool) -> String {
        if cell == nil {
            return aiming
                ? "جارٍ التتبّع، لكن لا حامل أساسي نشط مؤكد الآن؛ انتظر قراءة حديثة تبلّغ عنه."
                : "لا حامل أساسي نشط مؤكد بعد؛ انتظر قراءة حديثة من الراوتر قبل بدء التوجيه."
        }
        if !fresh { return "بانتظار قراءة حديثة قبل بدء التوجيه." }
        if aiming { return "جارٍ تتبّع القراءات القادمة من الراوتر؛ حرّك الأنتينا ببطء وقارن." }
        return "ستُقارن القراءات أثناء تحريك الجهاز لتثبيته عند أفضل قراءة مستقرة."
    }
    private func gaugeFraction(_ value:Double?) -> Double {
        guard let value else { return 0.02 }
        return min(1,max(0.02,(value + 125) / 50))
    }
    private func aimStat(_ title:String,_ value:Double?,_ unit:String,_ tint:Color,
                         context:String? = nil,identifier:String? = nil) -> some View {
        let metric: SignalMetric = title == "SINR" ? .sinr : .rsrp
        let spoken: String = (context.map { $0 + "، " } ?? "") + metric.spokenName
        let spokenValue: String = value.map {
            messiBidiIsolate(technicalNumber($0)) + " " + metric.spokenUnit
        } ?? "غير متاح"
        let progress: Double = title == "SINR"
            ? min(1,max(0,((value ?? -5) + 5) / 30)) : gaugeFraction(value)
        return VStack(alignment:.leading,spacing:4) {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            HStack(alignment:.firstTextBaseline,spacing:4) {
                Text(value.map(technicalNumber) ?? "—").font(.title2.bold().monospacedDigit())
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }.environment(\.layoutDirection,.leftToRight)
            ProgressView(value:progress).tint(tint)
                .environment(\.layoutDirection,.leftToRight)
                .accessibilityHidden(true)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(12)
            .background(MessiDesign.tile,in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).stroke(tint.opacity(0.6),lineWidth:1.2))
            .accessibilityElement(children:.combine)
            .accessibilityLabel(spoken)
            .accessibilityValue(spokenValue)
            .messiAccessibilityIdentifier(identifier)
    }
    private var antennaSteps: [(offset:Int, element:String)] {
        Array(["وجّه الأنتينا ببطء وتوقف عند كل وضع",
               "راقب تغيّر RSRP وSINR حتى تستقر القراءة",
               "ثبّت الجهاز عند أفضل قراءة مستقرة"].enumerated())
    }
    private var guidance: some View {
        VStack(alignment:.leading,spacing:10) {
            MessiSectionHeader(title:"حرّك الأنتينا ببطء",icon:"hand.tap",tint:MessiDesign.nr)
            Text("دوّر الجهاز يمينًا ويسارًا ببطء، وتوقف ثواني عند كل وضع حتى تستقر القراءة، ثم قارن RSRP وSINR معًا لا رقمًا واحدًا. أعلى RSRP (الأقرب إلى الصفر) مع SINR أعلى هو الأفضل عادة. لا يحدد هذا اتجاه البرج ولا يرسم خريطة؛ هو مقارنة قراءات فقط أثناء تحريكك الجهاز.")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
            ForEach(antennaSteps,id:\.offset) { entry in
                let index: Int = entry.offset
                let step: String = entry.element
                HStack(spacing:10) {
                    Text(String(index + 1)).font(.caption.bold()).foregroundStyle(.black)
                        .frame(width:24,height:24).background(MessiDesign.accent,in:Circle())
                        .accessibilityHidden(true)
                    Text(step).font(.subheadline.weight(.medium))
                        .fixedSize(horizontal:false,vertical:true)
                }.accessibilityElement(children:.combine)
                    .accessibilityLabel("الخطوة \(index + 1): " + step)
                    .accessibilityIdentifier("aim-step-\(index + 1)")
            }
        }.surface(tint:MessiDesign.nr)
    }
}

struct SignalPlot: View {
    let metric: SignalMetric
    let value: Double?
    let series: MetricSeries
    let color: Color
    let nr: Bool
    var suffix: String = ""
    /// Carrier context for spoken labels; empty in previews.
    var context: String = ""
    private var spokenContext: String { context.isEmpty ? "" : context + "، " }
    private var plotKey: String { (nr ? "5G" : "4G") + "-" + metric.rawValue + suffix }
    private var trend: String {
        guard let delta = series.delta else { return "بانتظار قياس" }
        if delta == 0 { return "ثابت" }
        return (delta > 0 ? "↑ تحسّن " : "↓ تراجع ") +
            messiBidiIsolate(reading(abs(delta)) + " dB")
    }
    private var spokenTrend: String {
        guard let delta = series.delta else { return "الاتجاه: بانتظار قياس" }
        if delta == 0 { return "الاتجاه: ثابت" }
        return "الاتجاه: " + (delta > 0 ? "تحسّن " : "تراجع ") +
            messiBidiIsolate(reading(abs(delta))) + " ديسيبل"
    }
    private var plotSpoken: String { spokenContext + "عينات " + metric.spokenName }
    private var plotIdentifier: String {
        let generation: String = nr ? "5G" : "4G"
        return "aim-plot-\(generation)-\(metric.rawValue)\(suffix)"
    }
    private var valueSpoken: String { spokenContext + metric.spokenName }
    private var bestSpoken: String {
        guard let best = series.best else { return valueSpoken }
        let amount: String = messiBidiIsolate(technicalNumber(best))
        return "\(valueSpoken)، الأفضل \(amount) \(metric.spokenUnit)"
    }
    private var trendSpoken: String { "\(valueSpoken)، \(spokenTrend)" }
    private var missingIdentifier: String {
        let prefix: String = nr ? "aim-nr-missing-" : "aim-missing-"
        return "\(prefix)\(metric.rawValue)\(suffix)"
    }
    private var plot: some View {
        Chart(series.points) { p in
            LineMark(x:.value("الوقت",p.id),y:.value(metric.rawValue,p.value)).foregroundStyle(color)
            PointMark(x:.value("الوقت",p.id),y:.value(metric.rawValue,p.value)).foregroundStyle(color).symbolSize(12)
        }.chartYScale(domain:.automatic(includesZero:false))
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .frame(height:54).environment(\.layoutDirection,.leftToRight)
            .accessibilityLabel(plotSpoken)
            .accessibilityIdentifier(plotIdentifier)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Text(metric.rawValue + " · " + metric.unit).font(.caption.bold())
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityHidden(true)
            if let value {
                Text(technicalNumber(value) + " " + metric.unit)
                    .font(.title3.bold().monospacedDigit()).foregroundStyle(color)
                    .fixedSize(horizontal:false,vertical:true)
                    .environment(\.layoutDirection,.leftToRight)
                    .accessibilityLabel(valueSpoken)
                    .accessibilityValue(messiBidiIsolate(technicalNumber(value)) + " " + metric.spokenUnit)
                    .accessibilityIdentifier("aim-value-\(plotKey)")
                if series.points.count > 1 {
                    plot
                }
                if let best = series.best {
                    Text("الأفضل \u{2066}\(technicalNumber(best)) \(metric.unit)\u{2069}").font(.caption)
                        .fixedSize(horizontal:false,vertical:true)
                        .accessibilityLabel(bestSpoken)
                        .accessibilityIdentifier("aim-best-\(plotKey)")
                }
                Text(trend).font(.caption2)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityLabel(trendSpoken)
                    .accessibilityIdentifier("aim-trend-\(plotKey)")
            } else {
                Text("غير متاح").foregroundStyle(.secondary)
                    .accessibilityLabel(valueSpoken)
                    .accessibilityValue("غير متاح")
                    .accessibilityIdentifier(missingIdentifier)
            }
        }.padding(10).frame(maxWidth:.infinity,minHeight:154,alignment:.topLeading)
            .background(MessiDesign.canvas,in:RoundedRectangle(cornerRadius:14))
    }
}

struct NeighborControls: View {
    @ObservedObject var store: RouterStore
    @State private var scanAnnouncement = ""
    @State private var scanWasActive = false

    /// Actual reason neighbor scanning is blocked, over every
    /// component of `canScanNeighbors`; the inactive-app component
    /// has no public flag, so it is the residual branch.
    fileprivate var scanBlockReason: String? {
        if store.canScanNeighbors { return nil }
        if store.busy { return "عملية جارية الآن؛ انتظر انتهاءها." }
        if !store.wifiAvailable { return "لا توجد شبكة Wi-Fi محلية؛ اتصل بواي فاي الراوتر." }
        if store.connected == nil { return "اتصل بالراوتر أولًا." }
        if !store.readingFresh { return "بانتظار قراءة حديثة من الراوتر." }
        return "التطبيق غير نشط في المقدمة؛ أعد فتحه ثم حاول."
    }

    private var scanHint: String {
        scanBlockReason.map { "غير متاح الآن: " + $0 }
            ?? "يبدأ فحص الخلايا المجاورة لمدة 18 ثانية"
    }
    private var scanDoneAnnouncement: String {
        let count: String = cellCountText(store.neighbors.count)
        let state: String = status(at:Date())
        return "انتهى فحص الخلايا المجاورة: \(count). \(state)"
    }
    @ViewBuilder private var scanControls: some View {
            if let until = store.scanUntil {
                HStack {
                    ProgressView()
                        .accessibilityLabel("جارٍ فحص الخلايا المجاورة")
                        .accessibilityIdentifier("neighbor-scan-progress")
                    // Tick once a second so the spoken remaining
                    // time stays current, not just the visual timer.
                    TimelineView(.periodic(from:.now,by:1)) { context in
                        Text(until,style:.timer).monospacedDigit()
                            .accessibilityLabel("الوقت المتبقي لفحص الخلايا المجاورة")
                            .accessibilityValue(secondsText(
                                max(0,Int(until.timeIntervalSince(context.date).rounded(.up)))))
                            .accessibilityIdentifier("neighbor-scan-timer")
                    }
                    Spacer()
                    Button { store.finishScan() } label: {
                        Text("إيقاف").frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                    }.accessibilityLabel("إيقاف فحص الخلايا المجاورة")
                        .accessibilityHint("يوقف فحص الجوار الحالي ويحتفظ بما جُمع حتى الآن")
                        .accessibilityIdentifier("neighbor-scan-stop")
                }
            } else {
                Button { store.startScan() } label: {
                    Text("قراءة الجوار (18 ثانية)")
                        .frame(minHeight:44).contentShape(Rectangle())
                }
                    .buttonStyle(.bordered).disabled(!store.canScanNeighbors)
                    .accessibilityHint(scanHint)
                    .accessibilityIdentifier("read-neighbors")
                if let scanBlockReason {
                    Text(scanBlockReason).font(.caption)
                        .foregroundStyle(MessiDesign.warning)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
    }
    @ViewBuilder private var readingStatus: some View {
            TimelineView(.periodic(from:.now,by:2)) { context in
                Text(status(at:context.date)).font(.footnote).accessibilityIdentifier("neighbor-reading-state")
            }
            if let time = store.neighborReading?.time {
                Label { Text(FixtureClock.display(time),style:.time) } icon: { Image(systemName:"clock") }
                    .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("neighbor-reading-time")
                    .accessibilityLabel("وقت قراءة الجوار " +
                        FixtureClock.display(time).formatted(date:.omitted,time:.shortened))
            }
            Text("تجمع القراءة ما يبلّغ عنه الراوتر عن LTE، دون تغيير الترددات أو قطع الاتصال.").font(.caption)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityIdentifier("neighbor-reading-note")
    }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            scanControls
            readingStatus
        }.announceChanges(of:scanAnnouncement)
            .onAppear { scanWasActive = store.scanUntil != nil }
            .onChange(of:store.scanUntil) { until in
                if until != nil { scanWasActive = true; return }
                guard scanWasActive else { return }
                scanWasActive = false
                // VoiceOver hears the scan outcome instead of having
                // to rediscover the result text after the timer ends.
                scanAnnouncement = scanDoneAnnouncement
                Task {
                    try? await Task.sleep(nanoseconds:1_000_000_000)
                    scanAnnouncement = ""
                }
            }
    }

    private func secondsText(_ seconds:Int) -> String {
        switch seconds {
        case 0: return "انتهى الوقت"
        case 1: return "ثانية واحدة متبقية"
        case 2: return "ثانيتان متبقيتان"
        case 3...10: return "\(seconds) ثوانٍ متبقية"
        default: return "\(seconds) ثانية متبقية"
        }
    }

    private func status(at date:Date) -> String {
        guard store.connected != nil else { return "اتصل بالراوتر لقراءة الجوار." }
        if store.busy { return "عملية جارية الآن؛ انتظر انتهاءها لقراءة الجوار." }
        guard let reading = store.neighborReading else { return "بانتظار قراءة الجوار." }
        guard store.lastUpdate != nil, reading.isFresh(at:date) else { return "قراءة سابقة. أعد القراءة للتأكد من الجوار الحالي." }
        switch reading.state {
        case .unavailable: return "لم تتأكد قراءة LTE الحالية."
        case .noLTE: return "هذا الاتصال 5G مستقل. لا تتوفر قراءة جوار 5G هنا."
        case .notReported: return "لم يرسل الراوتر حقل الجوار في آخر قراءة."
        case .empty: return "أرسل الراوتر حقل الجوار فارغًا."
        case .servingOnly: return "أبلغ الراوتر عن الخلية الحالية فقط."
        case .unknownServing: return "تعذر التأكد من هوية الخلية الحالية. القفل من هذه القراءة غير متاح."
        case .unrecognized: return "أرسل الراوتر بيانات جوار بصيغة غير معروفة."
        case .available: return "خلايا LTE أبلغ عنها الراوتر في آخر قراءة."
        }
    }
}

struct CellsView: View {
    @ObservedObject var store: RouterStore
    @State private var section: Int
    init(store:RouterStore,initialSection:Int = 1) {
        self.store = store
        _section = State(initialValue:initialSection)
    }
    @State private var generation = 0
    @State private var metric:SignalMetric = .rsrp
    @State private var onlyMeasured = false
    @State private var recentFirst = false
    @State private var pending:AdvancedRequest?
    @Environment(\.dynamicTypeSize) private var typeSize
    private var rows:[CellRow] {
        let raw:[CellRow]
        switch section {
        case 0: raw = CellRow.rows(MeasuredCell.current(store.fields))
        case 1:
            raw = store.displayedNeighborRows
        case 2: raw = store.cellLog.recentCells
        default:
            raw = store.neighborLog.entries.flatMap { CellRow.nearby([$0.cell],at:$0.last) }
        }
        let ordered = CellRow.sorted(raw,by:metric,generation:generation).filter { !onlyMeasured || $0.metrics[metric] != nil }
        guard recentFirst && section > 0 else { return ordered }
        return ordered.sorted { ($0.time ?? .distantPast) > ($1.time ?? .distantPast) }
    }
    private var listSelection: Binding<Int> {
        Binding(get:{ min(section,2) },set:{ section = $0 })
    }
    private var metricOptions: [SignalMetric] {
        (section == 1 || section == 3) ? [.rsrp,.rsrq] : SignalMetric.allCases
    }
    /// Actual write-block reason over `canApply` components; the
    /// inactive-app component is the residual branch.
    private var applyBlockReason: String? {
        if store.canApply { return nil }
        if store.busy { return "عملية جارية الآن؛ انتظر انتهاءها." }
        if store.refreshing { return "جارٍ تحديث القراءة؛ انتظر انتهاءه." }
        if !store.wifiAvailable { return "لا توجد شبكة Wi-Fi محلية؛ اتصل بواي فاي الراوتر." }
        if store.connected == nil { return "اتصل بالراوتر أولًا." }
        if let reason = store.readOnlyReason { return reason }
        if !store.targetVerified { return "لم يتأكد طراز MC801A بعد." }
        if !store.readingFresh { return "بانتظار قراءة حديثة من الراوتر." }
        return "التطبيق غير نشط في المقدمة؛ أعد فتحه ثم حاول."
    }
    private var scanBlockReason: String? {
        NeighborControls(store:store).scanBlockReason
    }
    @ViewBuilder private var listPickers: some View {
                Text("القائمة").font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
                Picker("القائمة",selection:listSelection) {
                    Text("الحالية").tag(0)
                    Text("المجاورة").tag(1)
                    Text("السجل").tag(2).accessibilityIdentifier("cells-list-history")
                }.pickerStyle(.segmented).controlSize(.large).frame(minHeight:44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("القائمة")
                    .accessibilityIdentifier("cells-list-picker")
                if section == 2 || section == 3 {
                    Text("نوع السجل").font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                    Picker("نوع السجل",selection:$section) {
                        Text("الخلايا المتصلة").tag(2)
                        Text("الجوار المبلّغ عنه").tag(3).accessibilityIdentifier("cells-history-neighbors")
                    }.pickerStyle(.segmented).controlSize(.large).frame(minHeight:44)
                        .contentShape(Rectangle())
                        .accessibilityLabel("نوع السجل")
                        .accessibilityIdentifier("cell-history-source")
                }
    }
    @ViewBuilder private var metricControls: some View {
                Group {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment:.leading,spacing:8) { metricSortPickers }
                    } else {
                        HStack { metricSortPickers }
                    }
                }.onChange(of:section) { value in
                    if (value == 1 || value == 3) && metric != .rsrp && metric != .rsrq { metric = .rsrp }
                    // The neighbor list has no 5G chip; a 5G filter
                    // carried over from "current" would empty it
                    // with no visible way to clear it.
                    if value == 1 && generation == 5 { generation = 0 }
                }
                Toggle(isOn:$onlyMeasured) {
                    Text("إخفاء الخلايا دون " + metric.rawValue)
                        .frame(minHeight:44).contentShape(Rectangle())
                }.font(.subheadline)
                    .accessibilityLabel("إخفاء الخلايا دون " + metric.spokenName)
                    .accessibilityIdentifier("cells-only-measured-toggle")
    }
    private var unlockHint: String {
        applyBlockReason.map { "غير متاح الآن: " + $0 }
            ?? "يطلب تأكيدًا قبل إلغاء قفل خلية 4G"
    }
    private var unlockUnavailableText: String {
        if store.connected == nil {
            return "إلغاء قفل 4G غير متاح: اتصل بالراوتر أولًا."
        }
        if store.capabilities.inspected {
            return "إلغاء قفل 4G غير مؤكد في هذا الفيرموير."
        }
        return "إلغاء قفل 4G غير متاح بعد: لم يكتمل فحص توافق الفيرموير."
    }
    @ViewBuilder private var neighborExtras: some View {
        if section == 1 {
            NeighborControls(store:store).surface(tint:MessiDesign.nr)
            if store.scanUntil != nil || store.scanEvidenceFresh {
                Text("نتائج الفحص · \(store.neighbors.count)").font(.footnote)
                    .accessibilityLabel("نتائج فحص الجوار: " + cellCountText(store.neighbors.count))
                    .accessibilityIdentifier("neighbor-scan-results")
            }
        }
        if section == 2 {
            Text("آخر ظهور لأحدث 128 خلية نشطة كحد أقصى ضمن آخر 120 قراءة.").font(.caption)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityIdentifier("cells-history-note")
        }
        if section == 3 {
            Text("آخر 256 خلية جوار كحد أقصى رصدها الراوتر خلال هذا الاتصال.").font(.caption)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityIdentifier("cells-neighbor-history-note")
        }
    }
    @ViewBuilder private var unlockExtras: some View {
        if section < 2 && store.capabilities.lteCell, let id = store.connected?.id {
            Button {
                pending = AdvancedRequest(router:id,epoch:store.epoch,command:.lteCell(0,0,true))
            } label: {
                Text("إلغاء قفل 4G").frame(minHeight:44).contentShape(Rectangle())
            }.disabled(!store.canApply)
                .accessibilityHint(unlockHint)
                .accessibilityIdentifier("cells-unlock-4g")
            if let applyBlockReason {
                Text(applyBlockReason).font(.caption)
                    .foregroundStyle(MessiDesign.warning)
                    .fixedSize(horizontal:false,vertical:true)
            }
            if !store.advancedResult.isEmpty {
                Text(store.advancedResult).font(.footnote)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("cells-advanced-result")
            }
            if let command = store.lastAdvancedCommand {
                Text(command.readback(store.fields)).font(.caption)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("cells-advanced-readback")
            }
        } else if section < 2 {
            Text(unlockUnavailableText)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityIdentifier("cells-unlock-4g-unavailable")
        }
    }
    @ViewBuilder private var sectionExtras: some View {
        neighborExtras
        unlockExtras
    }
    private func isBestRow(_ entry:(offset:Int, element:CellRow)) -> Bool {
        if entry.offset != 0 { return false }
        if recentFirst && section > 0 { return false }
        if entry.element.metrics[metric] == nil { return false }
        return section >= 2 || store.readingFresh
    }
    @ViewBuilder private func rowsSection(_ visibleRows:[CellRow],
                                          _ visibleRowEntries:[(offset:Int, element:CellRow)]) -> some View {
                if visibleRows.isEmpty {
                    Text("لا توجد بيانات مطابقة")
                        .accessibilityLabel("قائمة الخلايا: لا توجد بيانات مطابقة")
                        .accessibilityIdentifier("cells-empty")
                        .surface(tint:MessiDesign.warning)
                }
                ForEach(visibleRowEntries,id:\.element.id) { entry in
                    cellCard(entry.element,best:isBestRow(entry))
                }
                if !store.capabilities.lteCell {
                    Text(store.capabilities.inspected ? "قفل الخلية غير مؤكد في هذا الفيرموير." : "لإتاحة القفل عند دعمه، افحص توافق الفيرموير من قسم «التحكم بالراوتر» في شاشة خدمات.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                        .accessibilityIdentifier("cells-cell-lock-unavailable")
                }
    }
    var body: some View {
        let visibleRows: [CellRow] = rows
        let visibleRowEntries: [(offset:Int, element:CellRow)] =
            Array(visibleRows.enumerated())
        let headerTitle: String = section == 0 ? "الخلايا الحالية" : section == 1 ? "الخلايا المجاورة" : "سجل الخلايا"
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:14) {
                MessiScreenHeader(title:headerTitle)
                summary(visibleRows)
                filterChips
                listPickers
                metricControls
                sectionExtras
                rowsSection(visibleRows,visibleRowEntries)
            }.padding(.horizontal,16).padding(.top,8).padding(.bottom,32)
        }.accessibilityIdentifier("main-scroll-cells")
        .navigationBarHidden(true).background(MessiDesign.canvas)
        .alert(item:$pending) { item in
            Alert(title:Text(item.command.title + "؟"),message:Text(item.command.warning),
                  primaryButton:.destructive(Text("تأكيد")) { Task { await store.applyAdvanced(item.command,router:item.router,confirmedEpoch:item.epoch,observedLTE:item.observedLTE,observedNeighbor:item.observedNeighbor) } },
                  secondaryButton:.cancel(Text("إلغاء")))
        }
    }

    @ViewBuilder private var metricSortPickers: some View {
        Picker("الإشارة",selection:$metric) {
            ForEach(metricOptions,id:\.self) { option in
                Text(option.rawValue).tag(option)
                    .accessibilityLabel(option.spokenName)
            }
        }.pickerStyle(.menu).frame(minHeight:44).contentShape(Rectangle())
            .accessibilityLabel("الإشارة")
            .accessibilityValue(metric.spokenName)
            .accessibilityIdentifier("cells-metric-picker")
        if section > 0 {
            Picker("الترتيب",selection:$recentFirst) {
                Text("أقوى إشارة").tag(false)
                Text("الأحدث").tag(true)
            }.pickerStyle(.menu).frame(minHeight:44).contentShape(Rectangle())
                .accessibilityLabel("الترتيب")
                .accessibilityValue(recentFirst ? "الأحدث" : "أقوى إشارة")
                .accessibilityIdentifier("cells-sort-picker")
        }
    }
    private var refreshHint: String {
        if section != 1 { return "يفتح قائمة الخلايا المجاورة" }
        return scanBlockReason.map { "غير متاح الآن: " + $0 }
            ?? "يبدأ فحص الخلايا المجاورة لمدة 18 ثانية"
    }
    private func summaryHeader(_ visibleRows:[CellRow]) -> some View {
        let matchSpoken: String = "الخلايا المطابقة: "
            + cellCountText(visibleRows.count)
        let refreshDisabled: Bool = section == 1 && !store.canScanNeighbors
        return HStack(alignment:.center,spacing:10) {
                VStack(alignment:.leading,spacing:3) {
                    Text("عدد الخلايا المطابقة: \(visibleRows.count)").font(.title3.bold())
                        .fixedSize(horizontal:false,vertical:true)
                        .accessibilityLabel(matchSpoken)
                        .accessibilityIdentifier("cells-match-count")
                    if let time = store.neighborReading?.time {
                        HStack(spacing:5) {
                            Text(section == 1 ? "آخر تحديث" : "آخر قراءة جوار").foregroundStyle(.secondary)
                            Text(FixtureClock.display(time),style:.time).monospacedDigit()
                        }.font(.caption)
                            .accessibilityElement(children:.combine)
                            .accessibilityLabel((section == 1 ? "آخر تحديث للجوار " : "آخر قراءة جوار ") +
                                FixtureClock.display(time).formatted(date:.omitted,time:.shortened))
                    } else {
                        Text(store.connected == nil ? "اتصل بالراوتر لقراءة الخلايا" : "من آخر قراءة مبلّغة")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if section < 2 && store.connected != nil && !store.readingFresh {
                        Text("قراءة سابقة · ليست لحظية").font(.caption).foregroundStyle(.orange)
                            .accessibilityIdentifier("cells-stale-reading")
                    }
                }
                Spacer()
                Button { if section == 1 { store.startScan() } else { section = 1 } } label: {
                    VStack(spacing:3) {
                        Image(systemName:section == 1 ? "arrow.clockwise" : MessiDesign.Symbol.cells).accessibilityHidden(true)
                        Text(section == 1 ? "فحص الجوار" : "المجاورة").font(.caption2.weight(.semibold))
                    }.frame(minWidth:64,minHeight:56).contentShape(Rectangle())
                }.foregroundStyle(MessiDesign.accent)
                    .disabled(refreshDisabled)
                    .opacity(refreshDisabled ? 0.45 : 1)
                    .accessibilityIdentifier("cells-refresh")
                    .accessibilityHint(refreshHint)
            }
    }
    @ViewBuilder private func summaryPills(lte:Int,nr:Int) -> some View {
            if typeSize.isAccessibilitySize {
                VStack(alignment:.leading,spacing:8) {
                    countPill("4G",lte,MessiDesign.lte)
                    countPill("5G",nr,MessiDesign.nr)
                    sortedText
                }
            } else {
                HStack(spacing:8) {
                    countPill("4G",lte,MessiDesign.lte)
                    countPill("5G",nr,MessiDesign.nr)
                    Spacer()
                    sortedText
                }
            }
    }
    private func summary(_ visibleRows:[CellRow]) -> some View {
        let lte: Int = visibleRows.filter { $0.generation == 4 }.count
        let nr: Int = visibleRows.filter { $0.generation == 5 }.count
        return VStack(alignment:.leading,spacing:10) {
            summaryHeader(visibleRows)
            summaryPills(lte:lte,nr:nr)
        }.glowCard(tint:MessiDesign.accent)
    }
    private var sortedText: some View {
        let visible: String = recentFirst && section > 0
            ? "الأحدث" : metric.rawValue
        let spoken: String = recentFirst && section > 0
            ? "الأحدث" : metric.spokenName
        return Text("مرتبة حسب \(visible)")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal:false,vertical:true)
            .accessibilityLabel("مرتبة حسب \(spoken)")
            .accessibilityIdentifier("cells-sort-summary")
    }
    private func countPill(_ title:String,_ count:Int,_ tint:Color) -> some View {
        let spoken: String = "خلايا \(title): \(cellCountText(count))"
        return HStack(spacing:6) {
            Text(title).font(.caption.bold().monospacedDigit()).foregroundStyle(.black)
                .padding(.horizontal,8).padding(.vertical,3)
                .background(tint,in:RoundedRectangle(cornerRadius:7))
                .environment(\.layoutDirection,.leftToRight)
            Text(cellCountText(count)).font(.caption.weight(.semibold))
                .fixedSize(horizontal:false,vertical:true)
        }.accessibilityElement(children:.combine)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier("cells-count-\(title)")
    }

    private var filterChips: some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:8) {
                chip("الكل",generation == 0,spoken:"تصفية الجيل: الكل",identifier:"cells-filter-all") { generation = 0 }
                if section != 1 { chip("5G",generation == 5,spoken:"تصفية الجيل: 5G",identifier:"cells-filter-5g") { generation = 5 } }
                chip("4G",generation == 4,spoken:"تصفية الجيل: 4G",identifier:"cells-filter-4g") { generation = 4 }
                chip("أفضل تغطية",metric == .rsrp && !recentFirst,spoken:"الترتيب: أفضل تغطية",identifier:"cells-filter-best-coverage") { metric = .rsrp; recentFirst = false }
                chip("أقل تشويش",(metric == .sinr || metric == .rsrq) && !recentFirst,spoken:"الترتيب: أقل تشويش",identifier:"cells-filter-least-noise") {
                    metric = (section == 1 || section == 3) ? .rsrq : .sinr; recentFirst = false
                }
            }.padding(.vertical,2)
        }
    }
    private func chip(_ title:String,_ selected:Bool,spoken:String,identifier:String,_ action:@escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:4) {
                if selected { Image(systemName:"checkmark").font(.caption.bold()).accessibilityHidden(true) }
                Text(title).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal:false,vertical:true)
            }.foregroundStyle(selected ? Color.black : Color.white)
                .padding(.horizontal,16).frame(minHeight:44)
                .contentShape(Capsule())
                .background(selected ? MessiDesign.accent : MessiDesign.tile,in:Capsule())
                .overlay(Capsule().stroke(selected ? Color.white.opacity(0.6) : MessiDesign.cardBorder,lineWidth:1))
        }.buttonStyle(.plain).accessibilityLabel(spoken)
            .accessibilityIdentifier(identifier)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func cellContext(_ row:CellRow) -> String {
        // Typed pieces, not one chained expression: string
        // concatenation overloads are the build #63 timeout class.
        let band: String = row.band ?? "غير معروف"
        let channel: String = row.channel.map(String.init) ?? "غير معروفة"
        let pci: String = row.pci.map(String.init) ?? "غير معروف"
        return "خلية \(row.generation)G، التردد \(band)، القناة \(channel)، PCI \(pci)"
    }
    private func bestSignalText(_ entry:NeighborLog.Entry) -> String {
        let rsrp: String = entry.bestRSRP.map(technicalNumber) ?? "—"
        let rsrq: String = entry.bestRSRQ.map(technicalNumber) ?? "—"
        return rsrp + " dBm / " + rsrq + " dB"
    }
    private func neighborWarningText(_ neighbor:NeighborCell) -> String {
        if neighbor.hasUnverifiedFormat { return "صيغة قراءة غير مؤكدة" }
        if neighbor.pciRadixAmbiguous {
            return "صيغة PCI غير مؤكدة؛ القفل غير متاح"
        }
        return "قياسات غير مؤكدة"
    }
    private func cellCardHeader(_ row:CellRow,best:Bool,tint:Color) -> some View {
        let spoken: String = cellContext(row) + (best ? "، الأفضل" : "")
        return HStack(spacing:10) {
                Image(systemName:"cellularbars").font(.title3).foregroundStyle(tint)
                    .accessibilityHidden(true)
                VStack(alignment:.leading,spacing:2) {
                    HStack(spacing:8) {
                        Text(row.band ?? "—").font(.headline.monospacedDigit())
                            .environment(\.layoutDirection,.leftToRight)
                        Text("\(row.generation)G").font(.caption.bold().monospacedDigit()).foregroundStyle(.black)
                            .padding(.horizontal,8).padding(.vertical,3)
                            .background(tint,in:RoundedRectangle(cornerRadius:7))
                            .environment(\.layoutDirection,.leftToRight)
                        if best {
                            Label("الأفضل",systemImage:"star.fill").font(.caption2.bold())
                                .foregroundStyle(.black).padding(.horizontal,8).padding(.vertical,3)
                                .background(MessiDesign.accent,in:Capsule())
                        }
                    }
                    Text("القناة " + (row.channel.map(String.init) ?? "—"))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment:.trailing,spacing:2) {
                    Text("الخلية").font(.caption2).foregroundStyle(.secondary)
                    Text("PCI " + (row.pci.map(String.init) ?? "—"))
                        .font(.subheadline.bold().monospacedDigit())
                        .environment(\.layoutDirection,.leftToRight)
                }
            // One combined element: the label already carries
            // generation, band, channel, PCI, and best, so the inner
            // texts must not be spoken again as separate stops.
            }.accessibilityElement(children:.combine)
                .accessibilityLabel(spoken)
                .accessibilityIdentifier("cell-row-" + row.id)
    }
    // Build #63 timed out type-checking the best-signal
    // LabeledContent inside one dense history body. Each row is
    // its own typed sub-expression and every spoken label is a
    // typed String built before the view expression, so no row
    // carries the whole body's inference load.
    private func historyWarningSpoken(_ row:CellRow,entry:NeighborLog.Entry) -> String {
        let context: String = cellContext(row)
        if entry.cell.hasUnverifiedFormat {
            return "\(context)، صيغة آخر قراءة غير مؤكدة، لم تدخل في أفضل إشارة"
        }
        return "\(context)، صيغة PCI غير مؤكدة، القفل غير متاح والقياسات محسوبة"
    }
    @ViewBuilder private func historyWarningRow(_ row:CellRow,entry:NeighborLog.Entry) -> some View {
        if entry.cell.hasUnverifiedFormat {
            Text("صيغة آخر قراءة غير مؤكدة. لم تدخل في أفضل إشارة.").font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityLabel(historyWarningSpoken(row,entry:entry))
                .accessibilityIdentifier("cell-history-warning-\(row.id)")
        } else if entry.cell.pciRadixAmbiguous {
            Text("صيغة PCI غير مؤكدة؛ القفل غير متاح، والقياسات محسوبة.").font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityLabel(historyWarningSpoken(row,entry:entry))
                .accessibilityIdentifier("cell-history-warning-\(row.id)")
        }
    }
    private func historyTimeSpoken(_ row:CellRow,title:String,date:Date) -> String {
        let context: String = cellContext(row)
        let time: String = FixtureClock.display(date)
            .formatted(date:.omitted,time:.shortened)
        return "\(title)، \(context)، \(time)"
    }
    private func historyTimeRow(_ row:CellRow,title:String,date:Date) -> some View {
        let spoken: String = historyTimeSpoken(row,title:title,date:date)
        return LabeledContent(title) {
            Text(FixtureClock.display(date),style:.time)
        }.font(.caption)
            .accessibilityElement(children:.combine)
            .accessibilityLabel(spoken)
    }
    private func historyBestSpoken(_ row:CellRow,entry:NeighborLog.Entry) -> String {
        let context: String = cellContext(row)
        let rsrpName: String = SignalMetric.rsrp.spokenName
        let rsrqName: String = SignalMetric.rsrq.spokenName
        let rsrpValue: String = entry.bestRSRP.map(technicalNumber) ?? "غير متاح"
        let rsrqValue: String = entry.bestRSRQ.map(technicalNumber) ?? "غير متاح"
        let rsrp: String = messiBidiIsolate(rsrpValue)
        let rsrq: String = messiBidiIsolate(rsrqValue)
        return "\(context)، أفضل \(rsrpName) \(rsrp) ديسيبل ميلي واط، وأفضل \(rsrqName) \(rsrq) ديسيبل"
    }
    private func historyBestRow(_ row:CellRow,entry:NeighborLog.Entry) -> some View {
        let spoken: String = historyBestSpoken(row,entry:entry)
        let visible: String = bestSignalText(entry)
        return LabeledContent("أفضل RSRP / RSRQ") {
            Text(visible)
                .monospacedDigit().environment(\.layoutDirection,.leftToRight)
        }.font(.caption)
            .accessibilityElement(children:.combine)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier("cell-best-signal-\(row.id)")
    }
    private func historyReadingSpoken(_ row:CellRow,time:Date) -> String {
        let context: String = cellContext(row)
        let stamp: String = FixtureClock.display(time)
            .formatted(date:.omitted,time:.shortened)
        return "وقت قراءة \(context)، \(stamp)"
    }
    private func historyReadingRow(_ row:CellRow,time:Date) -> some View {
        let spoken: String = historyReadingSpoken(row,time:time)
        return Text(FixtureClock.display(time),style:.time)
            .font(.caption).foregroundStyle(.secondary)
            .accessibilityLabel(spoken)
    }
    @ViewBuilder private func cellCardHistory(_ row:CellRow) -> some View {
        if section == 3, let entry = store.neighborLog.entry(for:row.id) {
            historyWarningRow(row,entry:entry)
            historyTimeRow(row,title:"أول ظهور",date:entry.first)
            historyTimeRow(row,title:"آخر ظهور",date:entry.last)
            historyBestRow(row,entry:entry)
        } else if let time = row.time {
            historyReadingRow(row,time:time)
        }
    }
    private func cellCardMetrics(_ row:CellRow,tint:Color) -> some View {
            let metrics: [SignalMetric] = metricOptions
            let starts: [Int] = Array(stride(from:0,to:metrics.count,by:2))
            let context: String = cellContext(row)
            // At most four fixed metrics: eager rows so every
            // tile exists before scrolling.
            return VStack(spacing:8) {
                ForEach(starts,id:\.self) { start in
                    HStack(spacing:8) {
                        ForEach(metrics[start..<min(start+2,metrics.count)],id:\.self) { key in
                            metricTile(key,row.metrics[key],tint,context:context,identifier:"cell-metric-\(row.id)-\(key.rawValue)")
                        }
                        if metrics.count - start == 1 {
                            Color.clear.frame(maxWidth:.infinity)
                        }
                    }
                }
            }
    }
    private func neighborWarningSpoken(_ row:CellRow,neighbor:NeighborCell) -> String {
        let context: String = cellContext(row)
        let warning: String = neighborWarningText(neighbor)
        return "\(context)، \(warning)"
    }
    private var nrLockNoteText: String {
        store.capabilities.nrCell ? "قفل 5G من خدمات ← قفل الخلية"
            : "قفل خلية 5G غير مؤكد في هذا الفيرموير"
    }
    private func nrLockNoteSpoken(_ row:CellRow) -> String {
        let context: String = cellContext(row)
        let note: String = store.capabilities.nrCell
            ? "قفل 5G من خدمات، قفل الخلية"
            : "قفل خلية 5G غير مؤكد في هذا الفيرموير"
        return "\(context)، \(note)"
    }
    private func lockDisabled(_ row:CellRow,pci:Int,channel:Int) -> Bool {
        if !store.canApply { return true }
        if pci == 0 && channel == 0 { return true }
        return section == 1 && !store.canLockNeighbor(row.id)
    }
    @ViewBuilder private func cellCardFooter(_ row:CellRow,tint:Color) -> some View {
            if section == 1, let neighbor = store.displayedNeighbor(row.id),
               neighbor.hasUnverifiedFormat || neighbor.pciRadixAmbiguous
                || (neighbor.rsrp == nil && neighbor.rsrq == nil) {
                Text(neighborWarningText(neighbor))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityLabel(neighborWarningSpoken(row,neighbor:neighbor))
                    .accessibilityIdentifier("cell-neighbor-warning-\(row.id)")
            }
            if row.generation == 4, section < 2, row.band != nil, store.capabilities.lteCell,
               let id = store.connected?.id, let p = row.pci, let ch = row.channel {
                Button {
                    guard section != 1 || store.canLockNeighbor(row.id) else { return }
                    pending = AdvancedRequest(router:id,epoch:store.epoch,command:.lteCell(p,ch,false),
                                              observedLTE:section == 0 ? row.id : nil,
                                              observedNeighbor:section == 1 ? row.id : nil)
                } label: {
                    Label("قفل الخلية",systemImage:"lock").font(.subheadline.weight(.semibold))
                        .frame(maxWidth:.infinity,minHeight:46)
                }.buttonStyle(.bordered).tint(tint)
                    .accessibilityLabel("قفل الخلية PCI \(p) قناة \(ch)")
                    .accessibilityHint(lockHint(row,pci:p,channel:ch))
                    .accessibilityIdentifier("cell-lock-\(row.id)")
                    .disabled(lockDisabled(row,pci:p,channel:ch))
                if lockDisabled(row,pci:p,channel:ch) {
                    Text(lockHint(row,pci:p,channel:ch)).font(.caption)
                        .foregroundStyle(MessiDesign.warning)
                        .fixedSize(horizontal:false,vertical:true)
                }
            } else if row.generation == 5 {
                Text(nrLockNoteText)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityLabel(nrLockNoteSpoken(row))
                    .accessibilityIdentifier("cell-5g-lock-note-\(row.id)")
            }
    }
    private func cellCard(_ row:CellRow,best:Bool) -> some View {
        let tint: Color = row.generation == 5 ? MessiDesign.nr : MessiDesign.lte
        let surfaceTint: Color = best ? MessiDesign.accent : tint
        return VStack(alignment:.leading,spacing:12) {
            cellCardHeader(row,best:best,tint:tint)
            cellCardHistory(row)
            cellCardMetrics(row,tint:tint)
            cellCardFooter(row,tint:tint)
        }.surface(tint:surfaceTint)
    }

    private func lockHint(_ row:CellRow,pci:Int,channel:Int) -> String {
        if pci == 0 && channel == 0 {
            return "غير متاح: PCI والقناة صفران، فلا هوية خلية صالحة للقفل."
        }
        if let reason = applyBlockReason { return "غير متاح الآن: " + reason }
        if section == 1 && !store.canLockNeighbor(row.id) {
            if let neighbor = store.displayedNeighbor(row.id), !neighbor.isLockable {
                return "غير متاح: " + neighborWarningText(neighbor) + " لهذه الخلية."
            }
            guard let reading = store.neighborReading else {
                return "غير متاح: لا قراءة جوار مؤكدة بعد."
            }
            if reading.state != .available || !reading.isFresh(at:Date()) {
                return "غير متاح: قراءة الجوار ليست حديثة ومؤكدة؛ أعد قراءة الجوار."
            }
            return "غير متاح: قراءة الجوار الحالية لا تؤكد قابلية قفل هذه الخلية."
        }
        return "يطلب تأكيدًا قبل قفل هذه الخلية."
    }
    private func metricTile(_ metric:SignalMetric,_ value:Double?,_ tint:Color,
                            context:String,identifier:String) -> some View {
        let fraction: Double = metricFraction(metric,value)
        let verdict: String = tileVerdict(value:value,fraction:fraction)
        let verdictColor: Color = value == nil ? Color.secondary : tint
        let valueText: String = value.map(technicalNumber) ?? "—"
        let spokenValue: String = value.map {
            messiBidiIsolate(technicalNumber($0)) + " " + metric.spokenUnit + "، " + verdict
        } ?? "غير متاح"
        let spokenLabel: String = context + "، " + metric.spokenName
        return VStack(alignment:.leading,spacing:3) {
            Text(metric.rawValue).font(.caption2.bold()).foregroundStyle(.secondary)
            HStack(alignment:.firstTextBaseline,spacing:3) {
                Text(valueText).font(.headline.monospacedDigit())
                Text(metric.unit).font(.caption2).foregroundStyle(.secondary)
            }.environment(\.layoutDirection,.leftToRight)
            ProgressView(value:fraction).tint(tint)
                .environment(\.layoutDirection,.leftToRight)
                .accessibilityHidden(true)
            Text(verdict)
                .font(.caption2.weight(.semibold)).foregroundStyle(verdictColor)
                .fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            .background(MessiDesign.tile,in:RoundedRectangle(cornerRadius:13))
            .overlay(RoundedRectangle(cornerRadius:13).stroke(tint.opacity(0.55),lineWidth:1.2))
            .accessibilityElement(children:.combine)
            .accessibilityLabel(spokenLabel)
            .accessibilityValue(spokenValue)
            .accessibilityIdentifier(identifier)
    }
    private func tileVerdict(value:Double?,fraction:Double) -> String {
        guard value != nil else { return "غير متاح" }
        if fraction > 0.66 { return "ممتاز" }
        if fraction > 0.4 { return "جيد" }
        if fraction > 0.2 { return "متوسط" }
        return "ضعيف"
    }
    private func metricFraction(_ metric:SignalMetric,_ value:Double?) -> Double {
        guard let value else { return 0 }
        let lo: Double, hi: Double
        switch metric {
        case .rsrp: lo = -125; hi = -75
        case .sinr: lo = -5; hi = 25
        case .rsrq: lo = -20; hi = -5
        case .rssi: lo = -110; hi = -50
        }
        return min(1,max(0,(value - lo) / (hi - lo)))
    }
}

