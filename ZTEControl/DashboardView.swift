import SwiftUI

/// Home board matching the approved mockup: connection status and
/// carrier, network-mode switch, 4G and 5G band-lock grids with an
/// apply button that opens the confirmation sheet, active bands, and
/// circular signal gauges — one board, real readings only.
struct DashboardView: View {
    @ObservedObject var store: RouterStore
    let wifiAvailable: Bool
    @State private var refreshNotice = ""
    @State private var draft = BandDraft()
    @State private var request: BandRequest?
    @State private var modeRequest: AdvancedRequest?
    @State private var notice = ""
    @AppStorage("messi.dashboard.professional") private var professional = false
    @State private var didResetProfessional = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var generationSize: CGFloat = 42

    private var mock: Bool { DashboardFixture.enabled }
    private var fields: [String:String] { mock ? DashboardFixture.fields : store.fields }
    private var snapshot: RadioSnapshot { RadioSnapshot(fields:fields) }

    private var evidence: DashboardEvidence {
        if mock {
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

    private var dashboardHeader: some View {
        let value: String = professional ? "محترف" : "مبسّط"
        let simpleTraits: AccessibilityTraits = professional ? [] : .isSelected
        let proTraits: AccessibilityTraits = professional ? .isSelected : []
        return HStack(alignment:.center,spacing:10) {
                    MessiScreenHeader(title:"لوحة تحكم الراوتر")
                    Menu {
                        Button { professional = false } label: {
                            if professional { Text("عرض مبسّط") }
                            else { Label("عرض مبسّط",systemImage:"checkmark") }
                        }.accessibilityAddTraits(simpleTraits)
                            .accessibilityIdentifier("home-display-simple")
                        Button { professional = true } label: {
                            if professional { Label("عرض محترف",systemImage:"checkmark") }
                            else { Text("عرض محترف") }
                        }.accessibilityAddTraits(proTraits)
                            .accessibilityIdentifier("home-display-professional")
                    } label: {
                        Image(systemName:"ellipsis.circle").frame(width:44,height:44)
                            .accessibilityHidden(true)
                    }.accessibilityIdentifier("home-display")
                        .accessibilityLabel("خيارات العرض")
                        .accessibilityValue(value)
                }
    }
    @ViewBuilder private func dashboardCards(_ data:DashboardEvidence) -> some View {
                statusCard(data)
                modeCard
                bandLockCard
                activeCard(data)
                qualityCard(data)
                if professional && data.fresh && !mock {
                    DualStatusCard(snapshot:snapshot)
                }
                if let text = data.suggestion { recommendation(text) }
                quickLinks
    }
    var body: some View {
        let data = evidence
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                dashboardHeader
                dashboardCards(data)
            }.padding(.horizontal,16).padding(.top,8).padding(.bottom,32)
        }.accessibilityIdentifier("main-scroll-home")
        .background(MessiDesign.canvas)
        .navigationBarHidden(true)
        .onAppear {
            #if DEBUG && targetEnvironment(simulator)
            // UI tests reset through a fixture flag instead of a
            // launch-argument value for the AppStorage key, which
            // would pin the mode for the whole run.
            if !didResetProfessional,
               CommandLine.arguments.contains("-reset-dashboard-professional") {
                didResetProfessional = true
                professional = false
            }
            #endif
        }
        .sheet(item:$request) { item in
            BandConfirmSheet(draft:item.draft,both:item.both,
                             note:confirmNote(item),
                             confirm:{ Task { await store.apply(item) } })
        }
        .alert(item:$modeRequest) { item in
            Alert(title:Text(item.command.title + "؟"),message:Text(item.command.warning),
                  primaryButton:.destructive(Text("تأكيد")) {
                      Task { await store.applyAdvanced(item.command,router:item.router,confirmedEpoch:item.epoch) }
                  },
                  secondaryButton:.cancel(Text("إلغاء")))
        }
        .onChange(of:store.connected?.id) { _ in
            request = nil; modeRequest = nil; notice = ""; refreshNotice = ""
            if store.connected == nil { draft = BandDraft() }
        }
        .announceChanges(of:notice)
        .announceChanges(of:refreshNotice)
        .capabilityDiscovery(store)
    }

    private func unsupportedConfigured(nr:Bool) -> [Int] {
        let configured = BandAudit.configured(snapshot,nr:nr) ?? []
        return configured.subtracting(nr ? RouterProtocol.nrBands : RouterProtocol.lteBands).sorted()
    }
    private func confirmNote(_ item:BandRequest) -> String {
        let base: String = item.both
            ? "يُطبّق " + messiBidiIsolate("4G") + " ثم " + messiBidiIsolate("5G") + " بأمرين منفصلين، والدمج يقرره البرج."
            : "سيتغير اختيار " + messiBidiIsolate(item.draft.generation) + " فقط."
        let n40: String = (item.both || item.draft.isNR)
            && item.draft.nr.values.contains(40)
            ? " تنبيه: دعم الفيرموير لقفل " + messiBidiIsolate("n40") + " غير مؤكد." : ""
        var outside: String = ""
        for nr in [false,true] where item.both || item.draft.isNR == nr {
            let bands = unsupportedConfigured(nr:nr)
            if !bands.isEmpty {
                let names: String = messiBidiIsolate(bands.map {
                    (nr ? "n" : "B") + String($0)
                }.joined(separator:" + "))
                let generation: String = messiBidiIsolate(nr ? "5G" : "4G")
                outside += " القناع المضبوط الحالي فيه \(names) خارج قائمة التطبيق؛ تطبيق اختيارك سيستبدل قناع \(generation) كله."
            }
        }
        let auto: String = (item.both
            ? (item.draft.lte.automatic || item.draft.nr.automatic)
            : item.draft.current.automatic)
            ? " «تلقائي» هنا قائمة ترددات التطبيق المرجعية، لا قائمة قدرات مؤكدة للفيرموير." : ""
        return "\(base) قد ينقطع الإنترنت مؤقتًا، ويتحقق التطبيق من القناع بعد التطبيق.\(n40)\(outside)\(auto)"
    }

