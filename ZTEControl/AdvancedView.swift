import SwiftUI
import Charts

private func metricNumber(_ value:Double?) -> String {
    value.map(technicalNumber) ?? "—"
}
private func byteString(_ value:UInt64?) -> String {
    guard let value, value <= UInt64(Int64.max) else { return "—" }
    return ByteCountFormatter.string(fromByteCount:Int64(value),countStyle:.decimal)
}
private struct DetailRow: View {
    let label: String
    let value: String?
    /// Spoken value when the visible one carries a raw Latin
    /// unit; the visible text is unchanged.
    var spokenValue: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment:.leading,spacing:2) {
                    Text(label).foregroundStyle(.secondary)
                    valueText
                }
            } else {
                HStack(alignment:.top) {
                    Text(label).foregroundStyle(.secondary)
                    Spacer(minLength:8)
                    valueText.multilineTextAlignment(.trailing)
                }
            }
        }.font(.subheadline)
            .accessibilityElement(children:.combine)
            .accessibilityLabel(spokenValue.map { label + "، " + $0 } ?? label)
            .accessibilityValue(spokenValue == nil ? Self.clean(value) : "")
    }
    private var valueText: some View {
        Text(Self.clean(value)).fontWeight(.medium)
            // Arabic values (operator, roaming) must not be
            // forced LTR; technical values keep LTR ordering.
            .environment(\.layoutDirection,
                         Self.clean(value).unicodeScalars.contains {
                             (0x0600...0x06FF).contains($0.value)
                         } ? .rightToLeft : .leftToRight)
            .textSelection(.enabled)
            .fixedSize(horizontal:false,vertical:true)
    }
    // Router-reported text is untrusted display data: strip control
    // and bidi characters and cap length like administration rows.
    private static func clean(_ value:String?) -> String {
        guard let value = value?.trimmingCharacters(in:.whitespacesAndNewlines), !value.isEmpty else { return "—" }
        // Strip bidi overrides/isolates too, not only controls:
        // router text must not reorder the row around it.
        let bidi: Set<UInt32> = [0x061C,0x200E,0x200F,0x202A,0x202B,0x202C,0x202D,0x202E,0x2066,0x2067,0x2068,0x2069]
        let scalars = value.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !bidi.contains($0.value)
        }
        let result = String(String.UnicodeScalarView(scalars).prefix(100))
        return result.isEmpty ? "—" : result
    }
}

struct TrafficCard: View {
    let meter: TrafficMeter
    var fresh: Bool = true
    /// A gaming/speed measurement is running: opening Fast.com
    /// would background the app and pollute/stop the measurement.
    var measuring: Bool = false
    /// The card appears in advanced controls and in the gaming
    /// center; identifiers must not collide between the two.
    let titleIdentifier: String
    let lockedIdentifier: String
    let resetIdentifier: String
    let fastIdentifier: String
    let reset: () -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            MessiSectionHeader(title:fresh ? "استخدام الإنترنت اللحظي" : "استخدام الإنترنت",icon:"arrow.up.arrow.down",tint:MessiDesign.accent).accessibilityIdentifier(titleIdentifier)
            if !fresh { Text("قراءة سابقة · المعدلات اللحظية غير حديثة").font(.caption).foregroundStyle(.orange) }
            HStack(alignment:.top,spacing:12) {
                rate("download","تحميل",fresh ? meter.down : nil,meter.peakDown,MessiDesign.accent,"arrow.down")
                rate("upload","رفع",fresh ? meter.up : nil,meter.peakUp,MessiDesign.nr,"arrow.up")
            }
            DetailRow(label:"الاستقبال منذ اتصال WAN",value:byteString(meter.sessionRX))
            DetailRow(label:"الإرسال منذ اتصال WAN",value:byteString(meter.sessionTX))
            DetailRow(label:"استهلاك الشهر • تحميل",value:byteString(meter.monthlyRX))
            DetailRow(label:"استهلاك الشهر • رفع",value:byteString(meter.monthlyTX))
            DetailRow(label:"مدة الاتصال",value:RouterFieldText.duration(meter.sessionSeconds))
            HStack {
                Button("تصفير القمم",action:reset).buttonStyle(.bordered).controlSize(.large).accessibilityIdentifier(resetIdentifier)
                Spacer()
                if measuring {
                    Label("Fast.com مقفل أثناء القياس",systemImage:"lock").frame(minHeight:44)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier(lockedIdentifier)
                } else {
                    Link(destination:URL(string:"https://fast.com")!) { Label("Fast.com (خارجي)",systemImage:"speedometer").frame(minHeight:44) }.accessibilityIdentifier(fastIdentifier)
                }
            }.tint(MessiDesign.accent)
            Text("معدل نقل جميع الأجهزة من فرق عدادات البايت بالراوتر. لا يمثل أقصى سرعة الخط؛ القمم محسوبة منذ الاتصال أو آخر تصفير وخارج أوقات قياسات الألعاب والسرعة حتى لا تتلوث بها. رابط Fast.com خارجي يفتح في المتصفح بطلبك، وليس قياس التطبيق الداخلي، ويُقفل أثناء أي قياس.").font(.caption).foregroundStyle(.secondary)
        }.surface(tint:MessiDesign.accent)
    }
    private func rate(_ slug:String,_ name:String,_ current:Double?,_ peak:Double?,_ color:Color,_ icon:String) -> some View {
        let peakText: String = peak.map { metricNumber($0) + " Mbps" } ?? "غير متاح"
        let spokenCurrent: String = current.map {
            messiBidiIsolate(metricNumber($0)) + " ميغابت في الثانية"
        } ?? "غير متاح"
        let spokenPeak: String = peak.map {
            messiBidiIsolate(metricNumber($0)) + " ميغابت في الثانية"
        } ?? "غير متاح"
        let spoken: String = "\(name): \(spokenCurrent)، الأعلى \(spokenPeak)"
        let rateIdentifier: String = "\(titleIdentifier)-rate-\(slug)"
        return VStack(alignment:.leading,spacing:6) {
            Label(name,systemImage:icon).font(.caption).foregroundStyle(color)
            Text(metricNumber(current)).font(.title2.bold().monospacedDigit()).foregroundStyle(color)
            Text("Mbps").font(.caption2).foregroundStyle(.secondary)
            Text("الأعلى \u{2066}" + peakText + "\u{2069}").font(.caption.monospacedDigit())
                .fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(10).background(MessiDesign.canvas,in:RoundedRectangle(cornerRadius:12))
            .accessibilityElement(children:.combine)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier(rateIdentifier)
    }
}

