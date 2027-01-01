import SwiftUI

struct DashboardView: View {
    @ObservedObject var store: RouterStore
    let wifiAvailable: Bool
    @AppStorage("messi.dashboard.professional") private var professional = false
    @State private var refreshNotice = ""
    @Environment(\.dynamicTypeSize) private var typeSize

    private var mock: Bool { DashboardFixture.enabled }

    private var evidence: DashboardEvidence {
        if mock {
            let fields = DashboardFixture.fields
            let sample = GameRecord(kind:.icmp,context:GameContext(fields),label:"عينة",
                                    samples:[27,29,28,28,29,nil,28,29,27,28])
            return DashboardEvidence(fields:fields,records:[sample],connected:true,updated:Date())
        }
        return DashboardEvidence(fields:store.fields,records:store.gameRecords,
                                 connected:store.connected != nil,updated:store.lastUpdate)
    }

    private var meter: TrafficMeter {
        guard mock else { return store.traffic }
        var sample = TrafficMeter()
        let now = Date(timeIntervalSince1970:1_700_000_000)
        sample.record(["realtime_rx_bytes":"0","realtime_tx_bytes":"0"],at:now)
        sample.record(["realtime_rx_bytes":"18600000","realtime_tx_bytes":"3000000"],at:now.addingTimeInterval(2))
        return sample
    }