    /// The actual reason a write is blocked, branch by branch over
    /// every component of `store.ready` (busy, Wi-Fi, connection,
    /// session recovery, model, fresh reading); when all of those
    /// pass but `ready` is still false, the app is inactive, which
    /// is the one component with no public flag.
    private var applyBlockReason: String? {
        if store.ready { return nil }
        if store.busy { return "عملية جارية الآن؛ انتظر انتهاءها." }
        if !store.wifiAvailable { return "لا توجد شبكة Wi-Fi محلية؛ اتصل بواي فاي الراوتر." }
        if store.connected == nil { return "اتصل بالراوتر أولًا." }
        if let reason = store.readOnlyReason { return reason }
        if !store.targetVerified { return "لم يتأكد طراز MC801A بعد." }
        if !store.readingFresh { return "بانتظار قراءة حديثة من الراوتر." }
        return "التطبيق غير نشط في المقدمة؛ أعد فتحه ثم حاول."
    }
    /// `canApply` adds an in-flight refresh on top of `ready`.
    private var canApplyBlockReason: String? {
        if store.canApply { return nil }
        if store.refreshing { return "جارٍ تحديث القراءة؛ انتظر انتهاءه." }
        return applyBlockReason ?? "غير متاح الآن."
    }

    // MARK: Status