struct BandAuditCard: View {
    let audit: BandAudit
    let nr: Bool
    private func names(_ bands:Set<Int>) -> String {
        bands.sorted().map { (nr ? "n" : "B") + String($0) }.joined(separator:" + ")
    }
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            MessiSectionHeader(title:"التحقق بعد التطبيق",icon:"checkmark.seal",tint:MessiDesign.accent)
            Text(audit.label).font(.subheadline).foregroundStyle(audit.configuration == .matched ? MessiDesign.accent : .orange)
            if audit.configuration == .different { Text("انتظر استقرار القراءة، ثم أعد التطبيق يدويًا إن بقي مختلفًا.").font(.caption).foregroundStyle(.secondary) }
            if !audit.active.isEmpty { DetailRow(label:"نشط / ضمن دمج نشط",value:names(audit.active)) }
            if !audit.idle.isEmpty { DetailRow(label:"خلايا ثانوية مبلّغ عنها",value:names(audit.idle)) }
            if !audit.unobserved.isEmpty { DetailRow(label:"غير مبلّغ كنشط",value:names(audit.unobserved)) }
            Text("قد يكون قناع الترددات صحيحًا حتى لو لم يربط البرج جميع الترددات. الدمج يقرره الراوتر والبرج.").font(.caption).foregroundStyle(.secondary)
        }.surface(tint:MessiDesign.accent).accessibilityElement(children:.contain)
            .accessibilityIdentifier("band-audit")
    }
}

private struct SignalHistoryCard: View {
    let history:[SignalSample]
    let reset:() -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                MessiSectionHeader(title:"تاريخ الإشارة",icon:"waveform.path.ecg",tint:MessiDesign.accent)
                Spacer()
                Button("مسح",action:reset).font(.footnote).frame(minWidth:44,minHeight:44).disabled(history.isEmpty)
                    .accessibilityLabel("مسح تاريخ الإشارة وسجل الخلايا المتصلة")
                    .accessibilityIdentifier("signal-history-clear")
                    .accessibilityHint(history.isEmpty ? "لا تاريخ إشارة محفوظ لمسحه بعد" : "")
            }
            if history.count < 2 {
                Text("بانتظار قراءات متتابعة…").foregroundStyle(.secondary).font(.caption)
            } else {
                graph("RSRP · dBm",spoken:"الإشارة RSRP بالديسيبل ميلي واط",unit:"ديسيبل ميلي واط",slug:"rsrp",lte:\.lteRSRP,nr:\.nrRSRP)
                graph("SINR · dB",spoken:"نسبة الإشارة SINR بالديسيبل",unit:"ديسيبل",slug:"sinr",lte:\.lteSINR,nr:\.nrSINR)
                HStack { Label("4G",systemImage:"circle.fill").foregroundStyle(MessiDesign.accent); Spacer(); Label("5G",systemImage:"diamond.fill").foregroundStyle(MessiDesign.nr) }.font(.caption)
                    .accessibilityElement(children:.combine)
                    .accessibilityLabel("مفتاح الرسم: النقاط الدائرية لقراءات 4G، والنقاط المعينة لقراءات 5G")
                    .accessibilityIdentifier("signal-history-legend")
            }
            Text("تُحفظ آخر 120 قراءة كحد أقصى. تساعدك المقارنة أثناء تحريك الراوتر. زر «مسح» يمسح تاريخ الإشارة وسجل الخلايا المتصلة؛ لا يمسح سجل الجوار.").font(.caption).foregroundStyle(.secondary)
        }.surface(tint:MessiDesign.accent)
    }
    private struct HistoryPoint: Identifiable {
        let time: Date
        let value: Double
        var id: Date { time }
    }
    private func ltePoints(name:String,key:KeyPath<SignalSample,Double?>) -> [HistoryPoint] {
        history.compactMap { sample in
            sample[keyPath:key].map { HistoryPoint(time:sample.time,value:$0) }
        }
    }
    private func nrPoints(name:String,key:KeyPath<SignalSample,Double?>) -> [HistoryPoint] {
        history.compactMap { sample in
            sample[keyPath:key].map { HistoryPoint(time:sample.time,value:$0) }
        }
    }
    private func seriesSummary(_ label:String,_ values:[Double],unit:String) -> String {
        guard let first = values.first, let last = values.last,
              let low = values.min(), let high = values.max() else {
            return label + " بلا قراءات"
        }
        let trend: String = last > first + 0.5 ? "واتجاهها صاعد"
            : (last < first - 0.5 ? "واتجاهها نازل" : "واتجاهها شبه ثابت")
        let lastText: String = messiBidiIsolate(metricNumber(last))
        let lowText: String = messiBidiIsolate(metricNumber(low))
        let highText: String = messiBidiIsolate(metricNumber(high))
        return "\(label) آخرها \(lastText) \(unit)، ومداها من \(lowText) إلى \(highText) \(unit)، \(trend)"
    }
    private func graph(_ name:String,spoken:String,unit:String,slug:String,lte:KeyPath<SignalSample,Double?>,nr:KeyPath<SignalSample,Double?>) -> some View {
        let lteSummary: String = seriesSummary(
            "4G",history.compactMap { $0[keyPath:lte] },unit:unit)
        let nrSummary: String = seriesSummary(
            "5G",history.compactMap { $0[keyPath:nr] },unit:unit)
        let summary: String = "\(spoken)، سجل قراءات 4G و5G: \(lteSummary)؛ \(nrSummary)"
        return VStack(alignment:.leading) {
            Text(name).font(.caption.weight(.semibold))
            Chart {
                ForEach(ltePoints(name:name,key:lte)) { point in
                    PointMark(x:.value("الوقت",point.time),y:.value(name,point.value))
                        .foregroundStyle(MessiDesign.accent).symbolSize(12)
                }
                ForEach(nrPoints(name:name,key:nr)) { point in
                    PointMark(x:.value("الوقت",point.time),y:.value(name,point.value))
                        .foregroundStyle(MessiDesign.nr).symbol(.diamond).symbolSize(12)
                }
            }.chartXAxis {
                AxisMarks(values:.automatic(desiredCount:3)) { AxisGridLine(); AxisTick(); AxisValueLabel(format:.dateTime.hour().minute().second()) }
            }.chartYAxis { AxisMarks(position:.leading) }.frame(height:115).environment(\.layoutDirection,.leftToRight)
            .accessibilityLabel(summary)
            .accessibilityIdentifier("signal-history-" + slug)
        }
    }
}

private struct RouterAdministrationPanel: View {
    @ObservedObject var store:RouterStore
    var expandAPN = false
    @State private var notice = ""
    @State private var apnOpen: Bool?
    private var report: RouterAdministration? { store.administration }
    private var status: [String:String] { store.fields }