    var body: some View {
        let data = evidence
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                status(data)
                metrics(data)
                actions
                if let text = data.suggestion { recommendation(text) }
                quality(data)
                if professional {
                    TrafficCard(meter:data.fresh ? meter : TrafficMeter(),reset:store.resetPeaks)
                    if data.fresh && !mock { DualStatusCard(snapshot:RadioSnapshot(fields:store.fields)) }
                }
            }.padding()
        }
        .background(MessiDesign.canvas)
        .navigationTitle("الرئيسية")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.navigationBarTrailing) {
                Menu {
                    Button("عرض مبسّط") { professional = false }
                    Button("عرض محترف") { professional = true }
                    Button("تحديث القراءة") {
                        if store.busy || store.refreshing {
                            refreshNotice = "عملية جارية الآن. انتظر انتهاءها ثم أعد تحديث القراءة."
                        } else if !wifiAvailable {
                            refreshNotice = "لا توجد شبكة Wi-Fi محلية. اتصل بواي فاي الراوتر ثم أعد تحديث القراءة."
                        } else if store.connected == nil {
                            refreshNotice = "اتصل بالراوتر أولًا لتحديث القراءة."
                        } else {
                            refreshNotice = ""
                            Task { await store.refresh() }
                        }
                    }
                } label: {
                    Image(systemName:"ellipsis.circle").frame(minWidth:44,minHeight:44)
                        .accessibilityLabel("خيارات العرض")
                }.accessibilityIdentifier("home-display")
            }
        }
    }

    private func status(_ data:DashboardEvidence) -> some View {
        let fresh = data.fresh
        let connected = store.connected != nil || mock
        let state: String
        if store.busy { state = "جارٍ الاتصال أو تنفيذ طلب" }
        else if fresh { state = "قراءة حديثة" }
        else if connected { state = "بانتظار استعادة القراءة" }
        else if !wifiAvailable { state = "بانتظار شبكة لاسلكية" }
        else { state = "غير متصل بالراوتر" }
        return VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.center,spacing:10) {
                Image(systemName:MessiDesign.Symbol.router)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(MessiDesign.accent)
                    .frame(width:44,height:44)
                    .background(MessiDesign.accent.opacity(0.14),in:RoundedRectangle(cornerRadius:13))
                    .accessibilityHidden(true)
                VStack(alignment:.leading,spacing:3) {
                    Text(mock ? "جهاز تجريبي" : (store.connected?.name ?? "ZTE Messi")).font(.title2.bold())
                    Label(state,systemImage:fresh ? "checkmark.circle.fill" : "info.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(fresh ? MessiDesign.accent : .white)
                        .accessibilityIdentifier("home-status")
                }
                Spacer(minLength:0)
                if fresh { MessiStatusPill(text:"متصل الآن").accessibilityHidden(true) }
            }
            if !refreshNotice.isEmpty {
                Text(refreshNotice).font(.caption).foregroundStyle(.orange)
                    .accessibilityIdentifier("home-refresh-notice")
            }
            if !data.primary.isEmpty {
                let network = data.primary.map { cell in
                    (cell.nr ? "5G" : "4G") + (cell.band.map { " · " + $0 } ?? "")
                }.joined(separator:"    +    ")
                Text(network).font(.title3.bold().monospacedDigit())
                    .foregroundStyle(MessiDesign.accent)
                    .environment(\.layoutDirection,.leftToRight)
                    .accessibilityIdentifier("home-active-radios")
            }
            if mock {
                Text("معاينة محلية · بيانات تجريبية").font(.caption).foregroundStyle(.secondary)
            } else if let date = store.lastUpdate {
                HStack(spacing:6) {
                    Text("آخر قراءة").foregroundStyle(.secondary)
                    Text(date,style:.time).monospacedDigit().environment(\.layoutDirection,.leftToRight)
                }.font(.caption)
            } else if !store.message.isEmpty {
                Text(store.message).font(.caption).foregroundStyle(.secondary)
            }
            if let reason = store.readOnlyReason, fresh && !mock {
                Label(reason,systemImage:"lock").font(.caption)
            } else if fresh && !mock && !store.targetVerified {
                Label("وضع قراءة فقط · الطراز غير مؤكد",systemImage:"lock").font(.caption)
            }
            if !connected && !store.busy {
                if let profile = store.profiles.first, store.profiles.count == 1 {
                    Button("اتصال بـ " + profile.name) { Task { await store.connect(profile) } }
                        .buttonStyle(.bordered).frame(minHeight:44)
                }
                Button("الأجهزة والإعدادات") { store.tab = MessiTab.settings.rawValue }
                    .buttonStyle(.bordered).frame(minHeight:44)
            }
        }.surface(tint:fresh ? MessiDesign.accent : MessiDesign.warning)
    }

    private func metrics(_ data:DashboardEvidence) -> some View {
        let traffic = meter
        return VStack(alignment:.leading,spacing:10) {
            MessiSectionHeader(title:"حركة الشبكة الفعلية",icon:"speedometer")
            LazyVGrid(columns:[GridItem(.adaptive(minimum:typeSize.isAccessibilitySize ? 190 : 120))],spacing:8) {
                DashboardNumber(title:"التنزيل",value:data.fresh ? traffic.down : nil,unit:"Mbps")
                DashboardNumber(title:"الرفع",value:data.fresh ? traffic.up : nil,unit:"Mbps")
            }
            Text("معدّل نقل بيانات الراوتر الآن").font(.caption).foregroundStyle(.secondary)
            if let probe = data.probe {
                probeCard(probe)
            } else {
                Text("قياس التأخير غير متاح لهذه الوصلة").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("home-delay-unavailable")
            }
        }.surface()
    }

    private func probeCard(_ probe:GameRecord) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Divider()
            Text(orientedProbeLabel(probe)).font(.caption.weight(.semibold))
                .environment(\.layoutDirection,.leftToRight)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:typeSize.isAccessibilitySize ? 190 : 98))],spacing:8) {
                DashboardNumber(title:probe.kind == .icmp ? "زمن الرد" : "زمن الاتصال",value:probe.summary.average,unit:"ms")
                DashboardNumber(title:"التذبذب",value:probe.summary.jitter,unit:"ms")
                DashboardNumber(title:"دون رد",value:probe.summary.failurePercent,unit:"%")
            }.accessibilityIdentifier("home-probe")
            if !mock { Text(probe.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func orientedProbeLabel(_ probe:GameRecord) -> String {
        "\(probe.kind.rawValue) · \(probe.target) · \(probe.samples.count) محاولات"
    }

    private var actions: some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:typeSize.isAccessibilitySize ? 150 : 110))],spacing:8) {
            Button { store.tab = MessiTab.bands.rawValue } label: {
                quickAction("الترددات",MessiDesign.Symbol.bands,MessiDesign.lte)
            }
            Button { store.tab = MessiTab.cells.rawValue } label: {
                quickAction("الخلايا",MessiDesign.Symbol.cells,MessiDesign.nr)
            }.accessibilityIdentifier("home-cells")
            NavigationLink { AimingView(store:store) } label: {
                quickAction("توجيه الأنتينا",MessiDesign.Symbol.antenna,MessiDesign.accent)
            }.accessibilityIdentifier("home-aim")
            Button { store.tab = MessiTab.diagnostics.rawValue } label: {
                quickAction("التشخيص",MessiDesign.Symbol.advanced,MessiDesign.warning)
            }.accessibilityIdentifier("home-diagnostics")
        }.buttonStyle(.plain)
    }

    private func quickAction(_ label:String,_ icon:String,_ tint:Color) -> some View {
        VStack(spacing:5) {
            Image(systemName:icon).foregroundStyle(tint).accessibilityHidden(true)
            Text(label).fixedSize(horizontal:false,vertical:true)
        }.font(.subheadline.weight(.medium))
            .frame(maxWidth:.infinity,minHeight:58)
            .padding(6)
            .background(MessiDesign.panel,in:RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).stroke(tint.opacity(0.4),lineWidth:1))
    }

    private func recommendation(_ text:String) -> some View {
        VStack(alignment:.leading,spacing:8) {
            MessiSectionHeader(title:"ملاحظة من القراءة الحالية",icon:"lightbulb",tint:MessiDesign.warning)
            Text(text).font(.footnote)
            NavigationLink("قارن من شاشة التوجيه") { AimingView(store:store) }
                .frame(minHeight:44)
        }.surface(tint:MessiDesign.warning)
    }

    private func quality(_ data:DashboardEvidence) -> some View {
        VStack(alignment:.leading,spacing:10) {
            MessiSectionHeader(title:"الإشارة الحالية",icon:MessiDesign.Symbol.signal)
            if data.primary.isEmpty { Text("لا توجد قراءة مؤكدة").foregroundStyle(.secondary) }
            ForEach(data.primary) { cell in
                if professional {
                    SignalCard(cell:cell)
                } else {
                    signalGauges(cell)
                }
            }
            if store.connected != nil {
                NavigationLink("كل الحوامل وقياساتها") { CarrierList(store:store) }.frame(minHeight:44)
            }
        }.surface()
    }

    /// Circular gauges for the simple dashboard, as approved in the
    /// mockup. Values come only from the current reading; a missing
    /// metric shows «غير متاح» instead of an invented number.
    private func signalGauges(_ cell:MeasuredCell) -> some View {
        let tint = cell.nr ? MessiDesign.nr : MessiDesign.lte
        return VStack(alignment:.leading,spacing:8) {
            HStack(spacing:8) {
                Text(cell.nr ? "5G" : "4G").foregroundStyle(tint)
                    .accessibilityIdentifier("signal-" + (cell.nr ? "5G" : "4G"))
                Text(cell.band ?? "التردد غير معروف")
                Spacer(minLength:4)
                if let channel = cell.channel {
                    Text((cell.nr ? "ARFCN " : "EARFCN ") + String(channel)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .environment(\.layoutDirection,.leftToRight)
                }
            }.font(.subheadline.bold())
            LazyVGrid(columns:[GridItem(.adaptive(minimum:typeSize.isAccessibilitySize ? 120 : 70))],spacing:10) {
                ForEach(SignalMetric.allCases,id:\.self) { metric in
                    let value = cell.metrics[metric]
                    VStack(spacing:4) {
                        if let value {
                            Gauge(value:value,in:metric.range) {
                                Text(metric.rawValue)
                            } currentValueLabel: {
                                Text(technicalNumber(value)).minimumScaleFactor(0.6)
                            }
                            .gaugeStyle(.accessoryCircular)
                            .tint(tint)
                            Text(metric.unit).font(.caption2).foregroundStyle(.secondary)
                        } else {
                            Text("—").font(.title2).foregroundStyle(.secondary)
                            Text("غير متاح").font(.caption2).foregroundStyle(.secondary)
                        }
                        Text(metric.rawValue).font(.caption.bold())
                    }
                    .accessibilityElement(children:.combine)
                    .accessibilityLabel(metric.rawValue)
                    .accessibilityValue(value.map { technicalNumber($0) + " " + metric.unit } ?? "غير متاح")
                }
            }
        }
        .padding(12)
        .background(MessiDesign.canvas.opacity(0.65),in:RoundedRectangle(cornerRadius:16))
        .overlay(RoundedRectangle(cornerRadius:16).stroke(tint.opacity(0.35),lineWidth:1))
    }
}

