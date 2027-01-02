import SwiftUI
import Combine
import Network
import Darwin

@main struct ZTEControlApp: App {
    private var simulatorWidth: CGFloat? {
        #if DEBUG && targetEnvironment(simulator)
        if CommandLine.arguments.contains("-offline-radio") {
            return CommandLine.arguments.contains("-wide-fixture") ? 430 : 320
        }
        return nil
        #else
        return nil
        #endif
    }
    private var rootView: some View {
        ContentView().frame(width:simulatorWidth)
            .preferredColorScheme(.dark).environment(\.layoutDirection,.rightToLeft)
            .environment(\.locale,Locale(identifier:"ar"))
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if CommandLine.arguments.contains("-ui-toolkit-large-type") {
                rootView.dynamicTypeSize(.accessibility2)
            } else if CommandLine.arguments.contains("-reset-saved-routers") {
                // UI tests pin the text size instead of inheriting
                // whatever the simulator was left with.
                rootView.dynamicTypeSize(.large)
            } else {
                rootView
            }
            #else
            rootView
            #endif
        }
    }
}

// Ignore Internet reachability metadata, DNS and interface list order. Capture
// the local IPv4 route of the Wi-Fi interface that the path actually uses.
private extension WiFiObservation {
    // The router is reached over the local Wi-Fi link, so Internet
    // reachability must not gate detection: a path can be unsatisfied or
    // share cellular (Wi-Fi Assist) while the MC801A is still reachable
    // at its private address. A Wi-Fi interface with a private IPv4
    // address is enough to attempt the local connection; URLSession is
    // already restricted to non-cellular, private-IP requests.
    static func sample(_ path:NWPath) -> Self {
        let interfaces = path.availableInterfaces.filter { $0.type == .wifi }
            .sorted { $0.name == "en0" && $1.name != "en0" }
        guard !interfaces.isEmpty else { return .unavailable }
        let gateways = Set(path.gateways.compactMap { endpoint -> Data? in
            guard case .hostPort(.ipv4(let ip),_) = endpoint else { return nil }
            return ip.rawValue
        })
        for wifi in interfaces {
            if case .usable(let route) = localIPv4(name:wifi.name,index:Int(wifi.index),gateways:gateways) {
                return .usable(route)
            }
        }
        return .pending
    }

    static func localIPv4(name:String,index:Int,gateways:Set<Data>) -> Self {
        var head:UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return .pending }
        defer { freeifaddrs(first) }
        var cursor = head
        while let item = cursor {
            let entry = item.pointee
            cursor = entry.ifa_next
            guard let ifname = entry.ifa_name, String(cString:ifname) == name,
                  Int(if_nametoindex(ifname)) == index, index > 0,
                  let addr = entry.ifa_addr, Int32(addr.pointee.sa_family) == AF_INET,
                  let mask = entry.ifa_netmask else { continue }
            let ip = addr.withMemoryRebound(to:sockaddr_in.self,capacity:1) { $0.pointee.sin_addr.s_addr }
            let bits = mask.withMemoryRebound(to:sockaddr_in.self,capacity:1) { $0.pointee.sin_addr.s_addr }
            // Skip unset and link-local addresses; accept the first private
            // IPv4 even when the interface carries additional aliases.
            let host = UInt32(bigEndian: ip)
            let firstOctet = host >> 24, secondOctet = (host >> 16) & 0xFF
            let isPrivate = firstOctet == 10
                || (firstOctet == 172 && (16...31).contains(secondOctet))
                || (firstOctet == 192 && secondOctet == 168)
            guard ip != 0, bits != 0, isPrivate else { continue }
            return .usable(WiFiRoute(index:index,address:ip,mask:bits,gateways:gateways))
        }
        return .pending
    }
}

@MainActor private final class WiFiPathObserver: ObservableObject {
    @Published private(set) var status = "غير معروف"
    @Published private(set) var available = false
    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private weak var store:RouterStore?
    private var retry:Task<Void,Never>?
    private var received = false
    private var lastRoute:WiFiRoute?

    func start(_ store:RouterStore) {
        guard self.store == nil else { return }
        self.store = store
        monitor.pathUpdateHandler = { [weak self] path in
            let sample = WiFiObservation.sample(path)
            // Preserve every ordered transition. SwiftUI can coalesce multiple
            // published values before running onChange, including loss + return.
            DispatchQueue.main.async { self?.accept(sample) }
        }
        monitor.start(queue:DispatchQueue(label:"zte.wifi-path"))
    }

    func recheck() {
        guard received else { return }
        accept(.sample(monitor.currentPath))
    }

    private func accept(_ sample:WiFiObservation) {
        received = true
        let event = sample.compared(to:lastRoute)
        store?.observeWiFi(event)
        switch event {
        case .usable(let route):
            lastRoute = route
            status = "مسار Wi-Fi متاح"
            available = true
        case .unavailable:
            lastRoute = nil
            status = "مسار Wi-Fi غير متاح"
            available = false
        case .pending:
            status = "بانتظار استقرار مسار Wi-Fi"
            available = false
            guard retry == nil else { return }
            // Address assignment can finish after the path callback. Re-read
            // local state only, without a reachability probe or login.
            retry = Task { [weak self] in
                for _ in 0..<5 {
                    do { try await Task.sleep(for:.seconds(1)) } catch { return }
                    guard let self else { return }
                    let next = WiFiObservation.sample(self.monitor.currentPath).compared(to:self.lastRoute)
                    if next != .pending { self.accept(next); return }
                }
                self?.accept(.unavailable)
            }
            return
        }
        retry?.cancel()
        retry = nil
    }
    deinit { monitor.cancel(); retry?.cancel() }
}

struct ContentView: View {
    @StateObject private var store = RouterStore()
    /// The single gaming store for the whole app: every entry
    /// point shares it, so two measurements can never run at once
    /// from different screens.
    @StateObject private var gaming = GamingStore()
    @StateObject private var wifiPath = WiFiPathObserver()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editing: RouterProfile?
    @State private var showEditor = false
    @State private var deleteTarget: RouterProfile?
    @State private var showDelete = false
    @AppStorage("messi.dashboard.professional") private var professional = false
    private var tabs: some View {
        TabView(selection: $store.tab) {
            // tabItem labels describe the system tab buttons even
            // though the floating bar replaces them visually; without
            // them the accessibility audit flags _UITabButton.
            NavigationStack { DashboardView(store:store,wifiAvailable:wifiPath.available) }
                .tabItem { Label("الرئيسية",systemImage:MessiDesign.Symbol.home) }
                .tag(MessiTab.home.rawValue)
            NavigationStack { CellsView(store:store) }
                .tabItem { Label("الخلايا",systemImage:MessiDesign.Symbol.cells) }
                .tag(MessiTab.cells.rawValue)
            NavigationStack { ServicesView(store:store) }
                .tabItem { Label("خدمات",systemImage:"square.grid.2x2") }
                .tag(MessiTab.services.rawValue)
            NavigationStack { settings }
                .tabItem { Label("الإعدادات",systemImage:MessiDesign.Symbol.settings) }
                .tag(MessiTab.settings.rawValue)
        }
    }
    var body: some View {
        tabs
        .environmentObject(gaming)
        .toolbar(.hidden,for:.tabBar)
        .safeAreaInset(edge:.bottom,spacing:0) { floatingBar }
        .tint(MessiDesign.accent)
        .onAppear { wifiPath.start(store); gaming.bind(store) }
        // Re-evaluate freshness labels even when no new reading lands,
        // so «مباشر/متصل الآن» never outlive their ten-second window.
        .onReceive(Timer.publish(every:2,on:.main,in:.common).autoconnect()) { _ in
            // Only while a freshness label can still change: an
            // unconditional 2s invalidation redraws the whole
            // visible screen forever, even disconnected.
            let now = Date()
            let readingAge = store.lastUpdate.map { now.timeIntervalSince($0) } ?? .infinity
            let neighborAge = store.neighborReading.map { now.timeIntervalSince($0.time) } ?? .infinity
            if store.connected != nil && (readingAge <= 12 || neighborAge <= 62) {
                store.objectWillChange.send()
            }
        }
        // VoiceOver users must hear operation results, not hunt
        // for them visually.
        .onChange(of:store.bandResult) { announce($0) }
        .onChange(of:store.combinedResult) { announce($0) }
        .onChange(of:store.advancedResult) { announce($0) }
        .onChange(of:store.restartResult) { announce($0) }
        .onChange(of:store.message) { announce($0) }
        .onChange(of:gaming.message) { announce($0) }
        .onChange(of:scenePhase) { phase in
            switch phase {
            case .active:
                wifiPath.recheck()
                store.setForeground(true)
            case .inactive:
                store.setInactive()
            default:
                store.setForeground(false)
            }
        }
    }

    private func announce(_ text:String) {
        guard !text.isEmpty else { return }
        UIAccessibility.post(notification:.announcement,argument:text)
    }

