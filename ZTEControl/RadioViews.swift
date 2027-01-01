import SwiftUI
import Charts

private func reading(_ value:Double?) -> String {
    value.map(technicalNumber) ?? "—"
}

struct DiagnosticReportView: View {
    @ObservedObject var store: RouterStore
    private var connectionLabel: String {
        if store.connected == nil { return "غير متصل بالراوتر" }
        if let reason = store.readOnlyReason { return reason }
        if store.lastUpdate == nil { return "بانتظار قراءة موثوقة" }
        return store.readingFresh ? "متصل" : "قراءة سابقة"
    }

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            MessiSectionHeader(title:"حالة الاتصال والقراءة",icon:"stethoscope",tint:MessiDesign.accent)
            Label(connectionLabel,systemImage:"wifi")
                .font(.subheadline)
                .accessibilityIdentifier("diagnostic-connection")
            if let date = store.lastReliableRead {
                LabeledContent("آخر قراءة موثوقة") {
                    Text(date,style:.time).monospacedDigit().environment(\.layoutDirection,.leftToRight)
                }.font(.footnote)
            }
            if let event = store.diagnosticReport.events.first {
                Text(event.operation.rawValue + " · " + event.state.rawValue)
                    .font(.footnote).foregroundStyle(.secondary)
                DisclosureGroup("السجل المختصر") {
                    ForEach(store.diagnosticReport.events) { item in
                        LabeledContent(item.operation.rawValue) {
                            VStack(alignment:.trailing,spacing:2) {
                                Text(item.state.rawValue)
                                Text(item.time,style:.time).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }.font(.footnote).padding(.vertical,5)
                    }
                    ShareLink(item:store.diagnosticReport.summary) {
                        Label("مشاركة تقرير منقّح",systemImage:"square.and.arrow.up").frame(minHeight:44)
                    }.accessibilityIdentifier("share-diagnostic-report")
                    Text("يتضمن التقرير نوع العملية والوقت والنتيجة فقط.").font(.caption).foregroundStyle(.secondary)
                }.font(.subheadline)
            }
        }.surface(tint:MessiDesign.accent)
    }
}

struct HomeActions: View {
    @ObservedObject var store: RouterStore
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = Array(repeating:GridItem(.flexible(),spacing:6),count:typeSize.isAccessibilitySize ? 1 : 3)
        return LazyVGrid(columns:columns,spacing:6) {
            Button { store.tab = MessiTab.settings.rawValue } label: { tile("الجهاز","info.circle") }
                .accessibilityLabel("معلومات الجهاز").accessibilityIdentifier("band-device")
            NavigationLink { SpeedView(store:store) } label: { tile("السرعة","speedometer") }
                .accessibilityLabel("السرعة والألعاب").accessibilityIdentifier("band-speed")
            NavigationLink { AimingView(store:store) } label: { tile("التوجيه",MessiDesign.Symbol.antenna) }
                .accessibilityLabel("توجيه الأنتينا").accessibilityIdentifier("band-aim")
        }.buttonStyle(.plain)
    }

    private func tile(_ text:String,_ icon:String) -> some View {
        ViewThatFits(in:.horizontal) {
            Label(text,systemImage:icon).fixedSize()
            Text(text).fixedSize(horizontal:false,vertical:true)
        }.font(.subheadline.weight(.medium)).foregroundStyle(MessiDesign.accent)
            .frame(maxWidth:.infinity,minHeight:44).padding(.horizontal,4)
            .background(MessiDesign.panel,in:RoundedRectangle(cornerRadius:10))
    }
}

private struct SpeedView: View {
    @ObservedObject var store:RouterStore
    var body: some View {
        ScrollView {
            VStack(spacing:14) {
                TrafficCard(meter:store.traffic,fresh:store.readingFresh,reset:store.resetPeaks)
                GamingView(store:store)
            }.padding()
        }.navigationTitle("السرعة والألعاب").background(MessiDesign.canvas)
    }
}