private struct DashboardNumber: View {
    let title: String
    let value: Double?
    let unit: String

    var body: some View {
        let number = value.map(technicalNumber)
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.caption.weight(.medium))
            if let number {
                HStack(alignment:.firstTextBaseline,spacing:4) {
                    Text(number).font(.title3.bold().monospacedDigit())
                    Text(unit).font(.caption)
                }.environment(\.layoutDirection,.leftToRight)
            } else {
                Text("غير متاح").font(.footnote).foregroundStyle(.secondary)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
            .padding(9).background(MessiDesign.canvas,in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(MessiDesign.cardBorder,lineWidth:1))
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(title)
            .accessibilityValue(number.map { $0 + " " + unit } ?? "غير متاح")
    }
}

// A private simulator fixture. It never changes a RouterStore or starts a request.
enum DashboardFixture {
    static var enabled: Bool {
        #if DEBUG && targetEnvironment(simulator)
        CommandLine.arguments.contains("-offline-radio") && CommandLine.arguments.contains("-dashboard-fixture")
        #else
        false
        #endif
    }
    static let fields = [
        "network_type":"ENDC","net_select":"WL_AND_5G","wan_active_band":"B3",
        "wan_active_channel":"1300","lte_pci":"1e","lte_rsrp":"-96","lte_snr":"-2",
        "lte_rsrq":"-13","lte_rssi":"-71","nr5g_action_band":"n78","nr5g_action_channel":"640000",
        "nr5g_pci":"1a","Z5g_rsrp":"-91","Z5g_RSRQ":"-11","Z5g_SINR":"18"
    ]
    static var log: CellLog {
        let date = Date(timeIntervalSince1970:1_700_000_000)
        var log = CellLog()
        for (index,rsrp) in ["-100","-98","-96"].enumerated() {
            var sample = fields
            sample["lte_rsrp"] = rsrp
            sample["lte_snr"] = String(index-4)
            sample["Z5g_rsrp"] = String(-93+index)
            log.record(sample,at:date.addingTimeInterval(Double(index)*2))
        }
        return log
    }
}