    /// Floating bottom bar from the approved mockups:
    /// الرئيسية / الخلايا / خدمات / الإعدادات.
    private var floatingBar: some View {
        HStack(spacing:4) {
            navButton(.home,"الرئيسية",MessiDesign.Symbol.home,"nav-home")
            navButton(.cells,"الخلايا",MessiDesign.Symbol.cells,"nav-cells")
            navButton(.services,"خدمات","square.grid.2x2","nav-services")
            navButton(.settings,"الإعدادات",MessiDesign.Symbol.settings,"nav-settings")
        }.padding(6)
            .background(MessiDesign.panel.opacity(0.97),in:Capsule())
            .overlay(Capsule().stroke(MessiDesign.cardBorder,lineWidth:1.2))
            .shadow(color:.black.opacity(0.45),radius:16,y:6)
            .padding(.horizontal,18).padding(.bottom,8)
    }
    private func navButton(_ tab:MessiTab,_ title:String,_ icon:String,_ id:String) -> some View {
        let selected = store.tab == tab.rawValue
        return Button { store.tab = tab.rawValue } label: {
            VStack(spacing:3) {
                Image(systemName:icon).font(.body.weight(.semibold))
                Text(title).font(.caption2.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
            }.foregroundStyle(Color.white)
                .frame(maxWidth:.infinity,minHeight:52)
                .background {
                    if selected { Capsule().fill(MessiDesign.selectedGradient) }
                }
                .contentShape(Capsule())
        }.buttonStyle(.plain)
            .accessibilityIdentifier(id)
            .accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                MessiScreenHeader(title:"الإعدادات والتشخيص").accessibilityIdentifier("settings-title")
                sessionCard
                versionCard
                if let p = store.connected { deviceCard(p) }
                DiagnosticReportView(store:store)
                connectionSettings
                profilesCard
                DisclosureGroup("تشخيص الاتصال") {
                    VStack(alignment:.leading,spacing:10) {
                        infoRow("حالة مسار Wi-Fi",wifiPath.status)
                        infoRow("زمن آخر طلب مكتمل",store.lastRequestMetrics.map { "\($0.durationMS) ms" })
                        infoRow("رمز HTTP",store.lastRequestMetrics.flatMap { $0.httpStatus }.map { String($0) })
                        infoRow("القراءات المتعثرة",String(store.failedReads))
                        Text("هذه معلومات محلية للتشخيص، ولا تؤكد وحدها الوصول للراوتر أو سرعة الإنترنت.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.top,8)
                }.frame(minHeight:44).surface(tint:MessiDesign.nr).accessibilityIdentifier("settings-connection-diagnostics")
                NavigationLink { RouterPrivacyView() } label: {
                    Label("الخصوصية",systemImage:"hand.raised").frame(minHeight:44)
                }.surface(tint:MessiDesign.violet).accessibilityIdentifier("settings-privacy")
                if !store.message.isEmpty { Text(store.message).font(.footnote).foregroundStyle(.secondary) }
            }.padding(.horizontal,16).padding(.top,8).padding(.bottom,32)
        }.background(MessiDesign.canvas)
        .navigationBarHidden(true)
        .sheet(isPresented:$showEditor) { ProfileEditor(store:store,profile:editing) }
        .confirmationDialog(deleteTarget.map { "حذف \($0.name)؟" } ?? "حذف الجهاز المحفوظ؟",isPresented:$showDelete,titleVisibility:.visible) {
            Button("حذف الجهاز وكلمة المرور",role:.destructive) {
                if let p = deleteTarget { Task { await store.remove(p) } }
            }
            Button("إلغاء",role:.cancel) {}
        } message: { Text("يُحذف الجهاز وكلمة المرور ونتائج القياس المحفوظة له. لا يؤثر ذلك على إعدادات الراوتر نفسه.") }
    }

    private var sessionCard: some View {
        let connected = store.connected != nil
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                MessiSectionHeader(title:"الاتصال والجلسة",icon:"checkmark.shield",tint:MessiDesign.accent).accessibilityIdentifier("session-title")
                if connected && store.readOnlyReason == nil && store.readingFresh { MessiStatusPill(text:"نشط",spoken:"جلسة الاتصال نشطة") }
            }
            HStack(spacing:10) {
                Image(systemName:"person.circle").font(.title2).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment:.leading,spacing:2) {
                    Text(sessionTitle).font(.headline)
                    Text(sessionSubtitle)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(12).background(MessiDesign.tile,in:RoundedRectangle(cornerRadius:15))
            VStack(spacing:8) {
                HStack(spacing:8) {
                    settingStat("مدة الاتصال",sessionDuration)
                    settingStat("آخر قراءة",store.lastUpdate.map { FixtureClock.display($0).formatted(date:.omitted,time:.standard) })
                }
                HStack(spacing:8) {
                    settingStat("عنوان IP",store.connected?.address)
                    settingStat("الحالة",sessionState)
                }
            }
        }.surface(tint:MessiDesign.accent)
    }
    private var sessionTitle: String {
        guard store.connected != nil else { return "لا جلسة" }
        guard store.readOnlyReason == nil else { return "جلسة غير مؤكدة" }
        return store.readingFresh ? "جلسة إدارة مؤكدة" : "بانتظار استعادة القراءة"
    }
    private var sessionSubtitle: String {
        guard store.connected != nil else { return "اتصل بالراوتر لبدء جلسة الإدارة" }
        if let reason = store.readOnlyReason { return reason }
        return store.readingFresh ? "قراءة حديثة من الراوتر" : "آخر قراءة ليست حديثة"
    }
    private var sessionState: String {
        guard store.connected != nil else { return "غير متصل" }
        if let reason = store.readOnlyReason { return reason }
        return store.readingFresh ? "قراءة حديثة" : "قراءة سابقة"
    }
    private var sessionDuration: String? { RouterFieldText.duration(store.traffic.sessionSeconds) }
    private func settingStat(_ title:String,_ value:String?) -> some View {
        VStack(alignment:.leading,spacing:3) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value?.isEmpty == false ? value! : "—").font(.subheadline.bold())
                .fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,alignment:.leading)
            .accessibilityElement(children:.combine)
    }

    private var versionCard: some View {
        VStack(alignment:.leading,spacing:12) {
            MessiSectionHeader(title:"إصدار التطبيق والفيرموير",icon:"cpu",tint:MessiDesign.nr)
            infoRow("إصدار التطبيق",Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String)
            infoRow("فيرموير الراوتر",store.details["wa_inner_version"])
            infoRow("إصدار النظام",store.details["software_version"])
            infoRow("إصدار المشغل",store.details["cr_version"])
            infoRow("إصدار الواجهة",store.details["web_version"])
            infoRow("عتاد الجهاز",store.details["hardware_version"])
        }.surface(tint:MessiDesign.nr)
    }

    private func deviceCard(_ p:RouterProfile) -> some View {
        VStack(alignment:.leading,spacing:12) {
            MessiSectionHeader(title:"معلومات الجهاز",icon:MessiDesign.Symbol.router,tint:MessiDesign.lte)
            if !store.readingFresh {
                Text("قراءة سابقة · القيم أدناه ليست لحظية").font(.caption).foregroundStyle(.orange)
            }
            infoRow("الراوتر",p.name)
            infoRow("الطراز",store.details["model_name"] ?? store.details["product_name"])
            infoRow("المشغل",RouterFieldText.provider(store.fields))
            infoRow("الشبكة",RouterFieldText.networkType(store.fields["network_type"]))
            infoRow("وضع الشبكة",RadioSnapshot(fields:store.fields).configuredModeLabel)
            DisclosureGroup("عنوان WAN") { infoRow("عنوان WAN",store.fields["wan_ipaddr"]) }.frame(minHeight:44).accessibilityIdentifier("device-wan-address")
            infoRow("حرارة 4G",RouterFieldText.temperature(store.fields["pm_sensor_mdm"]))
            infoRow("حرارة 5G",RouterFieldText.temperature(store.fields["pm_modem_5g"]))
            Text("لا يعرض التطبيق معرّفات الشريحة أو الجهاز هنا حفاظًا على الخصوصية.")
                .font(.caption).foregroundStyle(.secondary)
            Button("قطع الاتصال بالتطبيق",role:.destructive) { Task { await store.disconnect() } }
                .disabled(store.busy).frame(minHeight:44).accessibilityIdentifier("device-disconnect")
                .accessibilityHint(store.busy ? "عملية جارية الآن؛ انتظر انتهاءها" : "")
            if store.busy {
                Text("عملية جارية الآن؛ قطع الاتصال مقفل حتى تنتهي.")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }.surface(tint:MessiDesign.lte)
    }

    private var connectionSettings: some View {
        VStack(alignment:.leading,spacing:12) {
            MessiSectionHeader(title:"إعدادات الاتصال",icon:"slider.horizontal.3",tint:MessiDesign.violet)
            // Visual heading only: the picker below already speaks
            // «عرض الرئيسية» as its label.
            Text("عرض الرئيسية").font(.subheadline.weight(.semibold))
                .accessibilityHidden(true)
            Picker("عرض الرئيسية",selection:$professional) {
                Text("مبسّط").tag(false)
                Text("محترف").tag(true)
            }.pickerStyle(.segmented).controlSize(.large).frame(minHeight:44)
                .accessibilityLabel("عرض الرئيسية")
                .accessibilityIdentifier("settings-home-display-picker")
            NavigationLink { AdvancedView(store:store,controlsFirst:true,fromDeviceList:true) } label: {
                Label("إدارة الراوتر",systemImage:MessiDesign.Symbol.settings).frame(minHeight:44)
            }.accessibilityIdentifier("router-management")
        }.surface(tint:MessiDesign.violet)
    }

    private func profileRow(_ p:RouterProfile) -> some View {
        return VStack(alignment:.leading,spacing:12) {
                    HStack {
                        Image(systemName:"wifi.router.fill").font(.title2).foregroundStyle(MessiDesign.accent).accessibilityHidden(true)
                            .frame(width:48,height:48)
                            .background(MessiDesign.accent.opacity(0.1),in:RoundedRectangle(cornerRadius:14))
                        VStack(alignment:.leading,spacing:4) {
                            Text(p.name).font(.headline)
                            Text(p.address).font(.system(.subheadline,design:.monospaced))
                                .environment(\.layoutDirection,.leftToRight).foregroundStyle(.secondary)
                            Text("حساب الإدارة · كلمة المرور في Keychain").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.connected?.id == p.id && store.lastUpdate != nil {
                            Image(systemName:"checkmark.circle.fill").foregroundStyle(MessiDesign.accent).accessibilityHidden(true)
                        }
                    }
                    HStack {
                        Button { Task { await store.connect(p) } } label: {
                            Label(store.connected?.id == p.id ? "متصل" : "اتصال",
                                  systemImage:store.connected?.id == p.id ? "checkmark.circle.fill" : "link")
                                .frame(maxWidth:.infinity)
                        }.buttonStyle(.borderedProminent).controlSize(.large).tint(MessiDesign.accent).foregroundStyle(.black)
                            .disabled(store.busy || store.connected?.id == p.id)
                            .accessibilityIdentifier("router-connect-\(p.id.uuidString)")
                            .accessibilityLabel((store.connected?.id == p.id ? "متصل بـ " : "اتصال بـ ") + p.name)
                            .accessibilityHint(store.busy ? "عملية جارية الآن؛ الاتصال مقفل حتى تنتهي"
                                : (store.connected?.id == p.id ? "متصل بهذا الراوتر الآن" : ""))
                        Button { editing = p; showEditor = true } label: {
                            Image(systemName:"pencil").frame(width:44,height:44)
                        }.buttonStyle(.bordered).frame(minWidth:44,minHeight:44).accessibilityLabel("تعديل " + p.name).accessibilityIdentifier("router-edit-\(p.id.uuidString)").disabled(store.busy)
                            .accessibilityHint(store.busy ? "عملية جارية الآن؛ التعديل مقفل حتى تنتهي" : "")
                        Button(role:.destructive) { deleteTarget = p; showDelete = true } label: {
                            Image(systemName:"trash").frame(width:44,height:44)
                        }.buttonStyle(.bordered).frame(minWidth:44,minHeight:44).accessibilityLabel("حذف " + p.name).accessibilityIdentifier("router-delete-\(p.id.uuidString)").disabled(store.busy)
                            .accessibilityHint(store.busy ? "عملية جارية الآن؛ الحذف مقفل حتى تنتهي" : "")
                    }
                }.padding(12).background(MessiDesign.tile,in:RoundedRectangle(cornerRadius:16))
                    .overlay(RoundedRectangle(cornerRadius:16).stroke(MessiDesign.cardBorder,lineWidth:1))
    }
    private var profilesCard: some View {
        VStack(alignment:.leading,spacing:12) {
            MessiSectionHeader(title:"الأجهزة المحفوظة",icon:"wifi.router",tint:MessiDesign.accent)
            if store.busy {
                Text("عملية جارية الآن؛ الاتصال والتعديل والحذف وإضافة راوتر مقفلة حتى تنتهي.")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal:false,vertical:true)
            }
            if store.profiles.isEmpty { Text("لا توجد أجهزة محفوظة.").foregroundStyle(.secondary) }
            ForEach(store.profiles) { p in
                profileRow(p)
            }
            Button { editing = nil; showEditor = true } label: {
                Label("إضافة راوتر",systemImage:"plus").frame(maxWidth:.infinity,minHeight:44)
            }.buttonStyle(.bordered).tint(MessiDesign.accent).disabled(store.busy)
                .accessibilityHint(store.busy ? "عملية جارية الآن؛ إضافة راوتر مقفلة حتى تنتهي" : "")
                .accessibilityIdentifier("router-add-settings")
        }.surface(tint:MessiDesign.accent)
    }

    private func infoRow(_ label:String,_ value:String?) -> some View {
        // Same treatment as administration DetailRow: router text
        // is cleaned, Arabic values stay RTL, technical values LTR,
        // and VoiceOver reads label and value as one element.
        let cleaned:String = RouterFieldText.displayText(value) ?? "—"
        let arabic:Bool = cleaned.unicodeScalars.contains {
            (0x0600...0x06FF).contains($0.value)
        }
        let valueText = Text(cleaned)
            .fontWeight(.medium).textSelection(.enabled)
            .fixedSize(horizontal:false,vertical:true)
            .environment(\.layoutDirection,arabic ? .rightToLeft : .leftToRight)
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment:.leading,spacing:2) {
                    Text(label).foregroundStyle(.secondary)
                    valueText
                }
            } else {
                HStack(alignment:.top) {
                    Text(label).foregroundStyle(.secondary); Spacer(minLength:8)
                    valueText.multilineTextAlignment(.trailing)
                }
            }
        }.font(.subheadline)
            .accessibilityElement(children:.combine)
    }
}

