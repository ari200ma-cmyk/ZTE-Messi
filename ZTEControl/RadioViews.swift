import SwiftUI
import Charts

private func reading(_ value:Double?) -> String {
    value.map(technicalNumber) ?? "—"
}

struct DiagnosticReportView: View {
    @ObservedObject var store: RouterStore

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            MessiSectionHeader(title:"حالة الاتصال والقراءة",icon:"stethoscope",tint:MessiDesign.accent)
            Label(store.connected == nil ? "غير متصل بالراوتر" :
                  (store.lastUpdate == nil ? "بانتظار قراءة موثوقة" : "متصل"),systemImage:"wifi")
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
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                let cells = MeasuredCell.current(store.fields)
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
    private func missingIdentityFields(_ cell:MeasuredCell) -> String {
        var fields: [String] = []
        if cell.band == nil { fields.append("التردد") }
        if cell.pci == nil { fields.append("PCI") }
        if cell.channel == nil { fields.append("القناة") }
        return fields.joined(separator:"، ")
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                Picker("نافذة القياس",selection:$seconds) {
                    ForEach([10,30,60],id:\.self) { Text("\($0) ث").tag($0) }
                }.pickerStyle(.segmented)
                Toggle("إظهار الحوامل الثانوية",isOn:$secondaries)
                if DashboardFixture.enabled {
                    Text("معاينة محلية · بيانات تجريبية").font(.caption).foregroundStyle(.secondary)
                }
                let fields = DashboardFixture.enabled ? DashboardFixture.fields : store.fields
                let history = DashboardFixture.enabled ? DashboardFixture.log : store.cellLog
                let cells = MeasuredCell.current(fields).filter { $0.active || ($0.secondary && secondaries) }
                    .filter { secondaries || !$0.secondary }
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
            }.padding()
        }.background(MessiDesign.canvas).navigationTitle("توجيه الأنتينا").navigationBarTitleDisplayMode(.inline)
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
                    Button("إيقاف") { store.finishScan() }.frame(minHeight:44)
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
                Label { Text(time,style:.time) } icon: { Image(systemName:"clock") }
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
    @State private var section = 0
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
    var body: some View {
        let visibleRows = rows
        return ScrollView {
            VStack(alignment:.leading,spacing:12) {
                Picker("القائمة",selection:Binding(get:{ min(section,2) },set:{ section = $0 })) {
                    Text("الحالية").tag(0)
                    Text("المجاورة").tag(1)
                    Text("السجل").tag(2)
                }.pickerStyle(.segmented)
                if section == 2 || section == 3 {
                    Picker("نوع السجل",selection:$section) {
                        Text("الخلايا المتصلة").tag(2)
                        Text("الجوار المبلّغ عنه").tag(3)
                    }.pickerStyle(.segmented).accessibilityIdentifier("cell-history-source")
                }
                Picker("الجيل",selection:$generation) {
                    Text("الكل").tag(0)
                    Text("4G").tag(4)
                    Text("5G").tag(5)
                }.pickerStyle(.segmented)
                HStack {
                    Picker("الإشارة",selection:$metric) {
                        ForEach((section == 1 || section == 3) ? [SignalMetric.rsrp,.rsrq] : SignalMetric.allCases,id:\.self) {
                            Text($0.rawValue).tag($0)
                        }
                    }.pickerStyle(.menu).frame(minHeight:44)
                    if section > 0 {
                        Picker("الترتيب",selection:$recentFirst) {
                            Text("أقوى إشارة").tag(false)
                            Text("الأحدث").tag(true)
                        }.pickerStyle(.menu).frame(minHeight:44)
                    }
                }.onChange(of:section) { value in
                    if (value == 1 || value == 3) && metric != .rsrp && metric != .rsrq { metric = .rsrp }
                }
                Toggle("إخفاء الخلايا دون " + metric.rawValue,isOn:$onlyMeasured).font(.subheadline)
                if section == 1 {
                    NeighborControls(store:store).surface(tint:MessiDesign.nr)
                    if store.scanUntil != nil || store.scanFinished {
                        Text("نتائج الفحص · \(store.neighbors.count)").font(.footnote)
                            .accessibilityIdentifier("neighbor-scan-results")
                    }
                }
                if section == 2 { Text("آخر ظهور لكل خلية نشطة ضمن آخر 120 قراءة.").font(.caption) }
                if section == 3 { Text("آخر 256 خلية جوار رصدها الراوتر خلال هذا الاتصال.").font(.caption) }
                if section < 2 && store.capabilities.lteCell, let id = store.connected?.id {
                    Button("إلغاء قفل 4G") {
                        pending = AdvancedRequest(router:id,epoch:store.epoch,command:.lteCell(0,0,true))
                    }.disabled(!store.canApply)
                    if !store.advancedResult.isEmpty { Text(store.advancedResult).font(.footnote) }
                    if let command = store.lastAdvancedCommand { Text(command.readback(store.fields)).font(.caption) }
                }
                if visibleRows.isEmpty { Text("لا توجد بيانات مطابقة").surface() }
                ForEach(visibleRows) { row in cellRow(row) }
                if !store.capabilities.lteCell { Text("لإتاحة القفل عند دعمه، افحص توافق الفيرموير من قسم «التحكم بالراوتر» في شاشة التحكم المتقدم.").font(.caption) }
            }.padding()
        }.navigationTitle("الخلايا").background(MessiDesign.canvas)
        .alert(item:$pending) { item in
            Alert(title:Text(item.command.title),message:Text(item.command.warning),
                  primaryButton:.destructive(Text("تأكيد")) { Task { await store.applyAdvanced(item.command,router:item.router,confirmedEpoch:item.epoch,observedLTE:item.observedLTE,observedNeighbor:item.observedNeighbor) } },
                  secondaryButton:.cancel(Text("إلغاء")))
        }
    }
    private func cellRow(_ row:CellRow) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text("\(row.generation)G · \(row.band ?? "—") · PCI \(row.pci.map(String.init) ?? "—") · \(row.channel.map(String.init) ?? "—")")
                .foregroundStyle(row.generation == 5 ? MessiDesign.nr : MessiDesign.lte).font(.subheadline.bold().monospacedDigit())
                .environment(\.layoutDirection,.leftToRight)
                .accessibilityIdentifier("cell-row-" + row.id)
            if section == 3, let entry = store.neighborLog.entry(for:row.id) {
                if entry.cell.hasUnverifiedFormat {
                    Text("صيغة آخر قراءة غير مؤكدة. لم تدخل في أفضل إشارة.").font(.caption).foregroundStyle(.orange)
                }
                LabeledContent("أول ظهور") { Text(entry.first,style:.time) }.font(.caption)
                LabeledContent("آخر ظهور") { Text(entry.last,style:.time) }.font(.caption)
                LabeledContent("أفضل RSRP / RSRQ") {
                    Text((entry.bestRSRP.map(technicalNumber) ?? "—") + " dBm / " +
                         (entry.bestRSRQ.map(technicalNumber) ?? "—") + " dB")
                        .monospacedDigit().environment(\.layoutDirection,.leftToRight)
                }.font(.caption)
            } else if let time = row.time { Text(time,style:.time).font(.caption) }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:120))],alignment:.leading) {
                ForEach(section == 1 || section == 3 ? [SignalMetric.rsrp,.rsrq] : SignalMetric.allCases,id:\.self) { key in
                    Text(key.rawValue + " " + (row.metrics[key].map(technicalNumber) ?? "—") + " " + key.unit)
                        .font(.caption.monospacedDigit())
                }
            }.environment(\.layoutDirection,.leftToRight)
            if section == 1, let neighbor = store.displayedNeighbor(row.id),
               neighbor.hasUnverifiedFormat || (neighbor.rsrp == nil && neighbor.rsrq == nil) {
                Text(neighbor.hasUnverifiedFormat ? "صيغة قراءة غير مؤكدة" : "قياسات غير مؤكدة")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if row.generation == 4, section < 2, row.band != nil, store.capabilities.lteCell,
               let id = store.connected?.id, let p = row.pci, let ch = row.channel {
                Button("قفل هذه الخلية") {
                    guard section != 1 || store.canLockNeighbor(row.id) else { return }
                    pending = AdvancedRequest(router:id,epoch:store.epoch,command:.lteCell(p,ch,false),
                                              observedLTE:section == 0 ? row.id : nil,
                                              observedNeighbor:section == 1 ? row.id : nil)
                }.disabled(!store.canApply || (p == 0 && ch == 0) || (section == 1 && !store.canLockNeighbor(row.id)))
            }
        }.surface(tint:row.generation == 5 ? MessiDesign.nr : MessiDesign.lte)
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
                }.buttonStyle(.bordered).disabled(!store.ready)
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
                            Text(context.mode)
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