private struct CarrierHeader: View {
    let cell: MeasuredCell
    private var color: Color { cell.nr ? MessiDesign.nr : MessiDesign.lte }
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Text(cell.title).font(.subheadline.bold().monospacedDigit()).foregroundStyle(color)
                .environment(\.layoutDirection,.leftToRight)
                .accessibilityIdentifier("aim-header-" + (cell.nr ? "5G" : "4G") + (cell.secondary ? "-" + cell.id : ""))
            Text((cell.secondary ? "ثانوي" : "رئيسي") + (cell.active ? " · نشط" : " · لم يتأكد النشاط") +
                 " · " + (cell.bandwidth.map { reading($0) + " MHz" } ?? "العرض غير متاح"))
                .font(.caption)
            if !cell.secondary, !cell.nr, let tower = TowerIdentity(hex:cell.cellID) {
                Text("المحطة \(tower.eNodeB) · القطاع \(tower.sector)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct CarrierList: View {
    @ObservedObject var store:RouterStore
    private var cells: [MeasuredCell] { MeasuredCell.current(store.fields) }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                if !cells.isEmpty && !store.readingFresh {
                    Text("قراءة سابقة · القيم أدناه ليست لحظية").font(.caption).foregroundStyle(.orange)
                }
                if cells.isEmpty { Text("لا توجد قراءة حالية للحوامل").surface() }
                ForEach(cells) { cell in
                    VStack(alignment:.leading,spacing:12) {
                        CarrierHeader(cell:cell)
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:70))],spacing:12) {
                            ForEach(SignalMetric.allCases,id:\.self) { metric in
                                let value = cell.metrics[metric]
                                VStack(spacing:4) {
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
                                }.accessibilityElement(children:.combine)
                            }
                        }
                    }.surface(tint:cell.nr ? MessiDesign.nr : MessiDesign.lte)
                }
            }.padding()
        }.background(MessiDesign.canvas).navigationTitle("قراءات الحوامل")
    }
}