/// Services screen matching the approved mockup, listing only features
/// that exist in the app; unproven firmware commands stay labeled.
struct ServicesView: View {
    @ObservedObject var store: RouterStore
    @State private var restartRequest: AdvancedRequest?
    private var dnsBlocked: String? {
        if store.capabilities.dns {
            return "مذكور في ملفات الواجهة، غير مؤكد على الجهاز بعد"
        }
        return store.capabilities.inspected
            ? "غير مؤكد في هذا الفيرموير" : "بانتظار فحص التوافق"
    }
    private var modeBlocked: String? {
        if !store.capabilities.modes.isEmpty { return nil }
        return store.capabilities.inspected
            ? "غير مؤكد في هذا الفيرموير" : "بانتظار فحص التوافق"
    }
    private var cellLockBlocked: String? {
        if store.capabilities.lteCell { return nil }
        return store.capabilities.inspected
            ? "غير مؤكد في هذا الفيرموير" : "بانتظار فحص التوافق"
    }
    @ViewBuilder private var networkServices: some View {
                groupHeader("الشبكة",MessiDesign.nr,icon:"network",count:4)
                serviceRow("عناوين DNS","عناوين " + messiBidiIsolate("DNS") + " اليدوية أو التلقائية","globe",MessiDesign.nr,
                           badge:store.readingFresh ? RouterFieldText.dnsBadge(store.fields) : nil,
                           blocked:dnsBlocked,identifier:"service-dns") {
                    AdvancedView(store:store,controlsFirst:true,section:.dns)
                }
                serviceRow("APN","نقطة الوصول المبلّغة من الراوتر","simcard",MessiDesign.violet,
                           badge:store.readingFresh ? RouterFieldText.provider(store.fields) : nil,
                           blocked:"قراءة فقط؛ التعديل من لوحة الراوتر",identifier:"service-apn") {
                    AdvancedView(store:store,controlsFirst:true,section:.apn)
                }
                serviceRow("وضع الشبكة","تبديل " + messiBidiIsolate("4G") + " و" + messiBidiIsolate("5G") + " والتلقائي","network",MessiDesign.accent,
                           badge:store.readingFresh ? RadioSnapshot(fields:store.fields).configuredModeLabel : nil,
                           blocked:modeBlocked,identifier:"service-mode") {
                    AdvancedView(store:store,controlsFirst:true,section:.mode)
                }
                serviceRow("قفل الترددات","مجموعات ومفضلة ودمج الجيلين",MessiDesign.Symbol.bands,MessiDesign.lte,
                           badge:nil,blocked:nil,identifier:"service-bands") { BandView(store:store) }
    }
    @ViewBuilder private var measureServices: some View {
                groupHeader("الفحص والقياس",MessiDesign.blue,icon:"speedometer",count:4)
                serviceRow("الخلايا المجاورة","قراءات الجوار كما يبلّغها الراوتر","dot.radiowaves.left.and.right",MessiDesign.nr,
                           badge:neighborBadge,
                           blocked:nil,identifier:"service-cells") { CellsView(store:store,initialSection:1) }
                serviceRow("قياس السرعة","قياس داخلي عبر " + messiBidiIsolate("Cloudflare") + " وحركة الشبكة الحالية","speedometer",MessiDesign.orange,
                           badge:speedBadge,
                           blocked:nil,identifier:"service-speed") { GamingCenterView(store:store,initialSection:.speed) }
                serviceRow("بنق الألعاب","الخوادم والمدن واكتشاف خوادم الألعاب","waveform.path.ecg",MessiDesign.blue,
                           badge:pingBadge,
                           blocked:nil,identifier:"service-gaming-ping") { GamingCenterView(store:store,initialSection:.ping) }
                serviceRow("توجيه الأنتينا","مقارنة الإشارة أثناء تحريك الراوتر",MessiDesign.Symbol.antenna,MessiDesign.accent,
                           badge:nil,blocked:nil,identifier:"service-aiming") { AimingView(store:store) }
    }
    @ViewBuilder private var advancedServices: some View {
                groupHeader("التحكم المتقدم",MessiDesign.violet,icon:"slider.horizontal.3",count:3)
                serviceRow("قفل الخلية",store.capabilities.nrCell ? "قفل خلية 4G و5G؛ قفل 5G مذكور في ملفات الواجهة، غير مؤكد على الجهاز بعد" : "قفل خلية 4G؛ قفل 5G غير مؤكد في هذا الفيرموير","lock",MessiDesign.lte,
                           badge:nil,
                           blocked:cellLockBlocked,identifier:"service-cell-lock") {
                    AdvancedView(store:store,controlsFirst:true,section:.cellLock)
                }
                serviceRow("التحكم بالراوتر",store.capabilities.bridge ? "WAN واستعادة التلقائي وفحص التوافق والجسر؛ الجسر مذكور في ملفات الواجهة، غير مؤكد على الجهاز بعد" : "WAN واستعادة التلقائي وفحص التوافق؛ الجسر غير مؤكد","slider.horizontal.3",MessiDesign.violet,
                           badge:nil,blocked:nil,identifier:"service-controls") { AdvancedView(store:store,controlsFirst:true,section:.controls) }
                serviceRow("السجل والتشخيص","تاريخ الإشارة وتقرير منقّح قابل للمشاركة","stethoscope",MessiDesign.pink,
                           badge:nil,blocked:nil,identifier:"service-diagnostics") { AdvancedView(store:store,section:.history) }
                restartCard
                if store.connected == nil {
                    Button("الأجهزة والإعدادات") { store.tab = MessiTab.settings.rawValue }
                        .buttonStyle(.bordered).frame(minHeight:44)
                        .accessibilityIdentifier("diagnostics-connect")
                }
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                MessiScreenHeader(title:"خدمات الراوتر").accessibilityIdentifier("services-title")
                statusBanner
                networkServices
                measureServices
                advancedServices
            }.padding(.horizontal,16).padding(.top,8).padding(.bottom,32)
        }.background(MessiDesign.canvas)
        .navigationBarHidden(true)
        .alert(item:$restartRequest) { item in
            Alert(title:Text(item.command.title + "؟"),message:Text(item.command.warning),
                  primaryButton:.destructive(Text("تأكيد")) {
                      Task { await store.applyAdvanced(item.command,router:item.router,confirmedEpoch:item.epoch) }
                  },
                  secondaryButton:.cancel(Text("إلغاء")))
        }
        .capabilityDiscovery(store)
    }

    private var statusBanner: some View {
        HStack(spacing:10) {
            VStack(alignment:.leading,spacing:3) {
                Text(bannerTitle).font(.headline)
                Text(bannerSubtitle)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if store.readingFresh { MessiStatusPill(text:"متصل الآن") }
        }.glowCard(tint:store.connected == nil ? MessiDesign.warning : MessiDesign.accent)
    }

    private var bannerTitle: String {
        guard store.connected != nil else { return "الراوتر غير متصل" }
        guard store.readingFresh else { return "الراوتر متصل وبانتظار قراءة حديثة" }
        return store.readOnlyReason == nil ? "الراوتر متصل وجاهز" : "الراوتر متصل والجلسة غير مؤكدة"
    }
    private var bannerSubtitle: String {
        let base: String
        if store.connected == nil { base = "اتصل بالراوتر لتفعيل الخدمات" }
        else { base = store.readOnlyReason ?? "تظهر حالة كل خدمة بجانبها" }
        return base + " · 11 خدمة + إعادة التشغيل"
    }
    private var speedBadge: String? {
        guard store.readingFresh else { return nil }
        return store.traffic.down.map {
            "حركة حالية ↓ " + messiBidiIsolate(technicalNumber($0) + " Mbps")
        }
    }
    private var pingBadge: String? {
        // Only a real gaming measurement, named with its game and
        // destination and summarized by its median: a legacy probe
        // or a bare average would mislabel what was measured.
        guard let record = store.gameRecords.first(where:{ $0.gameTitle != nil }),
              let game = record.gameTitle else { return nil }
        let time: String = record.date.formatted(date:.abbreviated,time:.shortened)
        let name = record.serverTitle ?? game
        let nameText: String = messiBidiIsolate(name)
        let timeText: String = messiBidiIsolate(time)
        guard let median = record.summary.median else {
            return "\(nameText) · \(timeText) · لا ردود"
        }
        let medianText: String = messiBidiIsolate(technicalNumber(median) + " ms")
        return "\(nameText) · الوسيط \(medianText) · \(timeText)"
    }

    private func groupHeader(_ title:String,_ tint:Color,icon:String,count:Int) -> some View {
        HStack(spacing:8) {
            MessiSectionHeader(title:title,icon:icon,tint:tint)
            Text("\(count) خدمات").font(.caption2.weight(.semibold)).foregroundStyle(tint)
                .padding(.horizontal,8).padding(.vertical,3)
                .background(tint.opacity(0.14),in:Capsule())
        }.padding(.top,4)
    }
    /// Arabic cell-count grammar, same rules as RadioViews:
    /// خلية واحدة / خليتان / خلايا / خلية.
    private func cellCountText(_ count:Int) -> String {
        switch count {
        case 0: return "لا خلايا"
        case 1: return "خلية واحدة"
        case 2: return "خليتان"
        case 3...10: return "\(count) خلايا"
        default: return "\(count) خلية"
        }
    }
    private var neighborBadge: String? {
        guard !store.neighbors.isEmpty, let time = store.neighborReading?.time else { return nil }
        let stamp = FixtureClock.display(time).formatted(date:.omitted,time:.shortened)
        return store.neighborReading?.isFresh(at:Date()) == true
            ? "\(cellCountText(store.neighbors.count)) · آخر قراءة " + messiBidiIsolate(stamp)
            : "\(cellCountText(store.neighbors.count)) · قراءة سابقة " + messiBidiIsolate(stamp)
    }

    private func serviceRow<Destination:View>(_ title:String,_ subtitle:String,_ icon:String,
                                              _ tint:Color,badge:String?,blocked:String?,
                                              identifier:String,
                                              @ViewBuilder destination:() -> Destination) -> some View {
        let badgePart: String = badge.map { "، " + $0 } ?? ""
        let blockedPart: String = blocked.map { "، " + $0 } ?? ""
        let spokenLabel: String = title + "، " + subtitle + badgePart + blockedPart
        return NavigationLink { destination() } label: {
            HStack(spacing:12) {
                Image(systemName:icon).font(.title3.weight(.semibold)).foregroundStyle(tint)
                    .frame(width:54,height:54).accessibilityHidden(true)
                    .background(tint.opacity(0.16),in:RoundedRectangle(cornerRadius:16))
                    .overlay(RoundedRectangle(cornerRadius:16).stroke(tint.opacity(0.5),lineWidth:1))
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                    if let badge, !badge.isEmpty {
                        Text(badge).font(.caption2.weight(.semibold)).foregroundStyle(tint)
                            .padding(.horizontal,8).padding(.vertical,3)
                            .background(tint.opacity(0.14),in:Capsule())
                    }
                    if let blocked {
                        Text(blocked).font(.caption2.weight(.semibold)).foregroundStyle(MessiDesign.warning)
                    }
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.left").foregroundStyle(.secondary).accessibilityHidden(true)
            }.padding(14)
                .background(LinearGradient(colors:[tint.opacity(0.1),MessiDesign.panel],
                                           startPoint:.topTrailing,endPoint:.bottomLeading),
                            in:RoundedRectangle(cornerRadius:20))
                .overlay(RoundedRectangle(cornerRadius:20).stroke(tint.opacity(0.65),lineWidth:1.2))
        }.buttonStyle(.plain)
            .accessibilityLabel(spokenLabel)
            .accessibilityIdentifier(identifier)
    }

    private var restartCard: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:12) {
                Image(systemName:"power").font(.title3.weight(.semibold)).foregroundStyle(MessiDesign.danger)
                    .frame(width:54,height:54).accessibilityHidden(true)
                    .background(MessiDesign.danger.opacity(0.16),in:RoundedRectangle(cornerRadius:16))
                    .overlay(RoundedRectangle(cornerRadius:16).stroke(MessiDesign.danger.opacity(0.55),lineWidth:1))
                VStack(alignment:.leading,spacing:4) {
                    Text("إعادة التشغيل").font(.headline)
                    Text("إعادة تشغيل الراوتر بعد تأكيدك").font(.caption).foregroundStyle(.secondary)
                    Text(store.restartHint).font(.caption2).foregroundStyle(.secondary)
                        .accessibilityIdentifier("services-restart-reason")
                }
                Spacer(minLength:0)
            }
            if !store.restartResult.isEmpty {
                Text(store.restartResult).font(.footnote).accessibilityIdentifier("services-restart-status")
            }
            Button {
                guard let id = store.connected?.id else { return }
                restartRequest = AdvancedRequest(router:id,epoch:store.epoch,command:.reboot)
            } label: {
                Label("إعادة التشغيل",systemImage:"power").font(.headline)
                    .frame(maxWidth:.infinity,minHeight:50)
            }.buttonStyle(.bordered).tint(MessiDesign.danger)
                .disabled(!store.canRestart)
                .accessibilityHint(store.canRestart ? "" : store.restartHint)
                .accessibilityIdentifier("services-restart-router")
        }.surface(tint:MessiDesign.danger)
    }
}