    private var adminHeader: some View {
        return HStack {
                MessiSectionHeader(title:"إدارة الراوتر",icon:"wifi.router",tint:MessiDesign.accent)
                Spacer()
                Button("قراءة الإعدادات") {
                    if store.busy || store.refreshing {
                        messiAnnounceRepeat(current:notice,new:"عملية جارية الآن. انتظر انتهاءها ثم أعد قراءة الإعدادات."); notice = "عملية جارية الآن. انتظر انتهاءها ثم أعد قراءة الإعدادات."
                    } else {
                        notice = ""
                        Task { await store.readAdministration() }
                    }
                }
                    .font(.footnote).frame(minHeight:44)
                    .accessibilityIdentifier("read-administration")
            }
    }
    @ViewBuilder private var adminNotices: some View {
            if store.connected != nil && !store.readingFresh {
                Text("قراءة سابقة · القيم أدناه ليست لحظية").font(.caption).foregroundStyle(.orange)
            }
            if let report {
                HStack {
                    Text("آخر قراءة للإدارة")
                    Text(FixtureClock.display(report.time),style:.time).monospacedDigit()
                }.font(.footnote).foregroundStyle(.secondary)
            }
            if !notice.isEmpty {
                Text(notice).font(.footnote).foregroundStyle(.orange).accessibilityIdentifier("administration-notice")
            }
            if !store.administrationMessage.isEmpty {
                Text(store.administrationMessage).font(.footnote).accessibilityIdentifier("administration-state")
            }
    }
    @ViewBuilder private var adminGroups: some View {
            deviceGroup
            networkGroup.id(AdvancedSection.apn.rawValue)
            wifiGroup
            securityGroup
            maintenanceGroup
            if let address = store.connected?.address, let local = try? RouterProtocol.localURL(address:address) {
                Link(destination:local) { Label("فتح لوحة الراوتر المحلية",systemImage:"arrow.up.right.square").frame(minHeight:44) }
                    .accessibilityIdentifier("open-local-router-page")
            }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            adminHeader
            adminNotices
            adminGroups
        }.surface(tint:MessiDesign.accent)
        .announceChanges(of:notice)
        .announceChanges(of:store.administrationMessage)
        .task(id:store.connected?.id) {
            // Read the administration fields as soon as the panel opens
            // instead of waiting for the manual button. Wait briefly for
            // a running operation or session re-proof; readAdministration
            // itself explains a Wi-Fi/session block in its message.
            guard store.connected != nil else { return }
            for _ in 0..<15 {
                if Task.isCancelled || store.connected == nil { return }
                if !store.busy && !store.refreshing && store.readOnlyReason == nil {
                    await store.readAdministration()
                    return
                }
                try? await Task.sleep(nanoseconds:2_000_000_000)
            }
            if store.connected != nil {
                notice = "تعذّرت القراءة التلقائية لأن عملية أخرى جارية. اضغط «قراءة الإعدادات» بعد انتهائها."
            }
        }
    }
    private var deviceGroup: some View {
            DisclosureGroup("الجهاز") {
                DetailRow(label:"الطراز المبلّغ",value:store.details["model_name"] ?? store.details["product_name"])
                DetailRow(label:"عتاد الجهاز",value:store.details["hardware_version"])
                DetailRow(label:"إصدار البرنامج الثابت",value:RouterProtocol.firmwareLabel(store.details))
                DetailRow(label:"إصدار واجهة الراوتر",value:store.details["web_version"])
                DetailRow(label:"مدة الاتصال",value:RouterFieldText.duration(store.traffic.sessionSeconds))
                DetailRow(label:"حرارة 4G",value:RouterFieldText.temperature(status["pm_sensor_mdm"]))
                DetailRow(label:"حرارة 5G",value:RouterFieldText.temperature(status["pm_modem_5g"]))
                DetailRow(label:"عدد أجهزة الواي فاي Wi-Fi",value:report?.count("wifi_access_sta_num"))
            }.frame(minHeight:44).accessibilityIdentifier("administration-device")
    }

    private var networkGroup: some View {
            DisclosureGroup("الشبكة وAPN",isExpanded:Binding(
                get:{ apnOpen ?? expandAPN },set:{ apnOpen = $0 })) {
                DetailRow(label:"المشغل",value:RouterFieldText.provider(status))
                DetailRow(label:"حالة WAN",value:RouterFieldText.pppStatus(status["ppp_status"]))
                DetailRow(label:"وضع الاتصال",value:RouterFieldText.connectionMode(report?.text("ConnectionMode")))
                DetailRow(label:"التجوال الحالي",value:report?.roaming)
                DetailRow(label:"وضع الشبكة",value:RadioSnapshot(fields:status).configuredModeLabel)
                DetailRow(label:"اسم ملف APN المبلّغ",value:report?.text("m_profile_name"))
                DetailRow(label:"الفهرس المبلّغ",value:report?.count("Current_index"))
                DetailRow(label:"وضع APN",value:RouterFieldText.apnMode(report?.text("apn_mode")))
                DetailRow(label:"APN الحالي",value:report?.text("wan_apn"))
                DetailRow(label:"APN لـ IPv6",value:report?.text("ipv6_wan_apn"))
                DetailRow(label:"نوع PDP",value:RouterFieldText.pdpType(report?.text("pdp_type")))
                DetailRow(label:"نوع PDP أثناء التجوال",value:RouterFieldText.pdpType(report?.text("pdp_type_roaming")))
                DetailRow(label:"نوع PDP لـ IPv6",value:RouterFieldText.pdpType(report?.text("ipv6_pdp_type")))
                Text("تظهر حقول الفيرموير عند توفرها. APN هنا قراءة فقط؛ اضبط APN والتجوال من لوحة الراوتر.")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(minHeight:44).accessibilityIdentifier("administration-network-apn")
    }

    private var wifiGroup: some View {
            DisclosureGroup("الواي فاي Wi-Fi") {
                DetailRow(label:"اسم شبكة الواي فاي SSID ‏2.4 GHz",value:report?.text("wifi_chip1_ssid1_ssid"))
                DetailRow(label:"اسم شبكة الواي فاي SSID ‏5 GHz",value:report?.text("wifi_chip2_ssid1_ssid"))
                DetailRow(label:"عملاء 2.4 GHz",value:report?.count("wifi_chip1_ssid1_access_sta_num"))
                DetailRow(label:"عملاء 5 GHz",value:report?.count("wifi_chip2_ssid1_access_sta_num"))
                DetailRow(label:"حد الاتصالات المبلّغ لـ 2.4 GHz",value:report?.count("wifi_chip1_ssid1_max_access_num"))
                DetailRow(label:"حد الاتصالات المبلّغ لـ 5 GHz",value:report?.count("wifi_chip2_ssid1_max_access_num"))
                DetailRow(label:"إعداد التغطية المبلّغ",value:RouterFieldText.wifiCoverage(report?.text("wifi_chip1_ssid1_wifi_coverage")))
                Text("افتح لوحة الراوتر لتعديل Wi-Fi بعد التحقق من أثر التعديل على الاتصال.").font(.caption)
            }.frame(minHeight:44).accessibilityIdentifier("administration-wifi")
    }

    private var securityGroup: some View {
            DisclosureGroup("الأمان والخصوصية") {
                DetailRow(label:"حالة المودم",value:report?.modemState)
                Text("راجع PIN وعدد المحاولات المتبقية وWPS وكلمة مرور الإدارة في لوحة الراوتر. يحفظ التطبيق كلمة مرور الإدارة في Keychain، ويبدأ تسجيل الدخول عندما تضغط «اتصال». يتضمن التقرير التشخيصي نوع العملية والوقت والنتيجة فقط.")
                    .font(.footnote)
            }.frame(minHeight:44).accessibilityIdentifier("administration-security")
    }

    private var maintenanceGroup: some View {
            DisclosureGroup("الصيانة والدعم") {
                Text("راجع التحديث الرسمي وإعادة ضبط المصنع وإيقاف التشغيل في لوحة الراوتر. قد تقطع هذه العمليات الاتصال أو تمحو الإعدادات. استخدم تحديث المشغل المطابق للموديل والمنطقة.")
                    .font(.footnote)
            }.frame(minHeight:44).accessibilityIdentifier("administration-maintenance")
    }

}