    private func statusHeader(_ data:DashboardEvidence,fresh:Bool,provider:String?,
                              state:String,stateColor:Color,generation:String) -> some View {
        let providerText: String = provider
            ?? (store.connected == nil ? "المشغل يظهر بعد الاتصال" : "المشغل غير مبلّغ")
        let providerSpoken: String = "المشغل: " + (provider
            ?? (store.connected == nil ? "يظهر بعد الاتصال" : "غير مبلّغ"))
        let generationSpoken: String = generation == "—"
            ? "الجيل النشط غير معروف" : "الجيل النشط " + generation
        let bandsText: String = data.primary.map { $0.band ?? "—" }
            .joined(separator:" + ")
        let bandsSpoken: String = "الحوامل النشطة " + data.primary
            .map { $0.band ?? "غير معروف" }.joined(separator:" و")
        return HStack(alignment:.top,spacing:10) {
                VStack(alignment:.leading,spacing:6) {
                    if fresh { MessiStatusPill(text:"متصل الآن") }
                    Text(providerText)
                        .font(.title.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(providerSpoken)
                        .accessibilityIdentifier("home-provider")
                    Label(state,systemImage:fresh ? "checkmark.circle.fill" : "info.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(stateColor)
                        .accessibilityIdentifier("home-status")
                    if mock {
                        Text("معاينة محلية · بيانات تجريبية").font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("home-fixture-note")
                    } else if let date = store.lastUpdate {
                        HStack(spacing:6) {
                            Text("آخر قراءة").foregroundStyle(.secondary)
                            Text(FixtureClock.display(date),style:.time).monospacedDigit()
                        }.font(.caption)
                            .accessibilityElement(children:.combine)
                            .accessibilityLabel("آخر قراءة، " +
                                FixtureClock.display(date).formatted(date:.omitted,time:.shortened))
                            .accessibilityIdentifier("home-last-reading")
                    } else if !store.message.isEmpty {
                        Text(store.message).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal:false,vertical:true)
                            .accessibilityIdentifier("home-status-message")
                    }
                }
                Spacer(minLength:0)
                VStack(spacing:4) {
                    Image(systemName:"cellularbars").font(.title)
                        .foregroundStyle(MessiDesign.accent).accessibilityHidden(true)
                    Text(generation)
                        .font(.system(size:generationSize,weight:.bold,design:.rounded))
                        .foregroundStyle(LinearGradient(
                            colors:[MessiDesign.lte,MessiDesign.nr],
                            startPoint:.leading,endPoint:.trailing))
                        .environment(\.layoutDirection,.leftToRight)
                        .accessibilityLabel(generationSpoken)
                        .accessibilityIdentifier("home-active-radios")
                    // SA/NSA only from the reported attachment; never
                    // inferred from the configured mode alone.
                    if fresh && snapshot.liveNR
                        && (snapshot.attachment == .sa || snapshot.attachment == .nsa) {
                        Text(snapshot.attachment == .sa ? "SA" : "NSA")
                            .font(.caption.bold().monospacedDigit())
                            .foregroundStyle(.black)
                            .padding(.horizontal,9).padding(.vertical,3)
                            .background(MessiDesign.nr,in:RoundedRectangle(cornerRadius:7))
                            .environment(\.layoutDirection,.leftToRight)
                            .accessibilityLabel(snapshot.attachment == .sa
                                                ? "وضع 5G مستقل SA" : "وضع 5G غير مستقل NSA")
                            .accessibilityIdentifier("home-attachment")
                    }
                    if !data.primary.isEmpty {
                        Text(bandsText)
                            .font(.caption.bold().monospacedDigit()).foregroundStyle(.secondary)
                            .environment(\.layoutDirection,.leftToRight)
                            .accessibilityLabel(bandsSpoken)
                            .accessibilityIdentifier("home-active-carrier-bands")
                    }
                }
            }
    }
    @ViewBuilder private func statusNotices(fresh:Bool) -> some View {
            if !refreshNotice.isEmpty {
                Text(refreshNotice).font(.caption).foregroundStyle(.orange)
                    .accessibilityIdentifier("home-refresh-notice")
            }
            if fresh && !mock,
               let reason = store.readOnlyReason ??
                   (store.targetVerified ? nil : "وضع قراءة فقط · الطراز غير مؤكد") {
                Label(reason,systemImage:"lock").font(.caption)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("home-read-only-reason")
            }
    }
    @ViewBuilder private func statusStats(fresh:Bool) -> some View {
            if typeSize.isAccessibilitySize {
                VStack(spacing:10) {
                    HStack(spacing:8) {
                        stat("التنزيل","arrow.down",fresh ? meter.down : nil,"Mbps",id:"home-stat-download",spokenUnit:"ميغابت في الثانية")
                        stat("الرفع","arrow.up",fresh ? meter.up : nil,"Mbps",id:"home-stat-upload",spokenUnit:"ميغابت في الثانية")
                    }
                    HStack(spacing:8) {
                        stat("مدة الاتصال","clock",nil,nil,text:fresh ? sessionText : nil,id:"home-stat-session")
                        stat("حرارة الجهاز","thermometer.medium",nil,nil,text:fresh ? temperatureText : nil,id:"home-stat-temperature",spokenUnit:"درجة مئوية")
                    }
                }
            } else {
                // One row of four stats split by vertical dividers,
                // as in the approved status card.
                HStack(alignment:.top,spacing:8) {
                    stat("التنزيل","arrow.down",fresh ? meter.down : nil,"Mbps",id:"home-stat-download",spokenUnit:"ميغابت في الثانية")
                    Divider().frame(height:44).overlay(MessiDesign.cardBorder)
                    stat("الرفع","arrow.up",fresh ? meter.up : nil,"Mbps",id:"home-stat-upload",spokenUnit:"ميغابت في الثانية")
                    Divider().frame(height:44).overlay(MessiDesign.cardBorder)
                    stat("مدة الاتصال","clock",nil,nil,text:fresh ? sessionText : nil,id:"home-stat-session")
                    Divider().frame(height:44).overlay(MessiDesign.cardBorder)
                    stat("حرارة الجهاز","thermometer.medium",nil,nil,text:fresh ? temperatureText : nil,id:"home-stat-temperature",spokenUnit:"درجة مئوية")
                }
            }
    }
    @ViewBuilder private func statusProbe(_ data:DashboardEvidence) -> some View {
            if let probe = data.probe {
                Text("التأخير: " + probeLine(probe))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityLabel("تأخير الاتصال: " + probeSpoken(probe))
                    .accessibilityIdentifier("home-probe")
            } else {
                Text("التأخير: لا قياس حديث لهذه الوصلة بعد — شغّله من خدمات ← بنق الألعاب").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityLabel("تأخير الاتصال: لا قياس حديث لهذه الوصلة بعد")
                    .accessibilityIdentifier("home-delay-unavailable")
            }
    }
    @ViewBuilder private func statusConnect(connected:Bool) -> some View {
            if !connected && !store.busy {
                if let profile = store.profiles.first, store.profiles.count == 1 {
                    Button { Task { await store.connect(profile) } } label: {
                        Text("اتصال بـ " + profile.name)
                            .frame(minHeight:44).contentShape(Rectangle())
                    }
                        .buttonStyle(.borderedProminent).controlSize(.large).tint(MessiDesign.accent).foregroundStyle(.black)
                        .accessibilityIdentifier("home-connect-\(profile.id.uuidString)")
                }
                Button { store.tab = MessiTab.settings.rawValue } label: {
                    Text("الأجهزة والإعدادات").frame(minHeight:44).contentShape(Rectangle())
                }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("home-devices-settings")
            }
    }
    private func statusCard(_ data:DashboardEvidence) -> some View {
        let fresh = data.fresh
        let connected = store.connected != nil || mock
        let state: String
        if store.busy { state = "جارٍ الاتصال أو تنفيذ طلب" }
        else if fresh { state = "قراءة حديثة" }
        else if connected { state = "بانتظار استعادة القراءة" }
        else if !wifiAvailable { state = "بانتظار شبكة لاسلكية" }
        else { state = "غير متصل بالراوتر" }
        let generation: String = statusGeneration(fresh:fresh)
        let provider: String? = fresh ? statusProvider : nil
        let stateColor: Color = fresh ? MessiDesign.accent : Color.white
        let glowTint: Color = fresh ? MessiDesign.accent : MessiDesign.warning
        return VStack(alignment:.leading,spacing:12) {
            statusHeader(data,fresh:fresh,provider:provider,state:state,
                         stateColor:stateColor,generation:generation)
            statusNotices(fresh:fresh)
            Divider().overlay(MessiDesign.cardBorder)
            statusStats(fresh:fresh)
            statusProbe(data)
            statusConnect(connected:connected)
        }.glowCard(tint:glowTint)
    }

    // Typed pieces, not one chained expression: build #52 failed
    // type-checking the inline concatenation in reasonable time.
    private func probeLine(_ probe:GameRecord) -> String {
        let server: String = probe.serverTitle.map { messiBidiIsolate($0) + " · " } ?? ""
        let median: String = probe.summary.median.map(technicalNumber) ?? "—"
        let jitter: String = probe.summary.jitter.map(technicalNumber) ?? "—"
        let time: String = FixtureClock.display(probe.date)
            .formatted(date:.omitted,time:.shortened)
        let medianText: String = messiBidiIsolate(median + " ms")
        let jitterText: String = messiBidiIsolate(jitter + " ms")
        let timeText: String = messiBidiIsolate(time)
        return "\(server)الوسيط \(medianText) · تذبذب \(jitterText) · \(timeText)"
    }
    private func probeSpoken(_ probe:GameRecord) -> String {
        let server: String = probe.serverTitle.map { $0 + "، " } ?? ""
        let median: String = probe.summary.median.map(technicalNumber) ?? "غير متاح"
        let jitter: String = probe.summary.jitter.map(technicalNumber) ?? "غير متاح"
        let time: String = FixtureClock.display(probe.date)
            .formatted(date:.omitted,time:.shortened)
        let medianText: String = messiBidiIsolate(median)
        let jitterText: String = messiBidiIsolate(jitter)
        return "\(server)الوسيط \(medianText) مللي ثانية، تذبذب \(jitterText) مللي ثانية، وقت القياس \(time)"
    }

    private func statusGeneration(fresh:Bool) -> String {
        guard fresh else { return "—" }
        if snapshot.liveNR { return "5G" }
        if snapshot.liveLTE { return "4G" }
        return "—"
    }
    private var statusProvider: String? { RouterFieldText.provider(fields) }
    private var sessionText: String? { RouterFieldText.duration(meter.sessionSeconds) }
    private var temperatureText: String? {
        // Only a plausible numeric reading is shown; a raw field
        // such as a status string must not become a temperature.
        for key in ["pm_modem_5g","pm_sensor_mdm"] {
            if let value = RadioNumber.double(fields[key],range:-20...120) {
                return technicalNumber(value) + "°"
            }
        }
        return nil
    }
    private func stat(_ title:String,_ icon:String,_ value:Double?,_ unit:String?,
                      text:String? = nil,id:String,spokenUnit:String? = nil) -> some View {
        let spokenValue: String
        if let text {
            spokenValue = spokenUnit.map { text.replacingOccurrences(of:"°",with:"") + " " + $0 } ?? text
        } else if let value {
            spokenValue = messiBidiIsolate(technicalNumber(value)) + " " + (spokenUnit ?? unit ?? "")
        } else {
            spokenValue = "غير متاح"
        }
        return VStack(alignment:.center,spacing:3) {
            Label(title,systemImage:icon).font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
            if let text {
                Text(text).font(.subheadline.bold().monospacedDigit())
                    .fixedSize(horizontal:false,vertical:true)
            } else if let value {
                HStack(alignment:.firstTextBaseline,spacing:3) {
                    Text(technicalNumber(value)).font(.subheadline.bold().monospacedDigit())
                    Text(unit ?? "").font(.caption2).foregroundStyle(.secondary)
                }.environment(\.layoutDirection,.leftToRight)
            } else {
                Text("غير متاح").font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth:.infinity,alignment:.center)
            .accessibilityElement(children:.combine)
            .accessibilityLabel(title)
            .accessibilityValue(spokenValue)
            .accessibilityIdentifier(id)
    }

    // MARK: Network mode

    private var modeCard: some View {
        let confirmed: NetworkMode? = store.readingFresh ? NetworkMode.confirmed(fields) : nil
        let modes = store.capabilities.modes
        let autoModes: [NetworkMode] = [.auto,.autoAlt,.networkAuto]
        let autoMode: NetworkMode? = autoModes.first { modes.contains($0) }
        let autoSelected: Bool = confirmed.map { autoModes.contains($0) } ?? false
        let nsaMode: NetworkMode? = modes.contains(.nsa) ? .nsa : nil
        let lteMode: NetworkMode? = modes.first { $0 == .lte }
        let missingModes: [String] = [(autoMode,"تلقائي"),(nsaMode,"5G NSA"),(lteMode,"4G فقط")]
            .filter { $0.0 == nil }.map(\.1)
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                MessiSectionHeader(title:"وضع الشبكة",icon:"globe",tint:MessiDesign.nr)
                Text("تبديل 4G و5G").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }
            // One segmented bar holding all three modes, as in the
            // mockup, instead of three separate buttons.
            HStack(spacing:0) {
                modeButton("تلقائي",autoMode,selected:autoSelected,id:"auto")
                Divider().frame(height:26).overlay(MessiDesign.cardBorder)
                // The NSA button sends NSA only; SA is a different
                // mode and must never hide behind this label.
                modeButton("5G NSA",nsaMode,selected:confirmed == .nsa,id:"nsa")
                Divider().frame(height:26).overlay(MessiDesign.cardBorder)
                modeButton("4G فقط",lteMode,selected:confirmed == .lte,id:"lte")
            }.padding(4)
                .background(MessiDesign.tile,in:RoundedRectangle(cornerRadius:15))
                .overlay(RoundedRectangle(cornerRadius:15)
                    .stroke(MessiDesign.cardBorder,lineWidth:1.2))
                .accessibilityElement(children:.contain)
            if confirmed == .sa {
                Text("الوضع الحالي 5G SA فقط، وهو مختلف عن 5G NSA.")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("home-mode-sa-note")
            }
            if !missingModes.isEmpty {
                Text(missingModesText(missingModes))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("home-mode-unavailable")
            }
        }.surface(tint:MessiDesign.nr)
    }