struct SignalCard: View {
    let cell: MeasuredCell
    private var title: String { cell.nr ? "الجيل الخامس" : "الجيل الرابع" }
    private var generation: String { cell.nr ? "5G" : "4G" }
    private var color: Color { cell.nr ? MessiDesign.nr : MessiDesign.lte }
    /// Carrier context so a spoken metric never floats without
    /// the carrier it belongs to, like the other signal tiles.
    private var carrierContext: String {
        let role: String = cell.secondary ? "ثانوي" : "رئيسي"
        let activity: String = cell.active ? "نشط" : "لم يتأكد نشاطه"
        let band: String = cell.band ?? "غير معروف"
        return "حامل \(generation) \(role) \(activity)، التردد \(band)"
    }
    private func label(_ metric:SignalMetric) -> String {
        switch metric {
        case .rsrp: return "الإشارة"
        case .rsrq: return "الجودة"
        case .sinr: return "نسبة الإشارة"
        case .rssi: return "الاستقبال"
        }
    }
    private func targetRange(_ metric:SignalMetric) -> ClosedRange<Double> {
        switch metric {
        case .rsrp: return -125 ... -75
        case .rsrq: return -20 ... -5
        case .sinr: return -5 ... 25
        case .rssi: return -110 ... -50
        }
    }
    private func metricView(_ metric:SignalMetric) -> some View {
        let value = cell.metrics[metric]
        let range = targetRange(metric)
        let level = value.map { min(1,max(0,($0-range.lowerBound)/(range.upperBound-range.lowerBound))) } ?? 0
        let tint: Color = metricTint(value:value,level:level)
        let quality: String = metricQuality(value:value,level:level)
        let spoken: String = carrierContext + "، " + metric.spokenName
        let spokenValue: String = value.map {
            messiBidiIsolate(technicalNumber($0)) + " " + metric.spokenUnit
                + (quality.isEmpty ? "" : "، " + quality)
        } ?? "غير متاح"
        let missing: String = value == nil ? "-missing" : ""
        let tileIdentifier: String = "signal-\(generation)-\(metric.rawValue)\(missing)"
        let footer: String = value == nil ? metric.rawValue
            : metric.rawValue + " · " + quality
        return VStack(alignment:.leading,spacing:5) {
            Text(label(metric)).font(.caption.weight(.medium)).foregroundStyle(.secondary).accessibilityHidden(true)
            HStack(alignment:.firstTextBaseline,spacing:3) {
                Text(value.map(technicalNumber) ?? "—")
                    .font(.system(.title2,design:.rounded).bold()).foregroundStyle(tint)
                    .accessibilityLabel(spoken)
                    .accessibilityValue(spokenValue)
                    .accessibilityIdentifier(tileIdentifier)
                Text(metric.unit).font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true)
            }.environment(\.layoutDirection,.leftToRight)
            if value != nil { ProgressView(value:level).tint(tint).environment(\.layoutDirection,.leftToRight).accessibilityHidden(true) }
            Text(footer)
                .font(.caption2).foregroundStyle(Color.secondary)
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityHidden(true)
        }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(MessiDesign.canvas.opacity(0.65),in:RoundedRectangle(cornerRadius:13))
    }
    private func metricTint(value:Double?,level:Double) -> Color {
        guard value != nil else { return Color.gray }
        if level > 0.65 { return MessiDesign.accent }
        if level > 0.35 { return Color.yellow }
        return Color.orange
    }
    private func metricQuality(value:Double?,level:Double) -> String {
        guard value != nil else { return "" }
        if level > 0.65 { return "ممتاز" }
        if level > 0.4 { return "جيد" }
        if level > 0.2 { return "متوسط" }
        return "ضعيف"
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(alignment:.center) {
                VStack(alignment:.leading,spacing:5) {
                    Text(title).font(.headline).foregroundStyle(color).accessibilityIdentifier("signal-" + generation)
                    if let band = cell.band {
                        Text(band).font(.system(.title,design:.rounded).bold())
                    } else {
                        Text("التردد غير معروف").font(.subheadline)
                            .accessibilityIdentifier("signal-" + generation + "-band-unknown")
                    }
                }
                Spacer()
                Image(systemName:"cellularbars").font(.title).foregroundStyle(color)
                    .accessibilityHidden(true)
            }
            HStack(spacing:10) {
                meta("القناة",cell.channel.map { String($0) })
                meta("معرّف الخلية PCI",cell.pci.map { String($0) })
                if let bandwidth = cell.bandwidth { meta("عرض النطاق",bandwidth.formatted() + " MHz") }
            }
            Divider()
            ViewThatFits(in:.horizontal) {
                HStack(spacing:8) {
                    ForEach(SignalMetric.allCases,id:\.self) { metric in metricView(metric) }
                }
                VStack(spacing:8) {
                    ForEach(Array(stride(from:0,to:SignalMetric.allCases.count,by:2)),id:\.self) { start in
                        HStack(spacing:8) {
                            ForEach(SignalMetric.allCases[start..<min(start+2,SignalMetric.allCases.count)],id:\.self) { metric in metricView(metric) }
                        }
                    }
                }
            }
        }.surface()
    }
    private func meta(_ label:String,_ value:String?) -> some View {
        VStack(alignment:.leading,spacing:4) { Text(label).font(.caption).foregroundStyle(.secondary); Text(value?.isEmpty == false ? value! : "—").font(.subheadline.monospacedDigit()) }.frame(maxWidth:.infinity,alignment:.leading)
            .accessibilityElement(children:.combine)
            .accessibilityLabel(label + " " + (value?.isEmpty == false
                ? value!.replacingOccurrences(of:"MHz",with:"ميغاهرتز") : "غير معروف"))
    }
}

struct BandView: View {
    // One sheet state for both presentations: two sheet modifiers on
    // the same root can swallow one presentation in SwiftUI.
    private enum BandSheet: Identifiable {
        case addRouter
        case confirm(BandRequest)
        var id: String {
            switch self {
            case .addRouter: return "add-router"
            case .confirm: return "confirm-bands"
            }
        }
    }
    @ObservedObject var store: RouterStore
    @State private var draft = BandDraft()
    @State private var more = false
    @State private var joint = false
    @State private var request: BandSheet?
    @State private var notice = ""
    @State private var showNetworkMode = false
    @AppStorage("favoriteLTE") private var favoriteLTE = ""
    @AppStorage("favoriteNR") private var favoriteNR = ""
    @AppStorage("jointFavoriteLTE") private var jointLTE = ""
    @AppStorage("jointFavoriteNR") private var jointNR = ""
    @Environment(\.dynamicTypeSize) private var typeSize
    private var snapshot: RadioSnapshot { RadioSnapshot(fields:store.fields) }
    private var tint: Color { draft.isNR ? MessiDesign.nr : MessiDesign.lte }
    