struct AdvancedRequest: Identifiable {
    let id = UUID()
    let router: UUID
    let epoch: Int
    let command: AdvancedCommand
    var observedLTE: String? = nil
    var observedNeighbor: String? = nil
    var nrSource: NRLockSource? = nil
}

enum AdvancedSection: String {
    case dns, apn, mode, cellLock, controls, history
    var title: String {
        switch self {
        case .dns: return "تغيير DNS"
        case .apn: return "نقطة الوصول APN (قراءة فقط)"
        case .mode: return "وضع الشبكة"
        case .cellLock: return "قفل الخلية"
        case .controls: return "التحكم بالراوتر"
        case .history: return "السجل والتشخيص"
        }
    }
}

struct AdvancedView: View {
    @ObservedObject var store:RouterStore
    var controlsFirst = false
    var fromDeviceList = false
    var section: AdvancedSection? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var request:AdvancedRequest?
    @State private var dns1 = ""
    @State private var dns2 = ""
    @State private var pci = ""
    @State private var channel = ""
    @State private var nrDraft = NRLockDraft()
    @State private var prefilledLTE: MeasuredCell?
    private var field: [String:String] { store.fields }
    private var cap: RouterCapabilities { store.capabilities }
    private var snapshot: RadioSnapshot { RadioSnapshot(fields:field) }
    private var currentCell: MeasuredCell? {
        MeasuredCell.current(field).first { !$0.nr && !$0.secondary && $0.active && $0.identified }
    }
    private var disconnectedCard: some View {
        VStack(alignment:.leading,spacing:12) {
            Label("اتصل بالراوتر أولًا",systemImage:"wifi.slash").font(.headline)
            Text("تظهر القراءات وخيارات التحكم بعد الاتصال بجهاز MC801A وتأكيد الطراز والجلسة.").foregroundStyle(.secondary)
            Button("الأجهزة والإعدادات") {
                if fromDeviceList {
                    dismiss()
                } else {
                    store.tab = MessiTab.settings.rawValue
                    dismiss()
                }
            }.buttonStyle(.borderedProminent).controlSize(.large).accessibilityIdentifier("advanced-connect")
        }.surface()
    }
    private var gamingLink: some View {
        return NavigationLink { GamingCenterView(store:store,initialSection:.ping) } label: {
                        HStack(spacing:12) {
                            Image(systemName:"gamecontroller").font(.title3.weight(.semibold)).accessibilityHidden(true)
                                .foregroundStyle(MessiDesign.accent)
                                .frame(width:54,height:54)
                                .background(MessiDesign.accent.opacity(0.16),in:RoundedRectangle(cornerRadius:16))
                                .overlay(RoundedRectangle(cornerRadius:16).stroke(MessiDesign.accent.opacity(0.5),lineWidth:1))
                            VStack(alignment:.leading,spacing:4) {
                                Text("بنق الألعاب والسرعة والخوادم").font(.headline)
                                Text("مركز القياس الموحد: بنق الألعاب، الخوادم والمدن، قياس السرعة").font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal:false,vertical:true)
                            }
                            Spacer(minLength:0)
                            Image(systemName:"chevron.left").foregroundStyle(.secondary).accessibilityHidden(true)
                        }.padding(14)
                            .background(LinearGradient(colors:[MessiDesign.accent.opacity(0.1),MessiDesign.panel],
                                                       startPoint:.topTrailing,endPoint:.bottomLeading),
                                        in:RoundedRectangle(cornerRadius:20))
                            .overlay(RoundedRectangle(cornerRadius:20).stroke(MessiDesign.accent.opacity(0.65),lineWidth:1.2))
                    }.buttonStyle(.plain)
                        .accessibilityIdentifier("advanced-gaming-link")
    }
    @ViewBuilder private var advancedContent: some View {
        if let reason = store.readOnlyReason {
            Label(reason,systemImage:"lock").font(.footnote)
        }
        if !store.restartResult.isEmpty {
            Label(store.restartResult,systemImage:"arrow.clockwise")
                .font(.footnote).surface().accessibilityIdentifier("router-restart-status")
        }
        if store.connected == nil {
            disconnectedCard
        } else {
            if store.lastUpdate == nil { Label("بانتظار استعادة قراءة الراوتر",systemImage:"hourglass").surface() }
            RouterAdministrationPanel(store:store,expandAPN:section == .apn)
            if controlsFirst { controls }
            TrafficCard(meter:store.traffic,fresh:store.readingFresh,measuring:store.gamingBusy || store.probing,titleIdentifier:"advanced-traffic-title",lockedIdentifier:"advanced-traffic-fast-locked",resetIdentifier:"advanced-traffic-reset",fastIdentifier:"advanced-traffic-fast",reset:store.resetPeaks)
            SignalHistoryCard(history:store.signalHistory,reset:store.resetHistory).id(AdvancedSection.history.rawValue)
            towerCard
            scanCard
            // The gaming center lives in one place; advanced
            // controls link to it instead of embedding a
            // second copy with its own state.
            gamingLink
            if !controlsFirst { controls }
        }
    }
    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                advancedContent
            }.padding()
        }.accessibilityIdentifier("main-scroll-advanced")
        .background(MessiDesign.canvas).navigationTitle(section?.title ?? "التحكم المتقدم")
        .onAppear {
            guard let section else { return }
            // Land on the requested section, not the top of the page.
            DispatchQueue.main.asyncAfter(deadline:.now() + 0.35) {
                if reduceMotion { proxy.scrollTo(section.rawValue,anchor:.top) }
                else { withAnimation { proxy.scrollTo(section.rawValue,anchor:.top) } }
            }
        }
        }
        .capabilityDiscovery(store)
        .alert(item:$request) { item in
            Alert(title:Text(item.command.title + "؟"),message:Text(item.command.warning),
                  primaryButton:.destructive(Text("تأكيد")) { Task { await store.applyAdvanced(item.command,router:item.router,confirmedEpoch:item.epoch,observedLTE:item.observedLTE,observedNeighbor:item.observedNeighbor,nrSource:item.nrSource) } },
                  secondaryButton:.cancel(Text("إلغاء")))
        }
        .onChange(of:store.connected?.id) { _ in
            request = nil; prefilledLTE = nil; dns1 = ""; dns2 = ""; pci = ""; channel = ""
            nrDraft = NRLockDraft()
        }
    }
    private var towerCard: some View {
        VStack(alignment:.leading,spacing:10) {
            MessiSectionHeader(title:"الخلية الحالية",icon:"antenna.radiowaves.left.and.right",tint:MessiDesign.lte)
            if !store.readingFresh { Text("قراءة سابقة · ليست لحظية").font(.caption).foregroundStyle(.orange) }
            DetailRow(label:"المشغل",value:RouterFieldText.provider(field))
            DetailRow(label:"معرّف الخلية (LTE)",value:field["cell_id"])
            let tower = TowerIdentity(hex:field["cell_id"])
            DetailRow(label:"المحطة eNodeB",value:tower.map{String($0.eNodeB)})
            DetailRow(label:"القطاع",value:tower.map{String($0.sector)})
            DetailRow(label:"معرّف الخلية PCI 4G",value:RouterProtocol.pci(field["lte_pci"],nr:false))
            DetailRow(label:"القناة EARFCN",value:lteChannelText)
            DetailRow(label:"معرّف الخلية 5G",value:[field["nr5g_cell_id"],field["Z5g_CELL_ID"]].compactMap{$0}.first(where:{!$0.isEmpty}))
            DetailRow(label:"معرّف الخلية PCI 5G",value:RouterProtocol.pci(field["nr5g_pci"],nr:true))
            DetailRow(label:"القناة NR-ARFCN",value:nrChannelText)
            ForEach(snapshot.secondary) { cell in
                Divider()
                DetailRow(label:secondaryLabel(cell),value:secondaryChannelText(cell))
                DetailRow(label:"الإشارة RSRP / نسبة الإشارة SINR",value:secondarySignalText(cell),spokenValue:secondarySignalSpoken(cell))
            }
            Text("هوية eNodeB مشتقة من معرّف الخلية المبلّغ بصيغة Hex؛ معرّفات خلايا 5G قد لا تتوفر في NSA.").font(.caption).foregroundStyle(.secondary)
        }.surface(tint:MessiDesign.lte)
    }
    private func secondaryLabel(_ cell:RadioSnapshot.Secondary) -> String {
        "ثانوي B" + String(cell.band)
    }
    private func secondaryChannelText(_ cell:RadioSnapshot.Secondary) -> String {
        cell.channel + " · PCI " + (cell.pci ?? "—")
    }
    private func secondarySignalText(_ cell:RadioSnapshot.Secondary) -> String {
        metricNumber(cell.rsrp) + " dBm / " + metricNumber(cell.sinr) + " dB"
    }
    private func secondarySignalSpoken(_ cell:RadioSnapshot.Secondary) -> String {
        messiBidiIsolate(metricNumber(cell.rsrp)) + " ديسيبل ميلي واط، " +
            messiBidiIsolate(metricNumber(cell.sinr)) + " ديسيبل"
    }
    private var lteChannelText: String? {
        guard snapshot.liveLTE else { return nil }
        return snapshot.channel(nr:false).map { String($0) }
    }
    private var nrChannelText: String? {
        guard snapshot.liveNR else { return nil }
        return snapshot.channel(nr:true).map { String($0) }
    }
    private func neighborScanSpoken(_ cell:NeighborCell) -> String {
        let rsrp: String = messiBidiIsolate(metricNumber(cell.rsrp))
        let rsrq: String = messiBidiIsolate(metricNumber(cell.rsrq))
        return "خلية مجاورة، معرّف الخلية PCI \(cell.pci)، القناة EARFCN \(cell.channel)، الإشارة RSRP \(rsrp) ديسيبل ميلي واط، الجودة RSRQ \(rsrq) ديسيبل"
    }
    private var scanCard: some View {
        VStack(alignment:.leading,spacing:10) {
            MessiSectionHeader(title:"اكتشاف الخلايا المجاورة",icon:"dot.radiowaves.left.and.right",tint:MessiDesign.nr)
            NeighborControls(store:store)
            if !cap.lteCell {
                Text("قفل الخلية المجاورة غير متاح: لم يتأكد أمر قفل خلية 4G في هذا الفيرموير.")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal:false,vertical:true)
            }
            if !store.neighbors.isEmpty {
                ForEach(store.neighbors) { cell in
                    HStack {
                        VStack(alignment:.leading,spacing:4) {
                            Text("PCI \(cell.pci) • EARFCN \(cell.channel)").font(.subheadline.monospacedDigit())
                                .environment(\.layoutDirection,.leftToRight)
                            Text(metricNumber(cell.rsrp) + " dBm · RSRQ " + metricNumber(cell.rsrq)).font(.caption).foregroundStyle(.secondary)
                                .environment(\.layoutDirection,.leftToRight)
                            if cell.hasUnverifiedFormat {
                                Text("صيغة قراءة غير مؤكدة").font(.caption).foregroundStyle(.secondary)
                            } else if cell.pciRadixAmbiguous {
                                Text("صيغة PCI غير مؤكدة؛ القفل غير متاح").font(.caption).foregroundStyle(.secondary)
                            }
                        }.accessibilityElement(children:.combine)
                            .accessibilityLabel(neighborScanSpoken(cell))
                        Spacer()
                        Button("قفل") {
                            guard let id = store.connected?.id, store.canLockNeighbor(cell.id) else { return }
                            request = AdvancedRequest(router:id,epoch:store.epoch,command:.lteCell(cell.pci,cell.channel,false),
                                                      observedNeighbor:cell.id)
                        }.buttonStyle(.bordered).controlSize(.large)
                            .accessibilityLabel("قفل الخلية PCI \(cell.pci) قناة \(cell.channel)")
                            .accessibilityIdentifier("neighbor-lock-\(cell.id)")
                            .accessibilityHint(neighborLockHint(cell.id))
                            .disabled(!store.canLockNeighbor(cell.id) || !cap.lteCell)
                    }
                    if !store.canLockNeighbor(cell.id) || !cap.lteCell {
                        Text(neighborLockHint(cell.id))
                            .font(.caption).foregroundStyle(MessiDesign.warning)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    Divider()
                }
            }
            Text("PCI وEARFCN لا يكفيان لتحديد هوية البرج الكاملة؛ لا يتم تخمينها.").font(.caption).foregroundStyle(.secondary)
        }.surface(tint:MessiDesign.nr)
    }
    private var controls: some View {
        VStack(alignment:.leading,spacing:12) {
            MessiSectionHeader(title:"التحكم بالراوتر",icon:"slider.horizontal.3",tint:MessiDesign.accent)
            if let reason = store.applyHint {
                Label(reason,systemImage:"lock").font(.caption).foregroundStyle(.orange)
                    .accessibilityIdentifier("controls-reason")
            }
            Button(cap.inspected ? "إعادة فحص توافق الفيرموير" : "فحص توافق الفيرموير") {
                Task { await store.discoverAdvanced() }
            }.buttonStyle(.bordered).controlSize(.large).disabled(!store.canApply).accessibilityIdentifier("capability-check").accessibilityHint(applyHintText)
            if cap.serviceRead == .pending {
                Text("افحص ملفات الواجهة بالقراءة فقط قبل استخدام الأوامر المتقدمة.").font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(alignment:.leading,spacing:6) {
                    Text("ملف واجهة الراوتر · " + cap.serviceRead.label).accessibilityIdentifier("service-read")
                    Text("طلب ترددات 4G · " + (cap.lteBands ? "مؤكد" : "غير مؤكد"))
                    Text("طلب ترددات 5G · " + (cap.nrBands ? "مؤكد" : "غير مؤكد"))
                    Text(cap.restartEvidence.replacingOccurrences(of:"service.js",with:"ملف واجهة الراوتر")).accessibilityIdentifier("restart-evidence")
                    Text("اتصال/قطع بيانات الشبكة WAN · " + (cap.wan ? "مؤكد بصيغة المرجع" : "غير مؤكد"))
                        .accessibilityIdentifier("wan-evidence")
                    Text("وجود صيغة الطلب لا يضمن قبول الراوتر أو تغيّر الإعداد.")
                }.font(.caption).foregroundStyle(.secondary)
            }
            if !store.advancedResult.isEmpty { Text(store.advancedResult).font(.footnote).foregroundStyle(MessiDesign.accent) }
            if let command = store.lastAdvancedCommand { Text(command.readback(field)).font(.caption).foregroundStyle(.secondary) }
            Divider()
            modeControls.id(AdvancedSection.mode.rawValue)
            Divider()
            dnsControls.id(AdvancedSection.dns.rawValue)
            Divider()
            lockControls.id(AdvancedSection.cellLock.rawValue)
            Divider()
            secondaryControls.id(AdvancedSection.controls.rawValue)
        }.surface(tint:MessiDesign.accent)
    }
    private var modeControls: some View {
        VStack(alignment:.leading,spacing:8) {
            MessiSectionHeader(title:"وضع الشبكة",icon:"network",tint:MessiDesign.accent)
            DetailRow(label:"الوضع المضبوط",value:snapshot.configuredModeLabel)
            ForEach(NetworkMode.allCases.filter{cap.modes.contains($0)}) { mode in
                let current = NetworkMode.confirmed(store.fields) == mode
                Button { stage(.mode(mode)) } label: {
                    if current { Label(mode.title + " · الحالي",systemImage:"checkmark") }
                    else { Text(mode.title) }
                }.buttonStyle(.bordered).controlSize(.large)
                    .disabled(!store.canApply || current)
                    .accessibilityIdentifier("advanced-mode-\(mode.rawValue)")
                    .accessibilityHint(applyHintText)
                    .accessibilityAddTraits(current ? .isSelected : [])
            }
            if let old = store.previous?.mode, cap.modes.contains(old) {
                Button("استعادة الوضع السابق · " + old.title) { stage(.mode(old)) }
                    .buttonStyle(.bordered).controlSize(.large).disabled(!store.canApply)
                    .accessibilityIdentifier("advanced-mode-restore-previous").accessibilityHint(applyHintText)
            }
            DetailRow(label:"الاتصال الفعلي",value:RouterFieldText.networkType(field["network_type"]))
            if cap.modes.isEmpty {
                Text(cap.modeCommand ? "لم تتأكد قائمة أوضاع الشبكة في ملفات الإعداد." : "لم تتأكد صيغة أمر تغيير وضع الشبكة.").font(.caption).foregroundStyle(.secondary)
            } else if cap.modes.count == 1 {
                Text("لم يتأكد إلا خيار واحد من قائمة الواجهة. نوع الاتصال الحالي لا يحدد الأوضاع التي يمكن ضبطها.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var dnsApplyHint: String {
        disabledHint([applyHintText,
            cap.dns ? "" : "لم يتأكد أمر DNS المباشر في واجهة هذا الفيرموير",
            manualDNS == nil
                ? "تحقق من العناوين: الأساسي مطلوب، وكل عنوان IPv4 صحيح" : ""])
    }
    private var dnsAutomaticHint: String {
        disabledHint([applyHintText,
            cap.dns ? "" : "لم يتأكد أمر DNS المباشر في واجهة هذا الفيرموير"])
    }
    private var lteLockHint: String {
        disabledHint([applyHintText,
            cap.lteCell ? ""
                : "لم يتأكد أمر قفل خلية 4G أو إلغاء القفل في هذا الفيرموير",
            validLTE ? ""
                : "PCI من 0 إلى 503 وEARFCN من 0 إلى 262143، ولا يكونان صفرين معًا"])
    }
    private var lteUnlockHint: String {
        disabledHint([applyHintText,
            cap.lteCell ? ""
                : "لم يتأكد أمر قفل خلية 4G أو إلغاء القفل في هذا الفيرموير"])
    }
    private var resetBandsHint: String {
        disabledHint([applyHintText,
            resetBandsReady ? ""
                : "لم تتأكد صيغتا ترددات 4G و5G بعد؛ افحص التوافق أولًا"])
    }
    private var dnsControls: some View {
        VStack(alignment:.leading,spacing:8) {
            MessiSectionHeader(title:"عناوين DNS",icon:"server.rack",tint:MessiDesign.nr)
            DetailRow(label:"الوضع الحالي",value:RouterFieldText.dnsMode(field["dns_mode"]))
            DetailRow(label:"الأساسي",value:field["prefer_dns_manual"])
            DetailRow(label:"الثانوي",value:field["standby_dns_manual"])
            DetailRow(label:"عناوين DNS لـ IPv6",value:RouterFieldText.dnsMode(field["ipv6_dns_mode"]))
            entry("عنوان DNS الأساسي، مثال 1.1.1.1",value:$dns1).accessibilityIdentifier("dns-primary")
            entry("عنوان DNS الثانوي اختياري، مثال 8.8.8.8",value:$dns2).accessibilityIdentifier("dns-secondary")
            HStack {
                Button("تعبئة Cloudflare") { dns1 = "1.1.1.1"; dns2 = "1.0.0.1" }
                    .frame(minHeight:44).accessibilityIdentifier("dns-fill-cloudflare")
                Spacer()
                Button("تعبئة Google") { dns1 = "8.8.8.8"; dns2 = "8.8.4.4" }
                    .frame(minHeight:44).accessibilityIdentifier("dns-fill-google")
            }.font(.caption)
            Button("تطبيق DNS") {
                if let dns = manualDNS { stage(.dns(dns)) }
            }.buttonStyle(.bordered).controlSize(.large).disabled(!store.canApply || !cap.dns || manualDNS == nil).accessibilityIdentifier("dns-apply").accessibilityHint(dnsApplyHint)
            Button("DNS تلقائي") {
                if let dns = DNSChoice(primary:"",secondary:"",automatic:true) { stage(.dns(dns)) }
            }.buttonStyle(.bordered).controlSize(.large).disabled(!store.canApply || !cap.dns).accessibilityIdentifier("dns-automatic").accessibilityHint(dnsAutomaticHint)
            if manualDNS == nil {
                Text("تحقق من العناوين: الأساسي مطلوب، وكل عنوان IPv4 صحيح.").font(.caption).foregroundStyle(.orange)
            }
            if !cap.dns { Text("لم يتأكد أمر DNS المباشر في واجهة هذا الفيرموير.").font(.caption).foregroundStyle(.secondary) }
            Text("يُرسل بأمر DNS المباشر المذكور في ملفات واجهة الراوتر، غير مؤكد على الجهاز بعد، دون تعديل ملف APN. اليدوي يُبقي إعداد IPv6 المبلّغ كما هو، والتلقائي يجعل IPv6 تلقائيًا أيضًا.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var manualDNS: DNSChoice? {
        DNSChoice(primary:dns1,secondary:dns2,automatic:false)
    }
    private var lockControls: some View {
        VStack(alignment:.leading,spacing:8) {
            MessiSectionHeader(title:"قفل الخلية 4G",icon:"lock",tint:MessiDesign.lte)
            if !cap.lteCell { Text("لم يتأكد أمر قفل خلية 4G أو إلغاء القفل.").font(.caption).foregroundStyle(.secondary) }
            DetailRow(label:"القفل المبلّغ PCI / EARFCN",value:[field["lte_pci_lock"],field["lte_earfcn_lock"]].compactMap{$0}.joined(separator:" / "))
            if let cell = currentCell {
                Button("تعبئة الخلية الحالية") {
                    prefilledLTE = cell
                    pci = cell.pci.map { String($0) } ?? ""
                    channel = cell.channel.map { String($0) } ?? ""
                }.buttonStyle(.bordered).controlSize(.large).accessibilityIdentifier("lte-lock-prefill")
            }
            entry("معرّف الخلية PCI",value:$pci).accessibilityIdentifier("lte-lock-pci")
            entry("القناة EARFCN",value:$channel).accessibilityIdentifier("lte-lock-earfcn")
            if !validLTE {
                Text("PCI من 0 إلى 503 وEARFCN من 0 إلى 262143، ولا يكونان صفرين معًا.").font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button("قفل 4G") {
                    if let p = Int(pci.trimmingCharacters(in:.whitespacesAndNewlines)),
                       let c = Int(channel.trimmingCharacters(in:.whitespacesAndNewlines)) { stage(.lteCell(p,c,false)) }
                }.disabled(!store.canApply || !cap.lteCell || !validLTE).accessibilityIdentifier("lte-lock-apply").accessibilityHint(lteLockHint)
                Spacer()
                Button("إلغاء قفل 4G") { stage(.lteCell(0,0,true)) }.disabled(!store.canApply || !cap.lteCell).accessibilityIdentifier("lte-lock-unlock").accessibilityHint(lteUnlockHint)
            }.buttonStyle(.bordered).controlSize(.large)
            if !store.canApply || !cap.lteCell {
                Text(lteUnlockHint)
                    .font(.caption).foregroundStyle(MessiDesign.warning)
                    .fixedSize(horizontal:false,vertical:true)
            }
            if cap.nrCell {
                Divider()
                MessiSectionHeader(title:"قفل الخلية 5G",icon:"lock",tint:MessiDesign.nr)
                Text("أمر قفل 5G مذكور في ملفات الواجهة، غير مؤكد على الجهاز بعد.").font(.caption).foregroundStyle(.secondary)
                DetailRow(label:"القفل المبلّغ",value:RouterFieldText.nrCellLock(field["nr5g_cell_lock"]))
                nrLockForm
            } else { Text("لم يتأكد دعم قفل خلية 5G.").font(.caption).foregroundStyle(.secondary) }
            Text("قفل الخلية مختلف عن قفل التردد. قد يتطلب إلغاء القفل تحديث الاتصال أو إعادة التشغيل، ولا يُفترض أن ينجح على كل فيرموير.").font(.caption).foregroundStyle(.orange)
        }
    }
    private var secondaryControls: some View {
        VStack(alignment:.leading,spacing:8) {
            MessiSectionHeader(title:"الاتصال والاستعادة",icon:"arrow.clockwise",tint:MessiDesign.warning)
            Button("استعادة ترددات 4G و5G التلقائية") { stage(.resetBands) }.buttonStyle(.bordered).controlSize(.large).disabled(!store.canApply || !resetBandsReady).accessibilityIdentifier("bands-reset-automatic").accessibilityHint(resetBandsHint)
            if !resetBandsReady { Text("لم تتأكد صيغتا ترددات 4G و5G بعد؛ افحص التوافق أولًا.").font(.caption).foregroundStyle(.secondary) }
            if cap.wan {
                Button("اتصال بيانات الشبكة") { stage(.wan(true)) }.buttonStyle(.bordered).controlSize(.large).disabled(!store.canApply).accessibilityIdentifier("wan-connect").accessibilityHint(applyHintText)
                Button("قطع بيانات الشبكة") { stage(.wan(false)) }.buttonStyle(.bordered).controlSize(.large).disabled(!store.canApply).accessibilityIdentifier("wan-disconnect").accessibilityHint(applyHintText)
            } else { Text("اتصال بيانات الشبكة (WAN) غير مؤكد لهذا الفيرموير.").font(.caption).foregroundStyle(.secondary) }
            if cap.bridge {
                Text("وضع الجسر مذكور في ملفات الواجهة، غير مؤكد على الجهاز بعد.").font(.caption).foregroundStyle(.secondary)
                DetailRow(label:"وضع WAN",value:RouterFieldText.wanMode(field["opms_wan_mode"]))
                Button("تفعيل وضع الجسر") { stage(.bridge(true)) }.buttonStyle(.bordered).controlSize(.large).disabled(!store.canApply).accessibilityIdentifier("bridge-enable").accessibilityHint(applyHintText)
                Button("استعادة وضع الراوتر") { stage(.bridge(false)) }.buttonStyle(.bordered).controlSize(.large).disabled(!store.canApply).accessibilityIdentifier("bridge-restore-router").accessibilityHint(applyHintText)
            } else { Text("وضع الجسر غير مؤكد لهذا الفيرموير.").font(.caption).foregroundStyle(.secondary) }
            Text(store.restartHint).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("restart-reason")
            Button("إعادة تشغيل الراوتر",role:.destructive) { stage(.reboot) }
                .buttonStyle(.bordered).controlSize(.large)
                .tint(MessiDesign.danger).disabled(!store.canRestart)
                .frame(minHeight:44)
                .accessibilityIdentifier("restart-router")
                .accessibilityHint(Text(store.restartHint))
        }
    }
    // Mirror requireBands: proven capability or a router-reported mask.
    private var resetBandsReady: Bool {
        func reported(_ key:String) -> Bool { !(field[key] ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
        return (cap.lteBands || reported("lte_band_lock")) &&
            (cap.nrBands || reported("nr5g_band_mask") || reported("nr5g_nsa_band_lock") || reported("nr5g_sa_band_lock"))
    }
    private var validLTE: Bool {
        guard let p = Int(pci.trimmingCharacters(in:.whitespacesAndNewlines)),
              let c = Int(channel.trimmingCharacters(in:.whitespacesAndNewlines)) else { return false }
        return (0...503).contains(p) && (0...262143).contains(c) && (p != 0 || c != 0)
    }
    private var nrLockForm:some View {
        let target = NRLockTarget(field)
        let attached = nrDraft.observed != nil
        let changed = !nrDraft.matches(field)
        let nrFieldHint: String = attached
            ? "الحقل مقفل لأنه معبأ من الخلية الحالية؛ اختر الإدخال اليدوي لتعديله" : ""
        let nrApplyHint: String = disabledHint([applyHintText,
            changed ? "تغيّرت خلية 5G أو اختفت؛ أعد التعبئة قبل القفل" : "",
            nrDraft.command == nil
                ? "أكمل PCI وNR-ARFCN وتردد NR وSCS ضمن النطاقات الصحيحة قبل قفل 5G"
                : ""])
        return VStack(alignment:.leading,spacing:10) {
            Button("تعبئة الخلية الحالية") { nrDraft.fill(from:field) }
                .buttonStyle(.bordered).controlSize(.large).disabled(target == nil || store.lastUpdate == nil)
                .accessibilityIdentifier("nr-lock-prefill")
                .accessibilityHint(store.lastUpdate == nil
                    ? "زر التعبئة مقفل حتى تصل قراءة حديثة من الراوتر"
                    : (target == nil ? "زر التعبئة مقفل: لا خلية 5G حالية مبلّغ عنها في آخر قراءة" : ""))
            if target == nil || store.lastUpdate == nil {
                Text(store.lastUpdate == nil
                     ? "زر التعبئة مقفل حتى تصل قراءة حديثة من الراوتر."
                     : "زر التعبئة مقفل: لا خلية 5G حالية مبلّغ عنها في آخر قراءة.")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal:false,vertical:true)
            }
            if attached {
                if changed {
                    Label("تغيّرت خلية 5G أو اختفت. أعد التعبئة قبل القفل.",systemImage:"exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange).accessibilityIdentifier("nr-lock-changed")
                } else {
                    Text("الخلية الحالية · أدخل SCS المبلّغ عنه لهذه الخلية.").font(.footnote)
                        .accessibilityIdentifier("nr-lock-current")
                }
                Text("حقول PCI والقناة والتردد مقفلة لأنها معبأة من الخلية الحالية؛ اختر الإدخال اليدوي لتعديلها.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                Button("إدخال يدوي لخلية أخرى") { nrDraft = NRLockDraft() }
                    .buttonStyle(.bordered).controlSize(.large)
                    .frame(minHeight:44)
                    .accessibilityIdentifier("nr-lock-manual")
            } else {
                Text("إدخال يدوي · قد تختلف الخلية عن الخلية المتصلة.").font(.footnote)
            }
            Group {
                entry("معرّف الخلية PCI 5G",value:$nrDraft.pci,hint:nrFieldHint).accessibilityIdentifier("nr-lock-pci")
                entry("القناة NR-ARFCN",value:$nrDraft.channel,hint:nrFieldHint).accessibilityIdentifier("nr-lock-channel")
                entry("تردد NR (مثل 78)",value:$nrDraft.band,hint:nrFieldHint).accessibilityIdentifier("nr-lock-band")
            }.disabled(attached)
            entry("SCS (kHz) المبلّغ",value:$nrDraft.scs,hint:changed ? "الحقل مقفل: تغيّرت خلية 5G أو اختفت؛ أعد التعبئة قبل القفل" : "").disabled(changed)
                .accessibilityIdentifier("nr-lock-scs")
            if nrDraft.command == nil {
                Text("أكمل PCI وNR-ARFCN وتردد NR وSCS ضمن النطاقات الصحيحة قبل قفل 5G.").font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button("قفل 5G") {
                    guard nrDraft.matches(store.fields), let command = nrDraft.command else { return }
                    stage(command,nrSource:nrDraft.source)
                }.disabled(!store.canApply || changed || nrDraft.command == nil)
                    .accessibilityIdentifier("nr-lock-apply").accessibilityHint(nrApplyHint)
                Spacer()
                Button("إلغاء قفل 5G") { stage(.nrCell(0,0,0,0,true)) }.disabled(!store.canApply).accessibilityIdentifier("nr-lock-unlock").accessibilityHint(applyHintText)
            }.buttonStyle(.bordered).controlSize(.large)
            #if DEBUG && targetEnvironment(simulator)
            if CommandLine.arguments.contains("-offline-radio") && CommandLine.arguments.contains("-nr-lock-fixture") {
                Button("تبديل خلية الاختبار") {
                    store.fields["nr5g_action_channel"] = "642000"
                }.accessibilityIdentifier("nr-lock-switch-fixture")
            }
            #endif
        }.onChange(of:target) { _ in
            if !nrDraft.matches(store.fields) { nrDraft.scs = "" }
        }
    }
    private func entry(_ hint:String,value:Binding<String>,hint disabledHint:String = "") -> some View {
        // Short spoken label without the example: the placeholder
        // keeps the full hint, VoiceOver hears just the field name.
        let shortLabel = hint.split(separator:"،").first.map(String.init)?
            .split(separator:"(").first.map { $0.trimmingCharacters(in:.whitespaces) } ?? hint
        // Direction follows the placeholder: an Arabic hint (DNS,
        // SCS, تردد NR) reads RTL, a technical one (PCI, EARFCN)
        // stays LTR like the value being typed.
        let hintIsArabic = hint.unicodeScalars.contains {
            (0x0600...0x06FF).contains($0.value)
        }
        return VStack(alignment:.leading,spacing:4) {
            TextField(hint,text:value).keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
                .environment(\.layoutDirection,hintIsArabic ? .rightToLeft : .leftToRight)
                .frame(minHeight:44).accessibilityLabel(shortLabel)
                .accessibilityHint(disabledHint)
                // Reject over-long pastes whole; truncating could turn
                // one PCI/address into a different valid-looking one.
                .onChange(of:value.wrappedValue) { [old=value.wrappedValue] new in
                    if new.count > 45 { value.wrappedValue = old }
                }
            if value.wrappedValue.count >= 45 {
                Text("بلغت الحد الأقصى للإدخال (45 حرفًا).")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    private var applyHintText: String {
        store.canApply ? "" : (store.applyHint ?? "يلزم اتصال وقراءة حديثة قبل استخدام عناصر التحكم")
    }
    /// Every reason a button is disabled, spoken together: the
    /// shared apply gate plus this button's own capability/validity
    /// reason, instead of whichever one happened to be wired.
    private func disabledHint(_ reasons:[String]) -> String {
        reasons.filter { !$0.isEmpty }.joined(separator:"؛ ")
    }
    private func neighborLockHint(_ id:String) -> String {
        if !cap.lteCell { return "لم يتأكد أمر قفل خلية 4G في هذا الفيرموير" }
        if !store.canApply { return applyHintText }
        if !store.canLockNeighbor(id) {
            return "يلزم قراءة جوار حديثة وقابلة للقفل قبل قفل هذه الخلية"
        }
        return ""
    }
    private func stage(_ command:AdvancedCommand,nrSource:NRLockSource? = nil) {
        guard let id = store.connected?.id,store.canApply else { return }
        var observed: String?
        if case .lteCell(let pci,let channel,false) = command,
           prefilledLTE?.pci == pci && prefilledLTE?.channel == channel {
            observed = prefilledLTE?.id
        }
        request = AdvancedRequest(router:id,epoch:store.epoch,command:command,observedLTE:observed,nrSource:nrSource)
    }
}