    private func missingModesText(_ missingModes:[String]) -> String {
        let names: String = missingModes.joined(separator:"، ")
        let reason: String
        if store.connected == nil {
            reason = "اتصل بالراوتر لتبديل وضع الشبكة وفحص توافقه."
        } else if store.capabilities.inspected {
            reason = "لم تتأكد هذه الأوضاع في هذا الفيرموير بعد اكتمال فحص التوافق."
        } else {
            reason = "لم تتأكد هذه الأوضاع في واجهة الفيرموير بعد؛ يكتمل الفحص تلقائيًا عند الاتصال."
        }
        return "أوضاع غير متاحة: \(names). \(reason)"
    }
    private func modeButton(_ title:String,_ mode:NetworkMode?,selected:Bool,id:String) -> some View {
        Button {
            guard let mode, let id = store.connected?.id else { return }
            modeRequest = AdvancedRequest(router:id,epoch:store.epoch,command:.mode(mode))
        } label: {
            HStack(spacing:4) {
                if selected { Image(systemName:"checkmark").font(.caption.bold()).accessibilityHidden(true) }
                Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                    .fixedSize(horizontal:false,vertical:true)
            }.foregroundStyle(selected ? Color.black : Color.white)
                .frame(maxWidth:.infinity,minHeight:46)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius:11)
                            .fill(LinearGradient(colors:[MessiDesign.lte,MessiDesign.accent],
                                                 startPoint:.leading,endPoint:.trailing))
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius:11))
        }.buttonStyle(.plain)
            .disabled(mode == nil || selected || !store.canApply)
            .opacity(!selected && (mode == nil || !store.canApply) ? 0.45 : 1)
            .accessibilityIdentifier("home-mode-" + id)
            .accessibilityLabel("وضع الشبكة: " + title)
            .accessibilityHint(modeHint(title,mode,selected:selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func modeHint(_ title:String,_ mode:NetworkMode?,selected:Bool) -> String {
        if selected { return "هذا هو وضع الشبكة الحالي." }
        if mode == nil {
            return store.capabilities.inspected
                ? "غير متاح: لم يتأكد وضع " + title + " في هذا الفيرموير."
                : "غير متاح: لم تتأكد إتاحة وضع " + title + " بعد؛ يكتمل فحص التوافق عند الاتصال."
        }
        if !store.canApply { return "غير متاح الآن: " + (canApplyBlockReason ?? "غير متاح الآن.") }
        return "يطلب تأكيدًا قبل تبديل وضع الشبكة إلى " + title + "."
    }

    // MARK: Band lock

    private var bandLockHeader: some View {
        return HStack {
                MessiSectionHeader(title:"قفل الترددات",icon:MessiDesign.Symbol.bands,tint:MessiDesign.accent)
                Button {
                    if store.connected == nil {
                        messiAnnounceRepeat(current:notice,new:"اتصل بالراوتر أولًا لتحرير القناع المضبوط."); notice = "اتصل بالراوتر أولًا لتحرير القناع المضبوط."
                    } else if !store.readingFresh {
                        messiAnnounceRepeat(current:notice,new:"القراءة ليست حديثة؛ لم يُنسخ قناع قديم إلى الاختيار. انتظر قراءة حديثة."); notice = "القراءة ليست حديثة؛ لم يُنسخ قناع قديم إلى الاختيار. انتظر قراءة حديثة."
                    } else if BandAudit.configured(snapshot,nr:false) == nil && BandAudit.configured(snapshot,nr:true) == nil {
                        messiAnnounceRepeat(current:notice,new:"لا قناع مضبوط معروف بعد؛ انتظر قراءة حديثة."); notice = "لا قناع مضبوط معروف بعد؛ انتظر قراءة حديثة."
                    } else {
                        let copied = editConfigured()
                        messiAnnounceRepeat(current:notice,new:copied.isEmpty
                            ? "القناع المضبوط خارج قائمة التطبيق؛ لم يُنسخ إلى الاختيار."
                            : "نُسخ القناع المضبوط (" + copied.joined(separator:" و") + ") إلى الاختيار للتحرير؛ لم يُرسل شيء.")
                        notice = copied.isEmpty
                            ? "القناع المضبوط خارج قائمة التطبيق؛ لم يُنسخ إلى الاختيار."
                            : "نُسخ القناع المضبوط (" + copied.joined(separator:" و") + ") إلى الاختيار للتحرير؛ لم يُرسل شيء."
                    }
                } label: {
                    Label("تحرير المضبوط",systemImage:"arrow.counterclockwise").font(.caption.weight(.semibold))
                        .frame(minHeight:44).contentShape(Rectangle())
                }.foregroundStyle(MessiDesign.nr)
                    .accessibilityIdentifier("home-band-reset")
            }
    }
    @ViewBuilder private var bandLockWarnings: some View {
            if draft.nr.values.contains(40) {
                Label("اخترت n40 ودعم الفيرموير لقفلها غير مؤكد.",systemImage:"exclamationmark.triangle")
                    .font(.caption.weight(.semibold)).foregroundStyle(MessiDesign.warning)
                    .accessibilityIdentifier("home-n40-warning")
            }
            if let warning = maskWarning(nr:false) {
                Label(warning,systemImage:"exclamationmark.triangle")
                    .font(.caption).foregroundStyle(MessiDesign.warning)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("home-mask-warning-4G")
            }
            if let warning = maskWarning(nr:true) {
                Label(warning,systemImage:"exclamationmark.triangle")
                    .font(.caption).foregroundStyle(MessiDesign.warning)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("home-mask-warning-5G")
            }
            Text("الشريط أسفل الشريحة يعني القناع المضبوط، والنقطة تعني حاملًا نشطًا، والتعبئة تعني اختيارك، و«؟» تعني دعم فيرموير غير مؤكد.")
                .font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityIdentifier("home-band-legend")
            if !resultText.isEmpty {
                Text(resultText).font(.footnote).foregroundStyle(MessiDesign.accent)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("home-band-result")
            }
            if let readiness = bandReadiness {
                Text(readiness).font(.caption).foregroundStyle(Color.orange)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("home-band-readiness")
            }
            if !(draft.lte.valid || draft.nr.valid) {
                Text("اختر ترددًا أو أكثر، أو اضغط تلقائي").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityIdentifier("home-band-choice-needed")
            }
    }
    private var bandLockCard: some View {
        VStack(alignment:.leading,spacing:14) {
            bandLockHeader
            bandGrid(nr:false)
            bandGrid(nr:true)
            DisclosureGroup {
                bandGrid(nr:false,extras:true).padding(.top,10)
                bandGrid(nr:true,extras:true).padding(.top,10)
            } label: {
                Text("باقي الترددات").frame(minHeight:44).contentShape(Rectangle())
            }.font(.subheadline.weight(.medium)).tint(MessiDesign.accent)
                .accessibilityIdentifier("home-extra-bands")
            bandLockWarnings
            Button { stageApply() } label: {
                Label("تطبيق",systemImage:applyDisabled ? "lock.fill" : "checkmark")
                    .font(.headline).frame(maxWidth:.infinity,minHeight:52)
                    .contentShape(Rectangle())
            }.buttonStyle(ApplyBandStyle(tint:MessiDesign.accent))
                .disabled(applyDisabled)
                .accessibilityLabel("تطبيق قفل الترددات المختارة")
                .accessibilityHint(applyHint)
                .accessibilityIdentifier("home-apply-draft")
            NavigationLink { BandView(store:store) } label: {
                Label("إدارة الترددات الكاملة: مجموعات ومفضلة ودمج",systemImage:"slider.horizontal.3")
                    .font(.caption.weight(.semibold)).frame(minHeight:44)
                    .contentShape(Rectangle())
            }.foregroundStyle(MessiDesign.nr)
                .accessibilityIdentifier("home-bands-full")
        }.surface(tint:MessiDesign.accent)
    }

    private func maskWarning(nr:Bool) -> String? {
        guard store.readingFresh else { return nil }
        let outside: [Int] = unsupportedConfigured(nr:nr)
        guard !outside.isEmpty else { return nil }
        let prefix: String = nr ? "n" : "B"
        let list: String = outside.map { prefix + String($0) }.joined(separator:" + ")
        let generation: String = nr ? "5G" : "4G"
        return "القناع المضبوط " + messiBidiIsolate(generation) + " فيه " +
            messiBidiIsolate(list) +
            " خارج قائمة التطبيق؛ لا يظهر في الشبكة ولا يُحرّر هنا."
    }
    private var bandReadiness: String? {
        guard draft.lte.valid || draft.nr.valid else { return nil }
        return applyBlockReason
    }
    private var applyDisabled: Bool {
        !store.ready || !(draft.lte.valid || draft.nr.valid)
    }
    private var applyHint: String {
        if !(draft.lte.valid || draft.nr.valid) {
            let base = "غير متاح: اختر ترددًا أو أكثر، أو اضغط تلقائي أولًا."
            return applyBlockReason.map { base + " " + $0 } ?? base
        }
        if let reason = applyBlockReason { return "غير متاح الآن: " + reason }
        return "يفتح تأكيدًا يعرض الترددات المختارة قبل إرسالها."
    }
    private var resultText: String {
        [notice,store.combinedResult.isEmpty ? store.bandResult : store.combinedResult]
            .filter { !$0.isEmpty }.joined(separator:"\n")
    }

    private func bandGrid(nr:Bool,extras:Bool = false) -> some View {
        var probe = BandDraft(); probe.isNR = nr
        let bands = (extras ? probe.extras : probe.common).sorted()
        let tint = nr ? MessiDesign.nr : MessiDesign.lte
        let choice = nr ? draft.nr : draft.lte
        let generation: String = nr ? "5G" : "4G"
        let gridTitle: String = "ترددات \(generation)\(extras ? " الإضافية" : "")"
        let allBands: Set<Int> = Set(probe.common + probe.extras)
        let allSelected: Bool = choice.values == allBands
        return VStack(alignment:.leading,spacing:8) {
            HStack(spacing:8) {
                Text(generation).font(.caption.bold().monospacedDigit()).foregroundStyle(.black)
                    .padding(.horizontal,9).padding(.vertical,3)
                    .background(tint,in:RoundedRectangle(cornerRadius:7))
                    .environment(\.layoutDirection,.leftToRight)
                    .accessibilityHidden(true)
                Text(gridTitle)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal:false,vertical:true)
                Spacer()
                // The extras grids share the same choice, so repeating
                // «تلقائي»/«الكل» here only duplicated the same two
                // buttons (same labels, same actions) under
                // «باقي الترددات»; they live on the common grid only.
                if !extras {
                    Button {
                        setChoice(nr:nr,choice.automatic ? BandChoice() : .auto)
                    } label: {
                        Text(choice.automatic ? "تلقائي ✓" : "تلقائي")
                            .font(.caption.weight(.semibold)).foregroundStyle(tint)
                            .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                    }.accessibilityAddTraits(choice.automatic ? .isSelected : [])
                        .accessibilityIdentifier(nr ? "home-auto-5G" : "home-auto-4G")
                        .accessibilityLabel("تلقائي ترددات \(generation)")
                    Button {
                        setChoice(nr:nr,BandChoice(values:allBands))
                    } label: {
                        Text(allSelected ? "الكل ✓" : "الكل")
                            .font(.caption.weight(.semibold)).foregroundStyle(tint)
                            .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                    }.accessibilityAddTraits(allSelected ? .isSelected : [])
                        .accessibilityIdentifier(nr ? "home-all-5G" : "home-select-all")
                        .accessibilityLabel("اختيار كل ترددات \(generation)")
                }
            }
            LazyVGrid(columns:bandColumns,spacing:6) {
                ForEach(bands,id:\.self) { band in
                    bandChip(band,nr:nr,tint:tint,choice:choice)
                }
            }
        }
    }

    private var bandColumns: [GridItem] {
        // Six columns as in the mockup at the approved width; the
        // adaptive minimum drops columns on narrow screens instead
        // of crushing chips below a 44pt touch target, and fewer
        // still at accessibility Dynamic Type sizes.
        if typeSize.isAccessibilitySize {
            return Array(repeating:GridItem(.flexible(),spacing:6),count:3)
        }
        return [GridItem(.adaptive(minimum:52),spacing:6)]
    }

    private func bandChip(_ band:Int,nr:Bool,tint:Color,choice:BandChoice) -> some View {
        let name: String = (nr ? "n" : "B") + String(band)
        let unverified: Bool = nr && RouterProtocol.unverifiedNRBands.contains(band)
        let chosen: Bool = choice.values.contains(band)
        let active: Bool = store.readingFresh && BandAudit.activity(snapshot,nr:nr,band:band) == .active
        let configured: Bool = store.readingFresh &&
            BandAudit.configured(snapshot,nr:nr)?.contains(band) == true
        return MessiBandChip(name:name,tint:tint,chosen:chosen,active:active,
                             configured:configured,unverified:unverified) {
            var next = choice; next.toggle(band); setChoice(nr:nr,next)
        }.accessibilityIdentifier("band-home-" + name)
    }

    private func setChoice(nr:Bool,_ choice:BandChoice) {
        if nr { draft.nr = choice } else { draft.lte = choice }
        notice = ""
        if !store.busy { store.bandResult = ""; store.combinedResult = "" }
    }

    private func stageApply() {
        guard let id = store.connected?.id else { return }
        notice = ""
        var staged = draft
        staged.isNR = !draft.lte.valid && draft.nr.valid
        request = BandRequest(router:id,draft:staged,
                              both:draft.lte.valid && draft.nr.valid,epoch:store.epoch)
    }

    // The draft is never seeded automatically: a pre-filled draft
    // looks like a choice the user made (and, when the configured
    // mask is the whole list, like select-all). The configured mask
    // is shown by the chip bar; copying it into the draft happens
    // only from the explicit edit button on a fresh reading.
    @discardableResult
    private func editConfigured() -> [String] {
        var copied = [String]()
        for nr in [false,true] {
            guard let configured = BandAudit.configured(snapshot,nr:nr), !configured.isEmpty,
                  configured.isSubset(of:Set(nr ? RouterProtocol.nrBands : RouterProtocol.lteBands))
            else {
                // A generation that could not be copied must not
                // keep an older draft choice: Apply would send it
                // alongside the copied one while the notice names
                // only the copied generation.
                if nr { draft.nr = BandChoice(values:[]) }
                else { draft.lte = BandChoice(values:[]) }
                continue
            }
            if nr { draft.nr = BandChoice(values:configured) }
            else { draft.lte = BandChoice(values:configured) }
            copied.append(nr ? "5G" : "4G")
        }
        return copied
    }

    // MARK: Active + quality

    private func primaryRows(_ data:DashboardEvidence)
        -> [(offset:Int, element:MeasuredCell)] {
        Array(data.primary.enumerated())
    }
    private func activeRow(_ cell:MeasuredCell) -> some View {
        let generation: String = cell.nr ? "5G" : "4G"
        let tint: Color = cell.nr ? MessiDesign.nr : MessiDesign.lte
        let detail: String = [cell.bandwidth.map { technicalNumber($0) + " MHz" },
                              cell.channel.map { (cell.nr ? "ARFCN " : "EARFCN ") + String($0) }]
                                .compactMap { $0 }.joined(separator:" • ")
        return HStack(spacing:10) {
                    Text(generation).font(.caption.bold().monospacedDigit()).foregroundStyle(.black)
                        .padding(.horizontal,9).padding(.vertical,4)
                        .background(tint,
                                    in:RoundedRectangle(cornerRadius:8))
                        .environment(\.layoutDirection,.leftToRight)
                    VStack(alignment:.leading,spacing:2) {
                        Text(cell.band ?? "التردد غير معروف").font(.headline.monospacedDigit())
                            .environment(\.layoutDirection,.leftToRight)
                        Text(detail)
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .environment(\.layoutDirection,.leftToRight)
                    }
                    Spacer()
                    VStack(spacing:1) {
                        Text("معرّف الخلية PCI").font(.caption2).foregroundStyle(.secondary)
                        Text(cell.pci.map(String.init) ?? "—")
                            .font(.subheadline.bold().monospacedDigit())
                    }.padding(.horizontal,10).padding(.vertical,6)
                        .background(MessiDesign.tile,in:RoundedRectangle(cornerRadius:10))
                        .overlay(RoundedRectangle(cornerRadius:10)
                            .stroke(MessiDesign.cardBorder,lineWidth:1.2))
                        .environment(\.layoutDirection,.leftToRight)
                }.accessibilityElement(children:.combine)
                    .accessibilityLabel(activeCarrierLabel(cell))
                    .accessibilityIdentifier(activeCarrierIdentifier(cell))
    }
    private func activeCard(_ data:DashboardEvidence) -> some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                MessiSectionHeader(title:"الترددات الأساسية النشطة",icon:"dot.scope",tint:MessiDesign.accent)
                if !data.primary.isEmpty { MessiStatusPill(text:"نشط",spoken:"الترددات النشطة الآن") }
            }
            if data.primary.isEmpty {
                Text("لا توجد قراءة مؤكدة").foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityLabel("الترددات الأساسية النشطة: لا توجد قراءة مؤكدة")
                    .accessibilityIdentifier("home-active-empty")
            }
            // Plain rows split by dividers, no tile per carrier; the
            // PCI value sits in its own small box as in the mockup.
            ForEach(primaryRows(data),id:\.element.id) { entry in
                let index: Int = entry.offset
                let cell: MeasuredCell = entry.element
                if index > 0 { Divider().overlay(MessiDesign.cardBorder) }
                activeRow(cell)
            }
        }.surface(tint:MessiDesign.accent)
    }
    private func activeCarrierLabel(_ cell:MeasuredCell) -> String {
        var parts: [String] = ["حامل نشط " + (cell.nr ? "5G" : "4G"),
                               "التردد " + (cell.band ?? "غير معروف")]
        if let width = cell.bandwidth {
            parts.append("العرض " + messiBidiIsolate(technicalNumber(width)) + " ميغاهرتز")
        }
        if let channel = cell.channel {
            parts.append("القناة " + (cell.nr ? "ARFCN " : "EARFCN ") + String(channel))
        }
        parts.append("PCI " + (cell.pci.map(String.init) ?? "غير معروف"))
        return parts.joined(separator:"، ")
    }

    private func activeCarrierIdentifier(_ cell:MeasuredCell) -> String {
        let generation: String = cell.nr ? "5G" : "4G"
        let band: String = cell.band ?? "unknown"
        let channel: String = cell.channel.map(String.init) ?? "unknown"
        let pci: String = cell.pci.map(String.init) ?? "unknown"
        return "home-active-\(generation)-\(band)-\(channel)-\(pci)"
    }
    private func carrierHeading(_ cell:MeasuredCell) -> String {
        let generation: String = cell.nr ? "5G" : "4G"
        let band: String = cell.band ?? "—"
        return "\(generation) · \(band)"
    }
    private func carrierHeadingSpoken(_ cell:MeasuredCell,primary:Bool) -> String {
        let generation: String = cell.nr ? "5G" : "4G"
        let band: String = cell.band ?? "غير معروف"
        return primary ? "الحامل الأساسي \(generation)، تردد \(band)"
            : "الحامل \(generation)، تردد \(band)"
    }
    private func qualityCard(_ data:DashboardEvidence) -> some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                MessiSectionHeader(title:"جودة الإشارة",icon:"chart.bar.fill",tint:MessiDesign.nr)
                if data.fresh { MessiStatusPill(text:"مباشر",tint:MessiDesign.nr,spoken:"جودة إشارة مباشرة") }
            }
            if data.primary.isEmpty {
                Text("لا توجد قراءة مؤكدة").foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                    .accessibilityLabel("جودة الإشارة: لا توجد قراءة مؤكدة")
                    .accessibilityIdentifier("home-quality-empty")
            }
            if professional {
                ForEach(data.primary) { cell in
                    Text(carrierHeading(cell))
                        .font(.subheadline.bold()).foregroundStyle(cell.nr ? MessiDesign.nr : MessiDesign.lte)
                        .environment(\.layoutDirection,.leftToRight)
                        .accessibilityLabel(carrierHeadingSpoken(cell,primary:false))
                    SignalCard(cell:cell)
                }
            } else if let cell = data.primary.first {
                // One 2x2 gauge group for the primary carrier, as in
                // the mockup; every carrier stays one tap away below.
                Text(carrierHeading(cell))
                    .font(.subheadline.bold()).foregroundStyle(cell.nr ? MessiDesign.nr : MessiDesign.lte)
                    .environment(\.layoutDirection,.leftToRight)
                    .accessibilityLabel(carrierHeadingSpoken(cell,primary:true))
                    .accessibilityIdentifier("home-quality-primary")
                // Four fixed gauges, eager: lazy hid signal-*
                // tiles until scrolled near (build #55).
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:6) {
                        ForEach(SignalMetric.allCases,id:\.self) { metric in
                            simplifiedGauge(cell,metric)
                        }
                    }
                    VStack(spacing:10) {
                        ForEach(Array(stride(from:0,to:SignalMetric.allCases.count,by:2)),id:\.self) { start in
                            HStack(spacing:6) {
                                ForEach(SignalMetric.allCases[start..<min(start+2,SignalMetric.allCases.count)],id:\.self) { metric in
                                    simplifiedGauge(cell,metric)
                                }
                            }
                        }
                    }
                }
            }
            if store.connected != nil {
                NavigationLink { CarrierList(store:store) } label: {
                    Text("كل الحوامل وقياساتها").frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                        .contentShape(Rectangle())
                }.accessibilityIdentifier("home-all-carriers")
            }
        }.surface(tint:MessiDesign.nr)
    }

    private func simplifiedGauge(_ cell:MeasuredCell,_ metric:SignalMetric) -> some View {
        MessiGauge(metric:metric,value:cell.metrics[metric],size:72,
                   context:carrierHeadingSpoken(cell,primary:true),
                   identifier:"home-gauge-" + metric.rawValue)
    }
    private func recommendation(_ text:String) -> some View {
        VStack(alignment:.leading,spacing:8) {
            MessiSectionHeader(title:"ملاحظة من القراءة الحالية",icon:"lightbulb",tint:MessiDesign.warning)
            Text(text).font(.footnote)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityIdentifier("home-recommendation-note")
            NavigationLink { AimingView(store:store) } label: {
                Text("قارن من شاشة التوجيه").frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                    .contentShape(Rectangle())
            }.accessibilityIdentifier("home-recommendation-aim")
        }.surface(tint:MessiDesign.warning)
    }

    private var quickLinks: some View {
        VStack(alignment:.leading,spacing:8) {
        VStack(spacing:10) {
          HStack(spacing:10) {
            NavigationLink { AimingView(store:store) } label: {
                quickTile("توجيه الأنتينا",MessiDesign.Symbol.antenna,MessiDesign.accent)
            }.accessibilityIdentifier("home-aim")
            NavigationLink { CellsView(store:store,initialSection:1) } label: {
                quickTile("الخلايا المجاورة",MessiDesign.Symbol.cells,MessiDesign.nr)
            }.accessibilityIdentifier("home-cells")
          }
          HStack(spacing:10) {
            Button { store.tab = MessiTab.services.rawValue } label: {
                quickTile("خدمات الراوتر","square.grid.2x2",MessiDesign.violet)
            }.accessibilityIdentifier("home-services")
            Button {
                if store.busy || store.refreshing {
                    messiAnnounceRepeat(current:refreshNotice,new:"عملية جارية الآن. انتظر انتهاءها ثم أعد تحديث القراءة."); refreshNotice = "عملية جارية الآن. انتظر انتهاءها ثم أعد تحديث القراءة."
                } else if !wifiAvailable {
                    messiAnnounceRepeat(current:refreshNotice,new:"لا توجد شبكة Wi-Fi محلية. اتصل بواي فاي الراوتر ثم أعد تحديث القراءة."); refreshNotice = "لا توجد شبكة Wi-Fi محلية. اتصل بواي فاي الراوتر ثم أعد تحديث القراءة."
                } else if store.connected == nil {
                    messiAnnounceRepeat(current:refreshNotice,new:"اتصل بالراوتر أولًا لتحديث القراءة."); refreshNotice = "اتصل بالراوتر أولًا لتحديث القراءة."
                } else {
                    refreshNotice = ""
                    Task { await store.refresh() }
                }
            } label: {
                quickTile("تحديث القراءة","arrow.clockwise",MessiDesign.warning)
            }.accessibilityIdentifier("home-refresh")
          }
        }.buttonStyle(.plain)
        // The same notice also lives in the status card at the top;
        // repeating it beside the button keeps the refusal visible
        // where the tap happened.
        if !refreshNotice.isEmpty {
            // Already announced and readable in the status card;
            // this copy is visual-only beside the tapped tile.
            Text(refreshNotice).font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityHidden(true)
        }
        }
    }

    private func quickTile(_ title:String,_ icon:String,_ tint:Color) -> some View {
        VStack(spacing:6) {
            Image(systemName:icon).font(.title3).foregroundStyle(tint).accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal:false,vertical:true).multilineTextAlignment(.center)
        }.frame(maxWidth:.infinity,minHeight:72).padding(8)
            .contentShape(RoundedRectangle(cornerRadius:18))
            .background(MessiDesign.panel,in:RoundedRectangle(cornerRadius:18))
            .overlay(RoundedRectangle(cornerRadius:18).stroke(tint.opacity(0.65),lineWidth:1.2))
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