    private var saved: BandChoice { .saved(draft.isNR ? favoriteNR : favoriteLTE,nr:draft.isNR) }
    private var subtitle: String {
        if store.connected == nil { return store.message.isEmpty ? "اتصل بالراوتر لتطبيق اختيارك" : store.message }
        if store.lastUpdate == nil { return store.message }
        if let reason = store.readOnlyReason { return reason }
        if !store.targetVerified { return "للقراءة فقط • تعذّر تأكيد الطراز" }
        return store.connected?.name ?? "متصل"
    }
    private var bandScrollContent: some View {
                VStack(alignment:.leading,spacing:16) {
                    connection
                    if store.connected != nil && !store.readingFresh {
                        Label("قراءة سابقة · بانتظار استعادة القراءة",systemImage:"clock.arrow.circlepath")
                            .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                            .accessibilityIdentifier("band-stale-reading")
                    }
                    HomeActions(store:store)
                    HStack(spacing:10) {
                        generation(false,band:observed(false))
                        generation(true,band:observed(true))
                    }
                    configuredBands
                    shortcuts.id("band-shortcuts-position")
                    bandLegend
                    grid(draft.common).id("band-grid-position")
                    if let selection = draft.isNR ? store.auditNR : store.auditLTE {
                        BandAuditCard(audit:selection.result(store.fields,nr:draft.isNR),nr:draft.isNR)
                    }
                    DisclosureGroup("باقي الترددات",isExpanded:$more) {
                        grid(draft.extras).padding(.top,12)
                    }.frame(minHeight:44).font(.subheadline.weight(.medium)).tint(tint)
                        .accessibilityIdentifier("band-extra-bands")
                    bandMeasurements
                    Divider()
                    DisclosureGroup("خيارات الدمج",isExpanded:$joint) { jointOptions.padding(.top,12) }.frame(minHeight:44)
                        .font(.subheadline.weight(.medium)).tint(Color.secondary)
                        .accessibilityIdentifier("band-joint-options")
                    #if DEBUG && targetEnvironment(simulator)
                    // Snapshot fixtures pin a section to the top; the
                    // grid section needs scroll room below it that the
                    // real content does not provide at large type.
                    if CommandLine.arguments.contains("-bands-capture-grid") ||
                       CommandLine.arguments.contains("-bands-capture-shortcuts") {
                        Color.clear.frame(height:1200).accessibilityHidden(true)
                    }
                    #endif
                }.padding(.horizontal,16).padding(.vertical,12)
    }
    @ToolbarContentBuilder private var bandToolbar: some ToolbarContent {
            ToolbarItem(placement:.navigationBarTrailing) {
                NavigationLink { CarrierList(store:store) } label: {
                    Image(systemName:MessiDesign.Symbol.signal).accessibilityHidden(true)
                        .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
                }.accessibilityLabel("تفاصيل الإشارة").accessibilityIdentifier("band-carriers-toolbar")
            }
            ToolbarItem(placement:.navigationBarLeading) {
                Menu {
                    Button { showNetworkMode = true } label: { Label("وضع الشبكة",systemImage:"switch.2") }.accessibilityIdentifier("band-tools-network-mode")
                    Button { store.tab = MessiTab.cells.rawValue } label: { Label("الخلايا",systemImage:MessiDesign.Symbol.cells) }.accessibilityIdentifier("band-tools-cells")
                } label: {
                    Image(systemName:"ellipsis.circle").frame(minWidth:44,minHeight:44)
                        .accessibilityHidden(true)
                }.accessibilityLabel("أدوات الراوتر").accessibilityIdentifier("band-tools-menu")
            }
    }
    var body: some View {
        ScrollViewReader { scrollPosition in
            ScrollView {
                bandScrollContent
            }.accessibilityIdentifier("main-scroll-bands")
            #if DEBUG && targetEnvironment(simulator)
            .task {
                let args = CommandLine.arguments
                guard args.contains("-offline-radio") else { return }
                let target = args.contains("-bands-capture-grid") ? "band-grid-position" :
                    (args.contains("-bands-capture-shortcuts") ? "band-shortcuts-position" : nil)
                if let target {
                    // Lazy grid heights are estimated until rows
                    // are built, so a single pin can clamp short
                    // of the top; re-pin without animation until
                    // the estimate converges.
                    for _ in 0..<30 {
                        guard !Task.isCancelled else { return }
                        withTransaction(Transaction(animation:nil)) {
                            scrollPosition.scrollTo(target,anchor:.top)
                        }
                        try? await Task.sleep(nanoseconds:200_000_000)
                    }
                }
            }
            #endif
        }
        .background(MessiDesign.canvas)
        .safeAreaInset(edge:.bottom,spacing:0) { actionBar }
        .announceChanges(of:notice)
        .navigationTitle("الترددات")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { bandToolbar }
        .navigationDestination(isPresented:$showNetworkMode) { AdvancedView(store:store,controlsFirst:true,section:.mode) }
        .sheet(item:$request) { sheet in
            switch sheet {
            case .addRouter:
                ProfileEditor(store:store,profile:nil)
            case .confirm(let item):
                BandConfirmSheet(draft:item.draft,both:item.both,
                                 note:confirmNote(item),
                                 confirm:{ Task { await store.apply(item) } })
            }
        }
        .onChange(of:store.connected?.id) { _ in
            request = nil; notice = ""
            if store.connected == nil { draft = BandDraft(); joint = false; more = false }
        }
    }
    private var connection: some View {
        HStack(spacing:9) {
            Circle().fill(store.readingFresh ? MessiDesign.accent : .orange).frame(width:8,height:8)
                .accessibilityHidden(true)
            Text(messiBidiIsolate(subtitle)).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            if store.busy { ProgressView().accessibilityLabel("جارٍ تنفيذ العملية") }
            else if store.connected != nil {
                Button { Task { await store.refresh() } } label: {
                    Image(systemName:"arrow.clockwise").frame(width:44,height:44)
                }.disabled(store.refreshing).accessibilityLabel("تحديث")
                    .accessibilityHint(store.refreshing ? "جارٍ تحديث القراءة الآن؛ انتظر انتهاءه" : "يحدّث قراءة الراوتر")
                    .accessibilityIdentifier("band-refresh")
                if store.failedReads >= 3, let router = store.connected {
                    Button("إعادة الاتصال") { Task { await store.connect(router) } }.font(.footnote)
                        .frame(minHeight:44).contentShape(Rectangle()).accessibilityIdentifier("band-reconnect")
                }
            } else {
                Button(store.profiles.isEmpty ? "إضافة راوتر" : "اتصال") {
                    if store.profiles.isEmpty { request = .addRouter }
                    else if store.profiles.count == 1, let p = store.profiles.first { Task { await store.connect(p) } }
                    else { store.tab = MessiTab.settings.rawValue }
                }.font(.subheadline.bold()).buttonStyle(.bordered).controlSize(.large).accessibilityIdentifier("router-connect-or-add")
            }
        }.frame(minHeight:44)
    }
    private func generation(_ nr: Bool, band:String?) -> some View {
        let selected = draft.isNR == nr
        let color = nr ? MessiDesign.nr : MessiDesign.lte
        return Button {
            if !selected {
                draft.isNR = nr; more = !Set(draft.extras).isDisjoint(with:draft.current.values)
                notice = ""
            }
        } label: {
            VStack(alignment:.leading,spacing:6) {
                HStack {
                    Text(nr ? "5G" : "4G").font(.headline.monospacedDigit())
                    Spacer()
                    Image(systemName:selected ? "largecircle.fill.circle" : "circle").font(.body).accessibilityHidden(true)
                }.foregroundStyle(selected ? color : Color.secondary)
                Text(band.map { "النشط  " + messiBidiIsolate($0) } ?? (store.lastUpdate == nil ? "لا توجد قراءة" : "لا حامل نشط مبلّغ")).font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }.padding(typeSize.isAccessibilitySize ? 12 : 8)
                .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                .background(selected ? color.opacity(0.12) : MessiDesign.panel,in:RoundedRectangle(cornerRadius:18))
                .overlay(RoundedRectangle(cornerRadius:18).stroke(selected ? color : color.opacity(0.35),lineWidth:1.5))
        }.buttonStyle(.plain).accessibilityIdentifier(nr ? "band-generation-5G" : "band-generation-4G").accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func select(_ value:BandChoice) {
        draft.current = value
        if !Set(draft.extras).isDisjoint(with:value.values) { more = true }
        clearResult()
    }
    private func clearResult() {
        notice = ""
        if !store.busy { store.bandResult = ""; store.combinedResult = "" }
    }
    private func observed(_ nr:Bool) -> String? {
        let active = BandAudit.active(snapshot,nr:nr).sorted()
        return active.isEmpty ? nil : active.map { (nr ? "n" : "B") + String($0) }.joined(separator:" + ")
    }
    private var configuredBands: some View {
        let configured = BandAudit.configured(snapshot,nr:draft.isNR)
        let savedSettings = store.previous
        let previous = draft.isNR ? savedSettings?.nr : savedSettings?.lte
        let source = draft.isNR ? savedSettings?.nrSource : nil
        // Same evidence the apply path accepts: a proven command or
        // a router-reported mask. Gating restore on the capability
        // scan alone hid it on routers the app can still write to.
        let reportedMask = !(store.fields[draft.isNR ? "nr5g_nsa_band_lock" : "lte_band_lock"] ?? "")
            .trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ||
            (draft.isNR && !(store.fields["nr5g_band_mask"] ?? "").isEmpty) ||
            (draft.isNR && !(store.fields["nr5g_sa_band_lock"] ?? "").isEmpty)
        let supported = (draft.isNR ? store.capabilities.nrBands : store.capabilities.lteBands) || reportedMask
        let outside = (configured ?? []).subtracting(draft.common + draft.extras).sorted()
        let maskTitle: String = configured.map {
            messiBidiIsolate(BandChoice(values:$0).title(draft.isNR))
        } ?? "غير معروف"
        let stale: String = store.connected != nil && !store.readingFresh
            ? " · قراءة سابقة" : ""
        let configuredText: String = "القناع المضبوط · \(maskTitle)\(stale)"
        let outsideNames: String = messiBidiIsolate(outside.map {
            (draft.isNR ? "n" : "B") + String($0)
        }.joined(separator:" + "))
        let outsideText: String = "فيه \(outsideNames) خارج قائمة التطبيق؛ لا يُحرّر هنا، وتطبيق اختيار جديد يستبدل القناع كله."
        return VStack(alignment:.leading,spacing:6) {
            Text(configuredText)
                .font(.footnote.weight(.medium))
            if !outside.isEmpty {
                Text(outsideText)
                    .font(.caption).foregroundStyle(MessiDesign.warning)
            } else if let configured, !configured.isEmpty {
                Button {
                    if store.readingFresh { select(BandChoice(values:configured)) }
                    else { messiAnnounceRepeat(current:notice,new:"القراءة ليست حديثة؛ لم يُنسخ قناع قديم. انتظر قراءة حديثة."); notice = "القراءة ليست حديثة؛ لم يُنسخ قناع قديم. انتظر قراءة حديثة." }
                } label: {
                    Text("تحرير القناع").frame(minHeight:44).contentShape(Rectangle())
                }.accessibilityIdentifier("edit-configured-mask")
            }
            if supported, let previous {
                Button {
                    select(BandChoice(values:previous,restoreSource:source))
                } label: {
                    Text("استعادة الاختيار السابق للمراجعة").frame(minHeight:44).contentShape(Rectangle())
                }.accessibilityIdentifier("band-restore-previous")
            }
            Text("المجموعات مقترحات. لن يتغير القناع حتى تؤكد التطبيق.").font(.caption2).foregroundStyle(.secondary)
        }.font(.footnote)
    }
    private var shortcuts: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing:8) { shortcutButtons }
            } else {
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:8) { shortcutButtons }
                        .frame(minWidth:344)
                    VStack(spacing:8) {
                        HStack(spacing:8) { autoShortcut; presetMenu }
                        HStack(spacing:8) { allShortcut; clearShortcut }
                    }
                }
            }
        }.buttonStyle(.bordered).font(.subheadline.weight(.medium)).tint(tint)
    }

    @ViewBuilder private var shortcutButtons: some View {
        autoShortcut
        presetMenu
        allShortcut
        clearShortcut
    }
    private var generationLabel: String { draft.isNR ? "5G" : "4G" }
    private var autoShortcut: some View {
        Button { select(draft.current.automatic ? BandChoice() : .auto) } label: {
            shortcutLabel("تلقائي",draft.current.automatic ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath")
        }.tint(draft.current.automatic ? tint : Color.white).accessibilityIdentifier("band-auto")
            .accessibilityLabel("تلقائي ترددات " + generationLabel)
            .accessibilityAddTraits(draft.current.automatic ? .isSelected : [])
    }
    private var allShortcut: some View {
        let allSelected = draft.current.values == Set(draft.common + draft.extras)
        return Button { select(BandChoice(values:Set(draft.common + draft.extras))) } label: {
            shortcutLabel("الكل",allSelected ? "checkmark.circle.fill" : "square.grid.2x2")
        }.tint(allSelected ? tint : Color.white).accessibilityIdentifier("select-all")
            .accessibilityLabel("اختيار كل ترددات " + generationLabel)
            .accessibilityAddTraits(
                draft.current.values == Set(draft.common + draft.extras) ? .isSelected : [])
    }
    private var clearShortcut: some View {
        Button { select(BandChoice()) } label: {
            shortcutLabel("مسح","xmark.circle")
        }.disabled(!draft.current.valid)
            .accessibilityIdentifier("band-clear")
            .accessibilityLabel("مسح اختيار ترددات " + generationLabel)
            .accessibilityHint(draft.current.valid ? "" : "اختر ترددًا أولًا")
    }

    private func shortcutLabel(_ title:String,_ icon:String) -> some View {
        ViewThatFits(in:.horizontal) {
            Label(title,systemImage:icon).fixedSize(horizontal:true,vertical:false)
            Text(title).fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,minHeight:44)
    }

    private var presetMenu: some View {
        Menu {
            ForEach(draft.presets.keys.sorted(),id:\.self) { name in
                let choice = BandChoice(values:draft.presets[name] ?? [])
                let chosen = draft.current.values == choice.values &&
                    draft.current.automatic == choice.automatic
                Button((chosen ? "✓ " : "") + name + "  ·  " + messiBidiIsolate(choice.title(draft.isNR))) { select(choice) }
                    .accessibilityIdentifier("band-preset-\(name)")
                    .accessibilityAddTraits(draft.current.values == choice.values &&
                        draft.current.automatic == choice.automatic ? .isSelected : [])
            }
            if saved.valid {
                let favoriteChosen = draft.current.values == saved.values &&
                    draft.current.automatic == saved.automatic
                Button((favoriteChosen ? "✓ " : "") + "المفضلة  ·  " + messiBidiIsolate(saved.title(draft.isNR))) { select(saved) }
                    .accessibilityIdentifier("band-preset-favorite")
                    .accessibilityAddTraits(draft.current.values == saved.values &&
                        draft.current.automatic == saved.automatic ? .isSelected : [])
            }
            Button("حفظ واستبدال المفضلة") {
                if draft.isNR { favoriteNR = draft.current.encoded } else { favoriteLTE = draft.current.encoded }
                notice = "حُفظت المفضلة على الجهاز"
            }.disabled(!draft.current.valid).accessibilityIdentifier("band-preset-save-favorite")
                .accessibilityHint(draft.current.valid ? "" : "اختر ترددًا أولًا")
        } label: { shortcutLabel("مجموعات","star") }
            .accessibilityIdentifier("band-presets")
            .accessibilityLabel("مجموعات ترددات " + generationLabel)
    }
    private func metricText(_ cell:MeasuredCell,_ metric:SignalMetric) -> String {
        let amount: String = cell.metrics[metric].map {
            technicalNumber($0) + " " + metric.unit
        } ?? "—"
        return "\(metric.rawValue) \(amount)"
    }
    private var bandMeasurements: some View {
        let current = MeasuredCell.current(store.fields).filter { $0.active && $0.nr == draft.isNR }
        return DisclosureGroup("القراءات النشطة (\(current.count))") {
            if current.isEmpty {
                Text("لا حامل نشط مبلّغ لهذا الجيل في آخر قراءة.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(current) { cell in
                VStack(alignment:.leading,spacing:5) {
                    Text(cell.title).font(.caption.bold().monospacedDigit())
                        .environment(\.layoutDirection,.leftToRight)
                    Text(cell.secondary ? "حامل ثانوي" : "حامل أساسي").font(.caption)
                    VStack(alignment:.leading,spacing:5) {
                        ForEach(SignalMetric.allCases,id:\.self) { metric in
                            Text(metricText(cell,metric))
                                .font(.caption.monospacedDigit())
                        }
                        Text(cell.bandwidth.map { technicalNumber($0) + " MHz" } ?? "— MHz").font(.caption.monospacedDigit())
                    }.environment(\.layoutDirection,.leftToRight)
                }.padding(.vertical,6)
                    .accessibilityElement(children:.combine)
                    .accessibilityLabel(activeReadingSpoken(cell))
            }
            Text("— غير متاح").font(.caption).foregroundStyle(.secondary)
            NavigationLink { CarrierList(store:store) } label: {
                Label("كل الحوامل",systemImage:MessiDesign.Symbol.signal)
                    .frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
            }.accessibilityIdentifier("band-all-carriers")
        }.frame(minHeight:44).surface().accessibilityIdentifier("band-active-readings")
    }

    /// One spoken element per active carrier: context first, then
    /// every metric with its spoken unit, instead of bare fragments.
    private func activeReadingSpoken(_ cell:MeasuredCell) -> String {
        let generation: String = cell.nr ? "5G" : "4G"
        let role: String = cell.secondary ? "ثانوي" : "أساسي"
        let band: String = cell.band ?? "غير معروف"
        var parts: [String] = ["حامل \(generation) \(role) نشط",
            "التردد \(band)"]
        if let pci = cell.pci { parts.append("PCI \(pci)") }
        if let channel = cell.channel {
            let kind: String = cell.nr ? "ARFCN" : "EARFCN"
            parts.append("القناة \(kind) \(channel)")
        }
        for metric in SignalMetric.allCases {
            let amount: String = cell.metrics[metric].map {
                messiBidiIsolate(technicalNumber($0)) + " " + metric.spokenUnit
            } ?? "غير متاح"
            parts.append("\(metric.spokenName) \(amount)")
        }
        let width: String = cell.bandwidth.map {
            messiBidiIsolate(technicalNumber($0)) + " ميغاهرتز"
        } ?? "غير متاح"
        parts.append("عرض النطاق \(width)")
        return parts.joined(separator:"، ")
    }
    private struct LegendItem: Identifiable {
        let icon: String
        let title: String
        var id: String { icon + title }
    }
    private var bandLegend: some View {
        let legend: [LegendItem] = [
            LegendItem(icon:"checkmark.circle.fill",title:"اختيارك"),
            LegendItem(icon:"slider.horizontal.3",title:"مطبّق"),
            LegendItem(icon:MessiDesign.Symbol.antenna,title:"نشط"),
            LegendItem(icon:"circle.dotted",title:"خامل")
        ]
        let minimum: CGFloat = typeSize.isAccessibilitySize ? 110 : 77
        _ = minimum
        return VStack(alignment:.leading,spacing:8) {
            ForEach(Array(stride(from:0,to:legend.count,by:2)),id:\.self) { start in
                HStack(spacing:8) {
                    ForEach(legend[start..<min(start+2,legend.count)]) { item in
                        Label(item.title,systemImage:item.icon).font(.caption).foregroundStyle(Color.secondary)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
        }.accessibilityElement(children:.contain)
    }
    private func grid(_ bands:[Int]) -> some View {
        let columns = typeSize.isAccessibilitySize
            ? Array(repeating:GridItem(.flexible(),spacing:8),count:2)
            : [GridItem(.adaptive(minimum:typeSize >= .xxLarge ? 100 : 73),spacing:8)]
        let configured = BandAudit.configured(snapshot,nr:draft.isNR)
        let activeMain = draft.isNR ? snapshot.nr : snapshot.lte
        return LazyVGrid(columns:columns,spacing:9) {
            ForEach(bands,id:\.self) { band in
                let key = (draft.isNR ? "n" : "B") + String(band)
                let activity = BandAudit.activity(snapshot,nr:draft.isNR,band:band)
                let carrierRole: String? = carrierRole(activity:activity,key:key,activeMain:activeMain)
                BandTile(keyName:key,frequency:frequency(band),color:tint,
                         chosen:draft.current.values.contains(band),activity:activity,
                         applied:configured?.contains(band) == true,carrierRole:carrierRole,
                         unverified:draft.isNR && RouterProtocol.unverifiedNRBands.contains(band)) {
                    draft.current.toggle(band); clearResult()
                }
            }
        }
    }
    private func carrierRole(activity:CarrierActivity,key:String,activeMain:String?) -> String? {
        guard activity == .active else { return nil }
        return key != activeMain ? "ثانوي" : "أساسي"
    }
    private func frequency(_ band:Int) -> String? {
        if draft.isNR { return RouterProtocol.nrFrequencyLabels[band] }
        let mhz = [1:2100,2:1900,3:1800,4:1700,5:850,7:2600,8:900,12:700,17:700,20:800,25:1900,26:850,28:700,30:2300,32:1500,34:2000,38:2600,39:1900,40:2300,41:2500,42:3500,46:5200,48:3500]
        return mhz[band].map { String($0) + " MHz" }
    }
    private func confirmNote(_ item:BandRequest) -> String {
        let scope: String = item.both
            ? "يُطبّق " + messiBidiIsolate("4G") + " ثم " + messiBidiIsolate("5G") + " بأمرين منفصلين. الدمج يعتمد على البرج."
            : "سيتغير اختيار " + messiBidiIsolate(item.draft.generation) + " فقط."
        let n40: Bool = (item.both || item.draft.isNR) && item.draft.nr.values.contains(40)
        let warning: String = n40 ? " تنبيه: دعم الفيرموير لقفل " + messiBidiIsolate("n40") + " غير مؤكد." : ""
        let auto: String = (item.both ? (item.draft.lte.automatic || item.draft.nr.automatic) : item.draft.current.automatic)
            ? " «تلقائي» هنا قائمة ترددات التطبيق المرجعية، لا قائمة قدرات مؤكدة للفيرموير." : ""
        return bandTransition(item) + "\n" + scope + " قد ينقطع الإنترنت مؤقتًا." + warning + auto
    }
    private func bandTransition(_ item:BandRequest) -> String {
        let generations = item.both ? [false,true] : [item.draft.isNR]
        return generations.map { nr in
            let before = BandAudit.configured(snapshot,nr:nr).map { BandChoice(values:$0).title(nr) } ?? "غير معروف"
            let after = (nr ? item.draft.nr : item.draft.lte).title(nr)
            return messiBidiIsolate(nr ? "5G" : "4G") + " • المطبّق: " + messiBidiIsolate(before) + "، اختيارك: " + messiBidiIsolate(after)
        }.joined(separator:"\n")
    }
    // The draft starts empty on purpose: seeding it from the
    // configured mask made it look like a choice the user made
    // (select-all when the mask is the whole list). The applied
    // mask stays visible on the tiles, and «تحرير القناع» copies
    // it explicitly from a fresh reading.
    private func stage(_ both: Bool) {
        guard let id = store.connected?.id else { return }
        notice = ""
        request = .confirm(BandRequest(router:id,draft:draft,both:both,epoch:store.epoch))
    }
    private func outsideWarning(nr:Bool) -> String? {
        let configured: Set<Int> = BandAudit.configured(snapshot,nr:nr) ?? []
        let known: Set<Int> = Set(nr ? RouterProtocol.nrBands : RouterProtocol.lteBands)
        let outside: [Int] = configured.subtracting(known).sorted()
        guard !outside.isEmpty else { return nil }
        let prefix: String = nr ? "n" : "B"
        let list: String = outside.map { prefix + String($0) }.joined(separator:" + ")
        let generation: String = nr ? "5G" : "4G"
        return "القناع المضبوط " + messiBidiIsolate(generation) + " فيه " + messiBidiIsolate(list) +
            " خارج قائمة التطبيق؛ التطبيق المشترك يستبدل قناعه كله."
    }
    private var jointButtons: some View {
        return HStack {
                Button {
                    jointLTE = draft.lte.encoded; jointNR = draft.nr.encoded
                    notice = "حُفظت المجموعة"
                } label: {
                    Text("حفظ واستبدال المجموعة").frame(minHeight:44).contentShape(Rectangle())
                }.disabled(!draft.bothReady)
                    .accessibilityIdentifier("band-joint-save")
                    .accessibilityHint(jointChoiceHint)
                Spacer()
                Button {
                    let lte = BandChoice.saved(jointLTE,nr:false)
                    let nr = BandChoice.saved(jointNR,nr:true)
                    guard lte.valid && nr.valid else {
                        messiAnnounceRepeat(current:notice,new:"المجموعة المحفوظة تالفة أو غير صالحة؛ لم تتغيّر مسوّدتك.")
                        notice = "المجموعة المحفوظة تالفة أو غير صالحة؛ لم تتغيّر مسوّدتك."
                        return
                    }
                    draft.lte = lte; draft.nr = nr
                    select(draft.current)
                } label: {
                    Text("استعادة المجموعة").frame(minHeight:44).contentShape(Rectangle())
                }.disabled(jointLTE.isEmpty || jointNR.isEmpty)
                    .accessibilityIdentifier("band-joint-restore")
                    .accessibilityHint(jointRestoreHint)
            }.tint(MessiDesign.accent)
    }
    @ViewBuilder private var jointWarnings: some View {
            if jointLTE.isEmpty || jointNR.isEmpty {
                Text("لا مجموعة محفوظة بعد").font(.caption).foregroundStyle(.secondary)
            }
            if snapshot.modeBlocksDual {
                Text("وضع الشبكة الحالي يمنع الدمج.").foregroundStyle(.orange)
            }
            if let warning = outsideWarning(nr:false) {
                Text(warning).font(.caption).foregroundStyle(MessiDesign.warning)
            }
            if let warning = outsideWarning(nr:true) {
                Text(warning).font(.caption).foregroundStyle(MessiDesign.warning)
            }
    }
    private var jointOptions: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("اختر الترددات من كل جيل بالأعلى، ثم طبّق الاثنين معًا.").font(.footnote).foregroundStyle(.secondary)
            Text(messiBidiIsolate("4G") + "   " + (draft.lte.valid ? messiBidiIsolate(draft.lte.title(false)) : "—"))
                .foregroundStyle(MessiDesign.accent)
            Text(messiBidiIsolate("5G") + "   " + (draft.nr.valid ? messiBidiIsolate(draft.nr.title(true)) : "—"))
                .foregroundStyle(MessiDesign.nr)
            jointButtons
            jointWarnings
            Button { stage(true) } label: {
                Label("تطبيق الجيلين معًا",systemImage:"link").frame(maxWidth:.infinity,minHeight:44)
            }.buttonStyle(.bordered).tint(MessiDesign.nr)
                .disabled(!store.ready || !draft.bothReady || snapshot.modeBlocksDual)
                .accessibilityIdentifier("band-joint-apply")
                .accessibilityHint(jointApplyHint)
        }.surface()
    }
    private var result: String {
        [notice,store.combinedResult.isEmpty ? store.bandResult : store.combinedResult]
            .filter { !$0.isEmpty }.joined(separator:"\n")
    }
    private var draftStatus:String {
        let comparison = BandAudit(snapshot:snapshot,nr:draft.isNR,bands:draft.current.values,automatic:draft.current.automatic)
        switch comparison.configuration {
        case .matched: return "اختيارك يطابق القناع"
        case .different: return "مسوّدة مختلفة عن القناع"
        case .unknown: return "مسوّدة · القناع غير معروف"
        }
    }
    /// Actual write-block reason, branch by branch over every
    /// component of `store.ready` like Dashboard: busy, Wi-Fi,
    /// connection, session, model, fresh reading; the inactive
    /// app is the residual branch with no public flag.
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
    private var readinessMessage: String? {
        guard draft.current.valid else { return nil }
        return applyBlockReason
    }
    private var applyHint: String {
        if !draft.current.valid {
            let base = "غير متاح: اختر ترددًا أو أكثر، أو اضغط تلقائي أولًا."
            return applyBlockReason.map { base + " " + $0 } ?? base
        }
        if let reason = applyBlockReason { return "غير متاح الآن: " + reason }
        return "يفتح تأكيدًا يعرض الترددات المختارة قبل إرسالها."
    }
    /// Why a joint (both-generation) action is disabled, naming
    /// the actual missing piece instead of a generic prompt.
    private var jointChoiceHint: String {
        if draft.bothReady { return "" }
        if !draft.lte.valid && !draft.nr.valid {
            return "غير متاح: اختر ترددات 4G و5G معًا أولًا."
        }
        return draft.lte.valid
            ? "غير متاح: اختر ترددات 5G أيضًا؛ اختيار 4G وحده لا يكفي للدمج."
            : "غير متاح: اختر ترددات 4G أيضًا؛ اختيار 5G وحده لا يكفي للدمج."
    }
    private var jointRestoreHint: String {
        if jointLTE.isEmpty && jointNR.isEmpty {
            return "غير متاح: لا مجموعة محفوظة بعد؛ احفظ مجموعة 4G و5G أولًا."
        }
        if jointLTE.isEmpty { return "غير متاح: المجموعة المحفوظة بلا ترددات 4G." }
        if jointNR.isEmpty { return "غير متاح: المجموعة المحفوظة بلا ترددات 5G." }
        return "يستعيد مجموعة الترددات المحفوظة إلى الاختيار للمراجعة."
    }
    private var jointApplyHint: String {
        if snapshot.modeBlocksDual {
            return "غير متاح: وضع الشبكة الحالي يمنع الدمج."
        }
        if !draft.bothReady { return jointChoiceHint }
        if let reason = applyBlockReason { return "غير متاح الآن: " + reason }
        return "يفتح تأكيدًا يعرض ترددات الجيلين قبل إرسالها معًا."
    }
    private var applyTitle: String {
        draft.current.automatic ? "استعادة التلقائي لـ " + messiBidiIsolate(draft.generation)
            : "تطبيق ترددات " + messiBidiIsolate(draft.generation)
    }
    private var applyIcon: String {
        store.ready && draft.current.valid ? "checkmark" : "lock.fill"
    }
    private var actionResultRow: some View {
        HStack {
            Text(result).font(.footnote).frame(maxWidth:.infinity,alignment:.leading)
            if !store.busy {
                Button { clearResult() } label: { Image(systemName:"xmark.circle.fill").frame(width:44,height:44) }
                    .accessibilityLabel("إغلاق").accessibilityIdentifier("band-clear-result")
            }
        }
    }
    private var draftSummary: some View {
        Group {
            Text(draftStatus).font(.caption).foregroundStyle(Color.secondary)
                .fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("draft-comparison")
            ScrollView(.horizontal,showsIndicators:false) {
                Text(draft.current.title(draft.isNR)).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                    .accessibilityIdentifier("draft-bands")
            }
            // «تلقائي» is Arabic and must start from the right; only
            // the Latin band list (B1 + B3) scrolls left-to-right.
            .environment(\.layoutDirection,draft.current.automatic ? .rightToLeft : .leftToRight)
        }
    }
    private var actionBar: some View {
        VStack(spacing:10) {
            if !result.isEmpty { actionResultRow }
            if draft.current.valid {
                if typeSize.isAccessibilitySize {
                    VStack(alignment:.leading,spacing:5) { draftSummary }
                } else {
                    HStack(spacing:12) { draftSummary }
                }
            } else {
                Text("اختر ترددًا أو أكثر، أو اضغط تلقائي").font(.footnote).foregroundStyle(Color.secondary)
            }
            if draft.nr.values.contains(40) {
                Label("اخترت " + messiBidiIsolate("n40") + " ودعم الفيرموير لقفلها غير مؤكد.",systemImage:"exclamationmark.triangle")
                    .font(.footnote.weight(.semibold)).foregroundStyle(MessiDesign.warning)
                    .accessibilityIdentifier("band-n40-warning")
            }
            if let readinessMessage {
                Text(readinessMessage).font(.footnote).foregroundStyle(Color.orange)
            }
            Button { stage(false) } label: {
                Label(applyTitle,systemImage:applyIcon)
                    .fixedSize(horizontal:false,vertical:true)
                    .font(.headline)
                    .frame(maxWidth:.infinity,minHeight:44)
            }.buttonStyle(ApplyBandStyle(tint:tint))
                .accessibilityIdentifier("apply-draft")
                .accessibilityHint(applyHint)
                .disabled(!store.ready || !draft.current.valid)
        }.padding(.horizontal,16).padding(.vertical,12).background(.ultraThinMaterial)
            .overlay(alignment:.top) { Rectangle().fill(tint.opacity(0.55)).frame(height:1.5) }
            .accessibilityElement(children:.contain)
            .accessibilityIdentifier("band-action-bar")
    }
}

struct BandTile: View {
    let keyName: String
    let frequency: String?
    let color: Color
    let chosen: Bool
    let activity: CarrierActivity
    var applied = false
    var carrierRole: String? = nil
    var unverified = false
    var live: Bool { activity == .active }
    let tap: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    private var titleAndIcons: some View {
        VStack(spacing:2) {
            Text(keyName + (unverified ? " ؟" : "")).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.72)
            HStack(spacing:4) {
                if chosen { Image(systemName:"checkmark.circle.fill") }
                if applied { Image(systemName:"slider.horizontal.3") }
                if live { Image(systemName:MessiDesign.Symbol.antenna) }
                if activity == .idle { Image(systemName:"circle.dotted") }
            }.font(.caption2).accessibilityHidden(true)
        }
    }

    private var tileLabel: some View {
        let foreground: Color = chosen ? MessiDesign.canvas : (live ? color : .white)
        let background: Color = chosen ? color : MessiDesign.panel
        let outline: Color = chosen ? Color.white.opacity(0.85) : (live ? color : color.opacity(0.4))
        return VStack(spacing:6) {
            titleAndIcons
            if let frequency {
                Text(frequency).font(.caption.monospacedDigit()).lineLimit(1)
                    .minimumScaleFactor(0.68).opacity(chosen ? 0.85 : 0.72)
            }
            if activity != .unobserved || applied || unverified {
                Text(typeSize.isAccessibilitySize ? badges.joined(separator:" · ") : compactBadge)
                    .font(.caption2.weight(.medium))
                    .fixedSize(horizontal:false,vertical:true)
                    .multilineTextAlignment(.center)
                    .environment(\.layoutDirection,.rightToLeft)
            }
        }.environment(\.layoutDirection,.leftToRight).padding(.horizontal,4)
            .frame(maxWidth:.infinity,minHeight:typeSize.isAccessibilitySize ? 72 : 64)
            .padding(.vertical,4)
            .foregroundStyle(foreground)
            .background(background,in:RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).stroke(outline,lineWidth:1.5))
    }

    private var compactBadge: String {
        if let carrierRole { return carrierRole }
        if activity == .idle { return "خامل" }
        if applied { return "مطبّق" }
        return unverified ? "غير مؤكد" : ""
    }

    private var badges: [String] {
        var labels: [String] = []
        if let carrierRole { labels.append(carrierRole) }
        if activity != .unobserved { labels.append(activity.rawValue) }
        if applied { labels.append("مطبّق") }
        if unverified { labels.append("دعم الفيرموير غير مؤكد") }
        return labels
    }

    var body: some View {
        let description: String = badges.isEmpty
            ? "نشاط التردد غير معروف" : badges.joined(separator:"، ")
        let frequencyText: String = frequency?
            .replacingOccurrences(of:"MHz",with:"ميغاهرتز") ?? ""
        let spokenLabel: String = "\(keyName) \(frequencyText)، \(description)"
        return Button(action:tap) { tileLabel }.buttonStyle(.plain)
            .accessibilityIdentifier("band-" + keyName)
            .accessibilityLabel(spokenLabel)
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

struct DualStatusCard: View {
    let snapshot: RadioSnapshot
    @Environment(\.dynamicTypeSize) private var typeSize
    private var status: String {
        switch snapshot.dual {
        case .active: return "EN-DC نشط"
        case .waiting: return "NSA — لم يتأكد اتصال NR"
        case .single: return "شبكة منفردة"
        case .unknown: return "حالة الدمج غير مؤكدة"
        }
    }
    private var header: some View {
        let tint: Color = snapshot.dual == .active ? MessiDesign.accent : Color.secondary
        return HStack {
            Text("الدمج").font(.headline)
            Spacer()
            Text(status).font(.caption.weight(.semibold)).foregroundStyle(tint)
        }
    }
    private var linkRow: some View {
        let iconTint: Color = snapshot.dual == .active ? MessiDesign.accent : Color.gray
        let lteText: String = (snapshot.liveLTE ? snapshot.lte : nil) ?? "—"
        let nrText: String = (snapshot.liveNR ? snapshot.nr : nil) ?? "—"
        return HStack(spacing:8) {
            VStack(alignment:.leading,spacing:4) {
                Text("LTE • الرابط الرئيسي").font(.caption).foregroundStyle(.secondary)
                Text(lteText).font(.title2.monospacedDigit().bold()).foregroundStyle(MessiDesign.accent)
                    .accessibilityIdentifier("dual-lte-band")
            }.frame(maxWidth:.infinity,alignment:.leading)
            Image(systemName:"link").foregroundStyle(iconTint).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                Text("NR • الجيل الخامس").font(.caption).foregroundStyle(.secondary)
                Text(nrText).font(.title2.monospacedDigit().bold()).foregroundStyle(MessiDesign.nr)
                    .accessibilityIdentifier("dual-nr-band")
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.padding(12).background(MessiDesign.canvas,in:RoundedRectangle(cornerRadius:13))
    }
    @ViewBuilder private var configuredTexts: some View {
        Text("الوضع المضبوط: " + snapshot.configuredModeLabel).font(.caption).foregroundStyle(.secondary)
        if !snapshot.mode.isEmpty {
            Text("نوع الاتصال: " + (RouterFieldText.networkType(snapshot.mode) ?? "غير معروف")).font(.caption).foregroundStyle(.secondary)
        }
    }
    private var caHeader: some View {
        let tint: Color = snapshot.lteCAActive ? MessiDesign.accent : Color.secondary
        let state: String = snapshot.lteCAActive ? "نشط" : "غير نشط / غير مؤكد"
        return HStack {
            Text("دمج ترددات LTE — CA").font(.subheadline.weight(.semibold))
            Spacer()
            Text(state).font(.caption).foregroundStyle(tint)
        }
    }
    private func secondaryRow(_ carrier:RadioSnapshot.Secondary) -> some View {
        let channel: String = carrier.channel.isEmpty
            ? "غير معروفة" : carrier.channel
        let width: String = carrier.bandwidth.map {
            "، عرض النطاق " + messiBidiIsolate(technicalNumber($0)) + " ميغاهرتز"
        } ?? ""
        let pci: String = carrier.pci.map { "، معرّف الخلية PCI " + $0 } ?? ""
        let spoken: String = "حامل ثانوي B\(carrier.band)، القناة EARFCN \(channel)\(width)\(pci)"
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment:.leading,spacing:3) {
                    secondaryRowContent(carrier,horizontal:false)
                }
            } else {
                HStack { secondaryRowContent(carrier,horizontal:true) }
            }
        }.environment(\.layoutDirection,.leftToRight)
            .accessibilityElement(children:.combine)
            .accessibilityLabel(spoken)
    }
    @ViewBuilder private var secondarySection: some View {
        if snapshot.secondary.isEmpty {
            Text("لا توجد خلايا ثانوية مبلّغ عنها.").font(.caption).foregroundStyle(.secondary)
        } else {
            ForEach(snapshot.secondary) { carrier in
                secondaryRow(carrier)
            }
        }
        if let bandwidth = snapshot.reportedLTEBandwidth {
            Text("عرض LTE المبلّغ للنطاقات المجمّعة: \u{2066}" + technicalNumber(bandwidth) + " MHz\u{2069}")
                .font(.caption).foregroundStyle(.secondary)
        }
        Text("البرج والراوتر يقرران الدمج الفعلي. قد تُبلّغ الخلايا الثانوية حتى عندما لا تكون مفعّلة.").font(.caption2).foregroundStyle(.secondary)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            header
            linkRow
            configuredTexts
            Divider()
            caHeader
            secondarySection
        }.surface()
    }
    @ViewBuilder private func secondaryRowContent(_ carrier:RadioSnapshot.Secondary,horizontal:Bool) -> some View {
        Text("B\(carrier.band)").font(.system(.subheadline,design:.monospaced)).foregroundStyle(MessiDesign.accent)
        if horizontal { Spacer() }
        Text(carrier.channel.isEmpty ? "—" : "EARFCN " + carrier.channel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        if let bw = carrier.bandwidth { Text(technicalNumber(bw) + " MHz").font(.caption.monospacedDigit()) }
        if let pci = carrier.pci { Text("PCI " + pci).font(.caption.monospacedDigit()) }
    }
}