struct AimingView: View {
    @ObservedObject var store:RouterStore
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
    var body: some View {
        let history = DashboardFixture.enabled ? DashboardFixture.log : store.cellLog
        let cells: [MeasuredCell] = aimCells
        let primary: MeasuredCell? = aimPrimary
        return ScrollView {
            VStack(alignment:.leading,spacing:14) {
                MessiScreenHeader(title:"توجيه الأنتينا")
                hero(primary)
                guidance
                Text("نافذة القياس").font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Picker("نافذة القياس",selection:$seconds) {
                    ForEach([10,30,60],id:\.self) { Text("\($0) ث").tag($0) }
                }.pickerStyle(.segmented).frame(minHeight:44)
                    .accessibilityLabel("نافذة القياس")
                Toggle("إظهار الحوامل الثانوية",isOn:$secondaries)
                if DashboardFixture.enabled {
                    Text("معاينة محلية · بيانات تجريبية").font(.caption).foregroundStyle(.secondary)
                }
                if cells.isEmpty {
                    Text("بانتظار قراءة من الراوتر").accessibilityIdentifier("aim-empty").surface()
                } else if !DashboardFixture.enabled && !store.readingFresh {
                    Text("قراءة سابقة · القيم أدناه ليست لحظية").font(.caption).foregroundStyle(.orange)
                }
                ForEach(cells) { cell in
                    VStack(alignment:.leading,spacing:12) {
                        CarrierHeader(cell:cell)
                        if !cell.identified {
                            Text("حقول مطلوبة لربط القراءات · " + missingIdentityFields(cell)).font(.caption)
                        }
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:126))],spacing:10) {
                            ForEach(SignalMetric.allCases,id:\.self) { metric in
                                SignalPlot(metric:metric,value:cell.metrics[metric],
                                           series:history.series(cell,metric,window:Double(seconds)),
                                           color:cell.nr ? MessiDesign.nr : MessiDesign.lte,nr:cell.nr,
                                           suffix:cell.secondary ? "-" + cell.id : "")
                            }
                        }
                    }.surface(tint:cell.nr ? MessiDesign.nr : MessiDesign.lte)
                }
                Text("حرّك الراوتر ببطء وقارن القراءات. السهم يوضح الفرق عن القراءة السابقة، ولا يحدد اتجاه البرج. ينقطع الرسم إذا غابت القراءة أو تغيّرت الخلية.")
                    .font(.footnote).foregroundStyle(.secondary)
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

    private func hero(_ cell:MeasuredCell?) -> some View {
        let rsrp = cell?.metrics[.rsrp]
        let sinr = cell?.metrics[.sinr]
        let tint: Color = (cell?.nr ?? false) ? MessiDesign.nr : MessiDesign.lte
        let quality: String? = heroQuality(rsrp)
        let fresh: Bool = store.readingFresh || DashboardFixture.enabled
        let startDisabled: Bool = (cell == nil || !fresh) && !aiming
        let hint: String = heroHint(fresh:fresh)
        let summary = VStack(alignment:.leading,spacing:6) {
                    HStack(spacing:8) {
                        Text(fresh ? "قوة الإشارة الآن" : "قوة الإشارة في آخر قراءة").font(.subheadline.weight(.semibold))
                        if fresh {
                            MessiStatusPill(text:"مباشر",tint:tint,spoken:"قوة إشارة مباشرة")
                        }
                        if let quality {
                            MessiStatusPill(text:quality,tint:tint,spoken:"جودة الإشارة " + quality)
                        }
                    }
                    Text(rsrp.map(technicalNumber) ?? "—")
                        .font(.system(.largeTitle,design:.rounded).bold())
                        .foregroundStyle(tint).environment(\.layoutDirection,.leftToRight)
                        .accessibilityLabel("قوة الإشارة RSRP " + (rsrp.map { technicalNumber($0) + " dBm" } ?? "غير متاحة")
                            + (cell?.band.map { "، التردد " + $0 } ?? ""))
                        .accessibilityIdentifier("aim-hero-rsrp")
                    Text("dBm · RSRP" + (cell.map { " · " + ($0.band ?? "") } ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                        .environment(\.layoutDirection,.leftToRight)
                        .accessibilityHidden(true)
                    if let bestRSRP {
                        Text("أفضل قراءة منذ بدء التتبّع: " + technicalNumber(bestRSRP) + " dBm")
                            .font(.caption.weight(.semibold)).foregroundStyle(MessiDesign.accent)
                    }
        }
        let gauge = ZStack {
                    Circle().trim(from:0,to:0.75)
                        .stroke(Color.white.opacity(0.14),
                                style:StrokeStyle(lineWidth:10,lineCap:.round))
                        .rotationEffect(.degrees(135))
                    Circle().trim(from:0,to:0.75 * gaugeFraction(rsrp))
                        .stroke(LinearGradient(colors:[MessiDesign.lte,MessiDesign.nr],
                                               startPoint:.leading,endPoint:.trailing),
                                style:StrokeStyle(lineWidth:10,lineCap:.round))
                        .rotationEffect(.degrees(135))
                    VStack(spacing:2) {
                        Image(systemName:"cellularbars").foregroundStyle(tint)
                        Text("RSRP").font(.caption2.bold()).foregroundStyle(.secondary)
                        Text(rsrp.map(technicalNumber) ?? "—")
                            .font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                        Text("dBm").font(.caption2).foregroundStyle(.secondary)
                    }.environment(\.layoutDirection,.leftToRight)
        }.frame(width:128,height:128).accessibilityHidden(true)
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
            HStack(spacing:10) {
                aimStat("RSRP",rsrp,"dBm",MessiDesign.lte).accessibilityHidden(true)
                aimStat("SINR",sinr,"dB",MessiDesign.nr)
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
                .accessibilityIdentifier("aim-start-stop")
            Text(hint)
                .font(.caption).foregroundStyle(.secondary)
        }.glowCard(tint:tint)
    }
    private func heroQuality(_ rsrp:Double?) -> String? {
        guard let rsrp else { return nil }
        if rsrp >= -80 { return "ممتازة" }
        if rsrp >= -95 { return "جيدة" }
        if rsrp >= -110 { return "متوسطة" }
        return "ضعيفة"
    }
    private func heroHint(fresh:Bool) -> String {
        if !fresh { return "بانتظار قراءة حديثة قبل بدء التوجيه." }
        if aiming { return "جارٍ تتبّع القراءات القادمة من الراوتر؛ حرّك الأنتينا ببطء وقارن." }
        return "ستُقارن القراءات أثناء تحريك الجهاز لتثبيته عند أفضل قراءة مستقرة."
    }
    private func gaugeFraction(_ value:Double?) -> Double {
        guard let value else { return 0.02 }
        return min(1,max(0.02,(value + 125) / 50))
    }
    private func aimStat(_ title:String,_ value:Double?,_ unit:String,_ tint:Color) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            HStack(alignment:.firstTextBaseline,spacing:4) {
                Text(value.map(technicalNumber) ?? "—").font(.title2.bold().monospacedDigit())
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }.environment(\.layoutDirection,.leftToRight)
            ProgressView(value:title == "SINR" ? min(1,max(0,((value ?? -5) + 5) / 30)) : gaugeFraction(value)).tint(tint)
                .environment(\.layoutDirection,.leftToRight)
                .accessibilityHidden(true)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(12)
            .background(MessiDesign.tile,in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).stroke(tint.opacity(0.6),lineWidth:1.2))
    }
    private var guidance: some View {
        VStack(alignment:.leading,spacing:10) {
            MessiSectionHeader(title:"حرّك الأنتينا ببطء",icon:"hand.tap",tint:MessiDesign.nr)
            Text("دوّر الجهاز يمينًا ويسارًا ببطء، وتوقف ثواني عند كل وضع حتى تستقر القراءة، ثم قارن RSRP وSINR معًا لا رقمًا واحدًا. أعلى RSRP (الأقرب إلى الصفر) مع SINR أعلى هو الأفضل عادة. لا يحدد هذا اتجاه البرج ولا يرسم خريطة؛ هو مقارنة قراءات فقط أثناء تحريكك الجهاز.")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
            ForEach(Array(["وجّه الأنتينا ببطء وتوقف عند كل وضع","راقب تغيّر RSRP وSINR حتى تستقر القراءة","ثبّت الجهاز عند أفضل قراءة مستقرة"].enumerated()),id:\.offset) { index,step in
                HStack(spacing:10) {
                    Text(String(index + 1)).font(.caption.bold()).foregroundStyle(.black)
                        .frame(width:24,height:24).background(MessiDesign.accent,in:Circle())
                    Text(step).font(.subheadline.weight(.medium))
                }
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
    private var trend: String {
        guard let delta = series.delta else { return "بانتظار قياس" }
        if delta == 0 { return "ثابت" }
        return (delta > 0 ? "↑ تحسّن " : "↓ تراجع ") + reading(abs(delta)) + " dB"
    }
    private var plot: some View {
        Chart(series.points) { p in
            LineMark(x:.value("الوقت",p.id),y:.value(metric.rawValue,p.value)).foregroundStyle(color)
            PointMark(x:.value("الوقت",p.id),y:.value(metric.rawValue,p.value)).foregroundStyle(color).symbolSize(12)
        }.chartYScale(domain:.automatic(includesZero:false))
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .frame(height:54).environment(\.layoutDirection,.leftToRight)
            .accessibilityLabel("عينات " + metric.rawValue)
            .accessibilityIdentifier("aim-plot-" + (nr ? "5G" : "4G") + "-" + metric.rawValue + suffix)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            Text(metric.rawValue + " · " + metric.unit).font(.caption.bold())
            if let value {
                Text(technicalNumber(value) + " " + metric.unit)
                    .font(.title3.bold().monospacedDigit()).foregroundStyle(color)
                    .environment(\.layoutDirection,.leftToRight)
                    .accessibilityLabel(metric.rawValue)
                    .accessibilityValue(technicalNumber(value) + " " + metric.unit)
                if series.points.count > 1 {
                    plot
                }
                if let best = series.best {
                    Text("الأفضل \u{2066}\(technicalNumber(best)) \(metric.unit)\u{2069}").font(.caption)
                }
                Text(trend).font(.caption2)
            } else {
                Text("غير متاح").foregroundStyle(.secondary).accessibilityIdentifier((nr ? "aim-nr-missing-" : "aim-missing-") + metric.rawValue + suffix)
            }
        }.padding(10).frame(maxWidth:.infinity,minHeight:154,alignment:.topLeading)
            .background(MessiDesign.canvas,in:RoundedRectangle(cornerRadius:14))
    }
}

struct NeighborControls: View {
    @ObservedObject var store: RouterStore

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            if let until = store.scanUntil {
                HStack {
                    ProgressView()
                    Text(until,style:.timer).monospacedDigit()
                    Spacer()
                    Button { store.finishScan() } label: {
                        Text("إيقاف").frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                    }
                }
            } else {
                Button("قراءة الجوار (18 ثانية)") { store.startScan() }
                    .buttonStyle(.bordered).frame(minHeight:44).disabled(!store.canScanNeighbors)
                    .accessibilityIdentifier("read-neighbors")
            }
            TimelineView(.periodic(from:.now,by:2)) { context in
                Text(status(at:context.date)).font(.footnote).accessibilityIdentifier("neighbor-reading-state")
            }
            if let time = store.neighborReading?.time {
                Label { Text(FixtureClock.display(time),style:.time) } icon: { Image(systemName:"clock") }
                    .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("neighbor-reading-time")
            }
            Text("تجمع القراءة ما يبلّغ عنه الراوتر عن LTE، دون تغيير الترددات أو قطع الاتصال.").font(.caption)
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
    var body: some View {
        let visibleRows: [CellRow] = rows
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:14) {
                MessiScreenHeader(title:section == 0 ? "الخلايا الحالية" : section == 1 ? "الخلايا المجاورة" : "سجل الخلايا")
                summary(visibleRows)
                filterChips
                Text("القائمة").font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Picker("القائمة",selection:listSelection) {
                    Text("الحالية").tag(0)
                    Text("المجاورة").tag(1)
                    Text("السجل").tag(2).accessibilityIdentifier("cells-list-history")
                }.pickerStyle(.segmented).frame(minHeight:44)
                    .accessibilityLabel("القائمة")
                if section == 2 || section == 3 {
                    Text("نوع السجل").font(.subheadline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Picker("نوع السجل",selection:$section) {
                        Text("الخلايا المتصلة").tag(2)
                        Text("الجوار المبلّغ عنه").tag(3).accessibilityIdentifier("cells-history-neighbors")
                    }.pickerStyle(.segmented).frame(minHeight:44)
                        .accessibilityLabel("نوع السجل")
                        .accessibilityIdentifier("cell-history-source")
                }
                HStack {
                    Picker("الإشارة",selection:$metric) {
                        ForEach(metricOptions,id:\.self) {
                            Text($0.rawValue).tag($0)
                        }
                    }.pickerStyle(.menu).frame(minHeight:44).accessibilityLabel("الإشارة")
                    if section > 0 {
                        Picker("الترتيب",selection:$recentFirst) {
                            Text("أقوى إشارة").tag(false)
                            Text("الأحدث").tag(true)
                        }.pickerStyle(.menu).frame(minHeight:44).accessibilityLabel("الترتيب")
                    }
                }.onChange(of:section) { value in
                    if (value == 1 || value == 3) && metric != .rsrp && metric != .rsrq { metric = .rsrp }
                    // The neighbor list has no 5G chip; a 5G filter
                    // carried over from "current" would empty it
                    // with no visible way to clear it.
                    if value == 1 && generation == 5 { generation = 0 }
                }
                Toggle("إخفاء الخلايا دون " + metric.rawValue,isOn:$onlyMeasured).font(.subheadline)
                if section == 1 {
                    NeighborControls(store:store).surface(tint:MessiDesign.nr)
                    if store.scanUntil != nil || store.scanEvidenceFresh {
                        Text("نتائج الفحص · \(store.neighbors.count)").font(.footnote)
                            .accessibilityIdentifier("neighbor-scan-results")
                    }
                }
                if section == 2 { Text("آخر ظهور لأحدث 128 خلية نشطة كحد أقصى ضمن آخر 120 قراءة.").font(.caption) }
                if section == 3 { Text("آخر 256 خلية جوار كحد أقصى رصدها الراوتر خلال هذا الاتصال.").font(.caption) }
                if section < 2 && store.capabilities.lteCell, let id = store.connected?.id {
                    Button {
                        pending = AdvancedRequest(router:id,epoch:store.epoch,command:.lteCell(0,0,true))
                    } label: {
                        Text("إلغاء قفل 4G").frame(minHeight:44).contentShape(Rectangle())
                    }.disabled(!store.canApply)
                    if !store.advancedResult.isEmpty { Text(store.advancedResult).font(.footnote) }
                    if let command = store.lastAdvancedCommand { Text(command.readback(store.fields)).font(.caption) }
                }
                if visibleRows.isEmpty { Text("لا توجد بيانات مطابقة").surface(tint:MessiDesign.warning) }
                ForEach(Array(visibleRows.enumerated()),id:\.element.id) { index,row in
                    cellCard(row,best:index == 0 && !(recentFirst && section > 0) && row.metrics[metric] != nil && (section >= 2 || store.readingFresh))
                }
                if !store.capabilities.lteCell {
                    Text(store.capabilities.inspected ? "قفل الخلية غير مؤكد في هذا الفيرموير." : "لإتاحة القفل عند دعمه، افحص توافق الفيرموير من قسم «التحكم بالراوتر» في شاشة خدمات.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.horizontal,16).padding(.top,8).padding(.bottom,32)
        }.navigationBarHidden(true).background(MessiDesign.canvas)
        .alert(item:$pending) { item in
            Alert(title:Text(item.command.title),message:Text(item.command.warning),
                  primaryButton:.destructive(Text("تأكيد")) { Task { await store.applyAdvanced(item.command,router:item.router,confirmedEpoch:item.epoch,observedLTE:item.observedLTE,observedNeighbor:item.observedNeighbor) } },
                  secondaryButton:.cancel(Text("إلغاء")))
        }
    }

    private func summary(_ visibleRows:[CellRow]) -> some View {
        let lte = visibleRows.filter { $0.generation == 4 }.count
        let nr = visibleRows.filter { $0.generation == 5 }.count
        return VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.center,spacing:10) {
                VStack(alignment:.leading,spacing:3) {
                    Text("عدد الخلايا المطابقة: \(visibleRows.count)").font(.title3.bold())
                    if let time = store.neighborReading?.time {
                        HStack(spacing:5) {
                            Text(section == 1 ? "آخر تحديث" : "آخر قراءة جوار").foregroundStyle(.secondary)
                            Text(FixtureClock.display(time),style:.time).monospacedDigit()
                        }.font(.caption)
                    } else {
                        Text(store.connected == nil ? "اتصل بالراوتر لقراءة الخلايا" : "من آخر قراءة مبلّغة")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if section < 2 && store.connected != nil && !store.readingFresh {
                        Text("قراءة سابقة · ليست لحظية").font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer()
                Button { if section == 1 { store.startScan() } else { section = 1 } } label: {
                    VStack(spacing:3) {
                        Image(systemName:"arrow.clockwise")
                        Text(section == 1 ? "فحص الجوار" : "المجاورة").font(.caption2.weight(.semibold))
                    }.frame(width:64,height:56)
                }.foregroundStyle(MessiDesign.accent)
                    .disabled(section == 1 && !store.canScanNeighbors)
                    .opacity(section == 1 && !store.canScanNeighbors ? 0.45 : 1)
                    .accessibilityIdentifier("cells-refresh")
                    .accessibilityHint(section == 1 && !store.canScanNeighbors
                        ? "غير متاح الآن: يحتاج اتصالًا مؤكدًا وقراءة حديثة وشبكة Wi-Fi محلية" : "")
            }
            HStack(spacing:8) {
                countPill("4G",lte,MessiDesign.lte)
                countPill("5G",nr,MessiDesign.nr)
                Spacer()
                Text("مرتبة حسب " + (recentFirst && section > 0 ? "الأحدث" : metric.rawValue))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.glowCard(tint:MessiDesign.accent)
    }
    private func countPill(_ title:String,_ count:Int,_ tint:Color) -> some View {
        HStack(spacing:6) {
            Text(title).font(.caption.bold().monospacedDigit()).foregroundStyle(.black)
                .padding(.horizontal,8).padding(.vertical,3)
                .background(tint,in:RoundedRectangle(cornerRadius:7))
                .environment(\.layoutDirection,.leftToRight)
            Text("\(count) خلايا").font(.caption.weight(.semibold))
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:8) {
                chip("الكل",generation == 0) { generation = 0 }
                if section != 1 { chip("5G",generation == 5) { generation = 5 } }
                chip("4G",generation == 4) { generation = 4 }
                chip("أفضل تغطية",metric == .rsrp && !recentFirst) { metric = .rsrp; recentFirst = false }
                chip("أقل تشويش",(metric == .sinr || metric == .rsrq) && !recentFirst) {
                    metric = (section == 1 || section == 3) ? .rsrq : .sinr; recentFirst = false
                }
            }.padding(.vertical,2)
        }
    }
    private func chip(_ title:String,_ selected:Bool,_ action:@escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:4) {
                if selected { Image(systemName:"checkmark").font(.caption.bold()) }
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
            }.foregroundStyle(selected ? Color.black : Color.white)
                .padding(.horizontal,16).frame(minHeight:44)
                .background(selected ? MessiDesign.accent : MessiDesign.tile,in:Capsule())
                .overlay(Capsule().stroke(selected ? Color.white.opacity(0.6) : MessiDesign.cardBorder,lineWidth:1))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func cellCard(_ row:CellRow,best:Bool) -> some View {
        let tint = row.generation == 5 ? MessiDesign.nr : MessiDesign.lte
        return VStack(alignment:.leading,spacing:12) {
            HStack(spacing:10) {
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
            }.accessibilityElement(children:.contain)
                .accessibilityIdentifier("cell-row-" + row.id)
            if section == 3, let entry = store.neighborLog.entry(for:row.id) {
                if entry.cell.hasUnverifiedFormat {
                    Text("صيغة آخر قراءة غير مؤكدة. لم تدخل في أفضل إشارة.").font(.caption).foregroundStyle(.orange)
                } else if entry.cell.pciRadixAmbiguous {
                    Text("صيغة PCI غير مؤكدة؛ القفل غير متاح، والقياسات محسوبة.").font(.caption).foregroundStyle(.orange)
                }
                LabeledContent("أول ظهور") { Text(entry.first,style:.time) }.font(.caption)
                LabeledContent("آخر ظهور") { Text(entry.last,style:.time) }.font(.caption)
                LabeledContent("أفضل RSRP / RSRQ") {
                    Text((entry.bestRSRP.map(technicalNumber) ?? "—") + " dBm / " +
                         (entry.bestRSRQ.map(technicalNumber) ?? "—") + " dB")
                        .monospacedDigit().environment(\.layoutDirection,.leftToRight)
                }.font(.caption)
            } else if let time = row.time { Text(FixtureClock.display(time),style:.time).font(.caption).foregroundStyle(.secondary) }
            let metrics: [SignalMetric] = metricOptions
            let columns: [GridItem] = metrics.count > 2
                ? [GridItem(.adaptive(minimum:76),spacing:8)]
                : Array(repeating:GridItem(.flexible(),spacing:8),count:metrics.count)
            LazyVGrid(columns:columns,spacing:8) {
                ForEach(metrics,id:\.self) { key in
                    metricTile(key,row.metrics[key],tint)
                }
            }
            if section == 1, let neighbor = store.displayedNeighbor(row.id),
               neighbor.hasUnverifiedFormat || neighbor.pciRadixAmbiguous
                || (neighbor.rsrp == nil && neighbor.rsrq == nil) {
                Text(neighbor.hasUnverifiedFormat ? "صيغة قراءة غير مؤكدة"
                     : neighbor.pciRadixAmbiguous ? "صيغة PCI غير مؤكدة؛ القفل غير متاح"
                     : "قياسات غير مؤكدة")
                    .font(.caption).foregroundStyle(.secondary)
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
                    .disabled(!store.canApply || (p == 0 && ch == 0) || (section == 1 && !store.canLockNeighbor(row.id)))
            } else if row.generation == 5 {
                Text(store.capabilities.nrCell ? "قفل 5G من خدمات ← قفل الخلية"
                     : "قفل خلية 5G غير مؤكد في هذا الفيرموير")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.surface(tint:best ? MessiDesign.accent : tint)
    }

    private func metricTile(_ metric:SignalMetric,_ value:Double?,_ tint:Color) -> some View {
        let fraction: Double = metricFraction(metric,value)
        let verdict: String = tileVerdict(value:value,fraction:fraction)
        let verdictColor: Color = value == nil ? Color.secondary : tint
        return VStack(alignment:.leading,spacing:3) {
            Text(metric.rawValue).font(.caption2.bold()).foregroundStyle(.secondary)
            HStack(alignment:.firstTextBaseline,spacing:3) {
                Text(value.map(technicalNumber) ?? "—").font(.headline.monospacedDigit())
                Text(metric.unit).font(.caption2).foregroundStyle(.secondary)
            }.environment(\.layoutDirection,.leftToRight)
            ProgressView(value:fraction).tint(tint)
                .environment(\.layoutDirection,.leftToRight)
                .accessibilityHidden(true)
            Text(verdict)
                .font(.caption2.weight(.semibold)).foregroundStyle(verdictColor)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
            .background(MessiDesign.tile,in:RoundedRectangle(cornerRadius:13))
            .overlay(RoundedRectangle(cornerRadius:13).stroke(tint.opacity(0.55),lineWidth:1.2))
            .accessibilityElement(children:.combine)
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

struct GamingView: View {
    @ObservedObject var store:RouterStore
    @State private var label = ""
    @State private var showClear = false
    @State private var selected: UUID?
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            MessiSectionHeader(title:"قياس اتصال الألعاب",icon:"gamecontroller",tint:MessiDesign.accent)
            TextField("وصف التجربة مثل قرب النافذة",text:$label)
                .textFieldStyle(.roundedBorder).disabled(store.probing)
            Text("يبدأ القياس بطلبك عبر Wi-Fi إلى 1.1.1.1. يقيس ICMP زمن الرد وTCP إنشاء الاتصال على المنفذ 443. الوجهة ليست خادم اللعبة.")
                .font(.caption).foregroundStyle(.secondary)
            if store.probing {
                ProgressView(value:Double(store.probeSamples.count),total:10)
                Button("إيقاف الاختبار") { store.stopProbe() }
            } else {
                HStack {
                    Button("Ping / ICMP") { selected = nil; store.runProbe(.icmp,label:label) }
                    Button("TCP") { selected = nil; store.runProbe(.tcp,label:label) }
                }.buttonStyle(.bordered).controlSize(.large).disabled(!store.ready)
            }
            if let reason = probeLockReason {
                Text(reason).font(.caption).foregroundStyle(.orange).accessibilityIdentifier("probe-lock-reason")
            }
            Text(store.probeKind.rawValue + " · " + stats(ProbeSummary(samples:store.probeSamples))).font(.footnote)
            if !store.probeMessage.isEmpty { Text(store.probeMessage).foregroundStyle(.orange).font(.caption) }
            if let current = store.gameRecords.first(where:{ $0.id == selected }) ?? store.gameRecords.first {
                comparison(current)
            }
        }.surface(tint:MessiDesign.accent).confirmationDialog("مسح الاختبارات المحفوظة؟",isPresented:$showClear) {
            Button("مسح",role:.destructive) { store.clearGames(); selected = nil }
        }
    }
    private var probeLockReason: String? {
        guard !store.ready, !store.probing else { return nil }
        if store.connected == nil { return "اتصل بالراوتر أولًا لبدء قياس Ping/TCP." }
        if !store.wifiAvailable { return "يلزم اتصال Wi-Fi بالراوتر لبدء قياس Ping/TCP." }
        if let reason = store.readOnlyReason { return reason + "؛ يلزم تأكيد الجلسة لبدء القياس." }
        if !store.targetVerified { return "لم يتأكد طراز الراوتر بعد؛ القياس مقفل حتى التأكيد." }
        if store.busy { return "عملية جارية الآن؛ انتظر انتهاءها لبدء القياس." }
        return "بانتظار قراءة حديثة من الراوتر لبدء قياس Ping/TCP."
    }
    private func measurementTitle(_ record:GameRecord) -> String {
        "\(record.kind.rawValue) · \(record.target) · \(record.samples.count) محاولات"
    }
    private func comparison(_ current:GameRecord) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Divider()
            MessiSectionHeader(title:"مقارنة محلية",icon:"chart.bar",tint:MessiDesign.accent)
            Text(verbatim:measurementTitle(current))
                .font(.subheadline.monospacedDigit())
            Text("نفس الوجهة والطريقة وعدد المحاولات والوضع والحوامل. الترتيب حسب أقل انتهاء للمهلة ثم زمن الرد ثم التذبذب.")
                .font(.caption).foregroundStyle(.secondary)
            if current.context?.verified != true {
                Text("بيانات الحوامل لهذه النتيجة غير مؤكدة. تبقى العينات في السجل.").font(.footnote)
            }
            ForEach(current.ranked(store.gameRecords).prefix(5)) { row in
                VStack(alignment:.leading) {
                    Text(name(row)).font(.subheadline.bold()).foregroundStyle(MessiDesign.accent)
                    Text(stats(row.summary)).font(.caption)
                }
            }
            DisclosureGroup("السجل على هذا الجهاز") {
                ForEach(store.gameRecords) { row in
                    VStack(alignment:.leading,spacing:6) {
                        Button(name(row)) { selected = row.id }
                        Text(row.kind.rawValue + " · " + row.target)
                        if let context = row.context {
                            Text(displayMode(context.mode))
                            Text(context.carriers.joined(separator:" · ")).environment(\.layoutDirection,.leftToRight)
                        }
                        Text(stats(row.summary))
                        Divider()
                    }.font(.caption).frame(maxWidth:.infinity,alignment:.leading)
                }
                Button("حذف نتائج الجهاز",role:.destructive) { showClear = true }
            }
        }
    }
    private func displayMode(_ stored:String) -> String {
        // Stored as raw firmware values so old records stay
        // comparable; translate only for display.
        let titles = ["WL_AND_5G":"تلقائي 4G/5G","4G_AND_5G":"تلقائي 4G/5G",
                      "NETWORK_auto":"تلقائي 4G/5G","LTE_AND_5G":"5G NSA",
                      "Only_5G":"5G SA فقط","Only_LTE":"4G فقط","Only_WCDMA":"3G فقط"]
        return stored.components(separatedBy:" · ")
            .map { titles[$0] ?? $0 }.joined(separator:" · ")
    }
    private func name(_ record:GameRecord) -> String {
        (record.label.isEmpty ? record.kind.rawValue : record.label) + " · " + record.date.formatted(date:.abbreviated,time:.standard)
    }
    private func stats(_ summary:ProbeSummary) -> String {
        let samples = "\(summary.samples.compactMap { $0 }.count)/\(summary.samples.count)"
        let rtt = "RTT " + reading(summary.average) + " ms"
        let jitter = "تذبذب " + reading(summary.jitter) + " ms"
        return [samples,rtt,jitter,"فقد الردود بالمهلة " + reading(summary.failurePercent) + "%"].joined(separator:" · ")
    }
}