private struct RouterPrivacyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                Text("يتصل التطبيق بالراوتر عبر شبكة Wi-Fi المحلية عند اختيارك الاتصال. تحفظ كلمة مرور الإدارة في Keychain، وتبقى بيانات الجلسة في الذاكرة.")
                Text("تبدأ اختبارات الشبكة الخارجية بطلبك. تحفظ نتائج المقارنة في الجهاز ويمكن مسحها من التشخيص.")
                Text("مشاركة التشخيص اختيارية. يحتوي التقرير على أوقات العمليات ونتائجها ولا يتضمن عناوين الشبكة أو كلمات المرور أو معرّفات الأجهزة والشريحة.")
                Text("لإعدادات الفيرموير والتحديث أو الصيانة، افتح لوحة الراوتر المحلية من إدارة الراوتر وراجع تعليمات مشغّل الجهاز.")
            }.padding()
        }.navigationTitle("الخصوصية").background(MessiDesign.canvas)
    }
}

struct ProfileEditor: View {
    @ObservedObject var store: RouterStore
    let profile: RouterProfile?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = "192.168.0.1"
    @State private var password = ""
    @State private var showPassword = false
    @State private var error = ""
    private var editorSaveHint: String {
        if store.busy { return "غير متاح الآن: عملية جارية؛ انتظر انتهاءها" }
        if profile == nil && password.isEmpty {
            return "غير متاح الآن: أدخل كلمة مرور الإدارة أولًا"
        }
        return ""
    }
    private var passwordLabel: String {
        profile == nil ? "كلمة مرور الإدارة" : "كلمة مرور جديدة (اختياري)"
    }
    private var addressRow: some View {
        LabeledContent {
            TextField("",text:$address).keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                .multilineTextAlignment(.leading)
                .environment(\.layoutDirection,.leftToRight)
                .accessibilityLabel("عنوان الراوتر")
                .accessibilityIdentifier("editor-address")
        } label: {
            Text("عنوان الراوتر")
        }
    }
    private var passwordRow: some View {
        LabeledContent {
            HStack {
                Group {
                    if showPassword {
                        TextField("",text:$password)
                    } else {
                        SecureField("",text:$password)
                    }
                }.multilineTextAlignment(.leading)
                    .environment(\.layoutDirection,.leftToRight)
                    .accessibilityLabel(passwordLabel)
                    .accessibilityIdentifier("editor-password")
                Button { showPassword.toggle() } label: {
                    Image(systemName:showPassword ? "eye.slash" : "eye").frame(width:44,height:44)
                }.buttonStyle(.plain)
                    .accessibilityLabel(showPassword ? "إخفاء كلمة المرور" : "إظهار كلمة المرور")
                    .accessibilityIdentifier("editor-password-visibility")
            }.textInputAutocapitalization(.never).autocorrectionDisabled()
        } label: {
            Text(passwordLabel)
        }
    }
    @ViewBuilder private var routerSection: some View {
                Section {
                    TextField("الاسم",text:$name).accessibilityIdentifier("editor-name")
                    if name.count >= 64 {
                        Text("بلغت الحد الأقصى للاسم (64 حرفًا).").font(.caption2).foregroundStyle(.secondary)
                    }
                    // Arabic label stays on the RTL leading side;
                    // only the typed address itself is LTR.
                    addressRow
                    if address.count >= 15 {
                        Text("بلغت الحد الأقصى للعنوان (15 حرفًا).").font(.caption2).foregroundStyle(.secondary)
                    }
                    LabeledContent("المستخدم", value:"admin")
                    passwordRow
                } header: {
                    Text("الراوتر")
                } footer: {
                    if profile == nil {
                        Text("كلمة مرور الإدارة مطلوبة عند إضافة راوتر جديد")
                    }
                }
    }
    @ViewBuilder private var saveSection: some View {
                Section {
                    if store.busy {
                        Text("عملية جارية الآن؛ الحفظ مقفل حتى تنتهي.")
                            .font(.caption).foregroundStyle(.orange)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    Button("حفظ واتصال") {
                        do {
                            let saved = try store.save(name:name,address:address,password:password,existing:profile)
                            password = ""; dismiss(); Task { await store.connect(saved) }
                        } catch { self.error = arabicErrorText(error) }
                    }.disabled(store.busy || (profile == nil && password.isEmpty))
                        .accessibilityHint(editorSaveHint)
                        .accessibilityIdentifier("editor-save-connect")
                    Button("حفظ فقط") {
                        do {
                            _ = try store.save(name:name,address:address,password:password,existing:profile)
                            password = ""; dismiss()
                        } catch { self.error = arabicErrorText(error) }
                    }.disabled(store.busy || (profile == nil && password.isEmpty))
                        .accessibilityHint(editorSaveHint)
                        .accessibilityIdentifier("editor-save")
                }
    }
    var body: some View {
        NavigationStack {
            Form {
                routerSection
                Section { Text("تُحفظ كلمة المرور في Keychain على هذا الجهاز فقط. اتصل بشبكة راوترك الموثوقة فقط. واجهة الراوتر تستخدم HTTP محليًا دون تشفير.").font(.footnote) }
                if !error.isEmpty { Text(error).foregroundStyle(.orange) }
                saveSection
            }.announceChanges(of:error)
            .navigationTitle(profile == nil ? "إضافة راوتر" : "تعديل الراوتر")
                .onChange(of:name) { [old=name] new in error = ""; if new.count > 64 { name = old } }
                .onChange(of:address) { [old=address] new in error = ""; if new.count > 15 { address = old } }
                .onChange(of:password) { _ in error = "" }
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("إلغاء") { password = ""; dismiss() }.accessibilityIdentifier("editor-cancel") } }
                .onAppear { if name.isEmpty { name = profile?.name ?? "ZTE MC801A" }; if address == "192.168.0.1" { address = profile?.address ?? address } }
        }
    }
}
