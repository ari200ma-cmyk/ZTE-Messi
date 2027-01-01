import SwiftUI
import Charts

// Gaming Ping / Servers / Speedtest screens, in the 0.8.8 design
// language (dark canvas, tinted glowing cards, Arabic RTL). Every
// target states what it really is: official point, Valve Relay,
// region estimate, or nearest Cloudflare PoP.

private func gamingNumber(_ value: Double?) -> String {
    value.map(technicalNumber) ?? "—"
}

struct GamingHubView: View {
    @ObservedObject var store: RouterStore
    @StateObject private var gaming = GamingStore()
    enum Section: String, CaseIterable { case ping = "Gaming Ping", servers = "Servers", speed = "Speedtest" }
    @State private var section: Section = .ping
    var initialSection: Section = .ping

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("القسم", selection: $section) {
                ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).frame(minHeight: 44)
                .accessibilityIdentifier("gaming-hub-picker")
            switch section {
            case .ping: GamingPingView(store: store, gaming: gaming)
            case .servers: GamingServersView(store: store, gaming: gaming)
            case .speed: GamingSpeedtestView(store: store, gaming: gaming)
            }
        }
        .onAppear { section = initialSection; gaming.bind(store) }
        .onChange(of: store.connected?.id) { _ in gaming.bind(store) }
    }
}

private struct GamingLockReason: View {
    @ObservedObject var store: RouterStore
    @ObservedObject var gaming: GamingStore
    var body: some View {
        if !store.ready && !gaming.busy {
            Text(reason).font(.caption).foregroundStyle(MessiDesign.warning)
                .accessibilityIdentifier("gaming-lock-reason")
        }
    }
    private var reason: String {
        if store.connected == nil { return "اتصل بالراوتر أولًا لبدء القياس." }
        if !store.wifiAvailable { return "يلزم اتصال Wi-Fi بالراوتر لبدء القياس." }
        if let reason = store.readOnlyReason { return reason + "؛ يلزم تأكيد الجلسة لبدء القياس." }
        if !store.targetVerified { return "لم يتأكد طراز الراوتر بعد؛ القياس مقفل حتى التأكيد." }
        if store.busy { return "عملية جارية الآن؛ انتظر انتهاءها لبدء القياس." }
        return "بانتظار قراءة حديثة من الراوتر لبدء القياس."
    }
}

private struct GamingStatsGrid: View {
    let summary: ProbeSummary
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
            stat("الوسيط Median", summary.median, "ms")
            stat("المتوسط Average", summary.average, "ms")
            stat("الأدنى Min", summary.minimum, "ms")
            stat("الأعلى Max", summary.maximum, "ms")
            stat("P95", summary.p95, "ms")
            stat("التذبذب Jitter", summary.jitter, "ms")
            stat("فقد الحزم", summary.packetLossPercent, "%")
            stat("الاستقرار Stability", summary.stabilityPercent, "%")
            VStack(spacing: 2) {
                Text("\(summary.timeoutCount)").font(.headline.monospacedDigit())
                Text("Timeout (مهلة لكل عينة)").font(.caption2).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity, minHeight: 56).padding(.horizontal, 4)
                .background(MessiDesign.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .combine)
            VStack(spacing: 2) {
                Text("\(summary.received)/\(summary.sent)").font(.headline.monospacedDigit())
                Text("ردود/محاولات").font(.caption2).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 56)
                .background(MessiDesign.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
        }.accessibilityIdentifier("gaming-stats")
    }
    private func stat(_ title: String, _ value: Double?, _ unit: String) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(gamingNumber(value)).font(.headline.monospacedDigit())
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }.environment(\.layoutDirection, .leftToRight)
            Text(title).font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, minHeight: 56).padding(.horizontal, 4)
            .background(MessiDesign.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
    }
}

private struct GamingSamplesChart: View {
    let samples: [Double?]
    var body: some View {
        if samples.contains(where: { $0 != nil }) {
            Chart {
                ForEach(Array(samples.enumerated()), id: \.offset) { index, value in
                    if let value {
                        LineMark(x: .value("العينة", index + 1), y: .value("ms", value))
                            .foregroundStyle(MessiDesign.accent)
                        PointMark(x: .value("العينة", index + 1), y: .value("ms", value))
                            .foregroundStyle(MessiDesign.nr)
                    }
                }
            }.frame(height: 140)
                .chartXAxisLabel("العينة").chartYAxisLabel("ms")
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityIdentifier("gaming-chart")
        }
    }
}

private struct GamingDiagnosisCard: View {
    @ObservedObject var gaming: GamingStore
    var body: some View {
        if !gaming.diagnosisLines.isEmpty || !gaming.radioLines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                MessiSectionHeader(title: "تشخيص مرتبط بإشارة الراوتر", icon: "antenna.radiowaves.left.and.right", tint: MessiDesign.violet)
                ForEach(gaming.radioLines, id: \.self) { line in
                    Text(line).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .environment(\.layoutDirection, .leftToRight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(gaming.diagnosisLines, id: \.self) { line in
                    Text("• " + line).font(.caption).foregroundStyle(.secondary)
                }
            }.accessibilityIdentifier("gaming-diagnosis")
        }
    }
}

private struct GamingDiscoverySection: View {
    @ObservedObject var store: RouterStore
    @ObservedObject var gaming: GamingStore
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            MessiSectionHeader(title: "اكتشاف سيرفرات الألعاب", icon: "magnifyingglass", tint: MessiDesign.accent)
            Text("يفحص كل الوجهات الموثقة للألعاب العشر (Fortnite ثلاث نقاط، Apex وSiege عبر UDP Beacon، وCS2 Relay حي حتى 4 عناوين) بـ\(GamingCatalog.discoverySampleCount) عينات لكل وجهة، ويرتّب حسب فقد الحزم ثم الوسيط ثم التذبذب. الألعاب بلا وجهة موثوقة تظهر صراحة ولا تُرتَّب كسيرفرات، وتقدير المنطقة لا يدخل الترتيب.")
                .font(.caption).foregroundStyle(.secondary)
            if gaming.activity == .discovery {
                ProgressView()
                Text(gaming.discoveryProgress).font(.caption)
                    .accessibilityIdentifier("gaming-discovery-progress")
                Button("إيقاف الاكتشاف", role: .destructive) { gaming.stop() }
                    .buttonStyle(.bordered).controlSize(.large).frame(minHeight: 44)
                    .accessibilityIdentifier("gaming-discovery-stop")
            } else {
                Button("اكتشاف سيرفرات الألعاب") { gaming.runDiscovery() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .tint(MessiDesign.accent).foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .disabled(!store.ready || store.probing || gaming.busy)
                    .accessibilityIdentifier("gaming-discovery-start")
            }
            ForEach(Array(gaming.discoveryResults.enumerated()), id: \.element.id) { index, row in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(row.measured ? "\(index + 1)." : "—")
                            .font(.subheadline.bold().monospacedDigit())
                            .foregroundStyle(MessiDesign.accent)
                        Text(row.targetTitle).font(.subheadline.weight(.semibold))
                        if row.measured && index == gaming.discoveryResults.firstIndex(where: { $0.measured }) {
                            MessiStatusPill(text: "أفضل سيرفر مكتشف", tint: MessiDesign.accent)
                        }
                        Spacer(minLength: 0)
                        MessiStatusPill(text: row.methodLabel, tint: MessiDesign.blue)
                    }
                    Text(row.kindLabel).font(.caption2).foregroundStyle(.secondary)
                    if row.measured {
                        Text("وسيط \(gamingNumber(row.summary.median)) ms · متوسط \(gamingNumber(row.summary.average)) ms · أدنى \(gamingNumber(row.summary.minimum)) · أعلى \(gamingNumber(row.summary.maximum)) · تذبذب \(gamingNumber(row.summary.jitter)) ms · فقد \(gamingNumber(row.summary.packetLossPercent))% · استقرار \(gamingNumber(row.summary.stabilityPercent))% · Timeout \(row.summary.timeoutCount)/\(row.summary.sent)")
                            .font(.caption2.monospacedDigit())
                    }
                    if !row.note.isEmpty {
                        Text(row.note).font(.caption2).foregroundStyle(.secondary)
                    }
                }.padding(10).frame(minHeight: 56)
                    .background(MessiDesign.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("gaming-discovery-row-\(row.id)")
            }
        }
    }
}

struct GamingPingView: View {
    @ObservedObject var store: RouterStore
    @ObservedObject var gaming: GamingStore
    @State private var game: GamingGame = .fortnite
    @State private var targetID: String?
    @State private var method: ProbeKind = .icmp
    @State private var label = ""
    @State private var showClear = false
    @State private var selectedRecord: UUID?

    private var targets: [GamingTarget] {
        let relays = (gaming.relays[game] ?? []).map { $0.target(game: game) }
        return relays + GamingCatalog.targets(for: game)
    }
    private var target: GamingTarget {
        targets.first { $0.id == targetID } ?? targets[0]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MessiSectionHeader(title: "Gaming Ping", icon: "gamecontroller", tint: MessiDesign.accent)
            Text("قياس فعلي من جهازك عبر Wi-Fi: \(GamingCatalog.sampleCount) عينة لكل اختبار. نوع القياس ووجهته موضحان دائمًا، والتقدير لا يُعرض كسيرفر لعبة.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("اللعبة", selection: $game) {
                ForEach(GamingGame.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.menu).frame(minHeight: 44)
                .accessibilityIdentifier("gaming-game-picker")
                .onChange(of: game) { _ in
                    targetID = nil
                    method = targets[0].methods[0]
                    if game.steamAppID != nil && gaming.relays[game] == nil {
                        gaming.fetchRelays(for: game)
                    }
                }
            Text(game.evidenceNote).font(.caption).foregroundStyle(.secondary)
            if game.steamAppID != nil {
                HStack(spacing: 8) {
                    Button("تحديث عناوين Relay") { gaming.fetchRelays(for: game) }
                        .buttonStyle(.bordered).frame(minHeight: 44)
                        .disabled(gaming.busy)
                        .accessibilityIdentifier("gaming-fetch-relays")
                    if !gaming.relayMessage.isEmpty {
                        Text(gaming.relayMessage).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Picker("الوجهة", selection: Binding(get: { target.id }, set: { targetID = $0 })) {
                ForEach(targets) { Text($0.title).tag($0.id) }
            }.pickerStyle(.menu).frame(minHeight: 44)
                .accessibilityIdentifier("gaming-target-picker")
                .onChange(of: targetID) { _ in
                    if !target.methods.contains(method) { method = target.methods[0] }
                }
            targetBadge
            Picker("نوع القياس", selection: $method) {
                ForEach(target.methods, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).frame(minHeight: 44)
                .accessibilityIdentifier("gaming-method-picker")
            Text(method.explanation).font(.caption).foregroundStyle(.secondary)
            TextField("وصف التجربة مثل قرب النافذة", text: $label)
                .textFieldStyle(.roundedBorder).disabled(gaming.busy)
            if gaming.activity == .ping {
                ProgressView(value: Double(gaming.samples.count),
                             total: Double(GamingCatalog.sampleCount))
                Text("العينة \(gaming.samples.count) من \(GamingCatalog.sampleCount)")
                    .font(.caption.monospacedDigit())
                if let live = gaming.samples.last ?? nil {
                    Text("Ping مباشر: \(gamingNumber(live)) ms")
                        .font(.title3.bold().monospacedDigit()).foregroundStyle(MessiDesign.accent)
                        .accessibilityIdentifier("gaming-live-ping")
                }
                Button("إيقاف الاختبار", role: .destructive) { gaming.stop() }
                    .buttonStyle(.bordered).controlSize(.large).frame(minHeight: 44)
                    .accessibilityIdentifier("gaming-stop")
            } else {
                Button("بدء القياس (\(GamingCatalog.sampleCount) عينة)") {
                    selectedRecord = nil
                    gaming.runPing(target: target, method: method, label: label)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                    .tint(MessiDesign.accent).foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .disabled(!store.ready || store.probing || gaming.busy)
                    .accessibilityIdentifier("gaming-start")
            }
            GamingLockReason(store: store, gaming: gaming)
            if !gaming.samples.isEmpty {
                GamingStatsGrid(summary: gaming.summary)
                Text(ProbeSummary.stabilityDefinition + " مهلة Timeout: \(method.timeoutSeconds) ثوانٍ لكل عينة بهذه الطريقة.")
                    .font(.caption2).foregroundStyle(.secondary)
                GamingSamplesChart(samples: gaming.samples)
            }
            if !gaming.dnsNote.isEmpty {
                Text(gaming.dnsResolutionMS.map { "زمن حل DNS: \(gamingNumber($0)) ms — " + gaming.dnsNote } ?? gaming.dnsNote)
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("gaming-dns-resolution")
            }
            if !gaming.message.isEmpty {
                Text(gaming.message).font(.caption).foregroundStyle(MessiDesign.warning)
                    .accessibilityIdentifier("gaming-message")
            }
            GamingDiagnosisCard(gaming: gaming)
            GamingDiscoverySection(store: store, gaming: gaming)
            history
        }.surface(tint: MessiDesign.accent)
            .confirmationDialog("مسح الاختبارات المحفوظة؟", isPresented: $showClear) {
                Button("مسح", role: .destructive) { store.clearGames(); selectedRecord = nil }
            }
    }

    private var targetBadge: some View {
        VStack(alignment: .leading, spacing: 4) {
            MessiStatusPill(text: target.kind.label,
                            tint: target.kind.isEstimate ? MessiDesign.warning : MessiDesign.accent)
            Text(target.targetDescription).font(.caption.monospacedDigit())
                .environment(\.layoutDirection, .leftToRight)
                .textSelection(.enabled)
            if let city = target.city {
                Text("المدينة: \(city.title) — \(city.country)").font(.caption).foregroundStyle(.secondary)
            }
            if let region = target.region {
                Text("المنطقة: \(region)").font(.caption).foregroundStyle(.secondary)
            }
            if let source = target.sourceName {
                Text("المصدر: \(source)\(target.verifiedAt.map { " · تحقق \($0)" } ?? "")\(target.serverType.map { " · النوع \($0)" } ?? "")")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let url = target.sourceURL {
                Text(url).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
    }

    private var history: some View {
        Group {
            if let current = store.gameRecords.first(where: { $0.id == selectedRecord })
                ?? store.gameRecords.first {
                Divider()
                MessiSectionHeader(title: "السجل والمقارنة", icon: "chart.bar", tint: MessiDesign.blue)
                Text(recordTitle(current)).font(.subheadline.weight(.semibold))
                GamingStatsGrid(summary: current.summary)
                GamingSamplesChart(samples: current.samples)
                let ranked = current.ranked(store.gameRecords).prefix(5)
                if ranked.count > 1 {
                    Text("الأفضل بين قياسات متماثلة الوجهة والطريقة والعدد والسياق:")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(ranked)) { row in
                        HStack {
                            Text(recordName(row)).font(.caption.weight(.semibold))
                                .foregroundStyle(MessiDesign.accent)
                            Spacer()
                            Text("وسيط \(gamingNumber(row.summary.median)) ms · فقد \(gamingNumber(row.summary.packetLossPercent))%")
                                .font(.caption.monospacedDigit())
                        }.frame(minHeight: 44)
                    }
                }
                DisclosureGroup("كل الاختبارات المحفوظة (\(store.gameRecords.count))") {
                    ForEach(store.gameRecords) { row in
                        Button { selectedRecord = row.id } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(recordName(row)).font(.caption.weight(.semibold))
                                Text(recordTitle(row)).font(.caption2).foregroundStyle(.secondary)
                                Text("وسيط \(gamingNumber(row.summary.median)) ms · متوسط \(gamingNumber(row.summary.average)) ms · P95 \(gamingNumber(row.summary.p95)) ms · تذبذب \(gamingNumber(row.summary.jitter)) ms · فقد \(gamingNumber(row.summary.packetLossPercent))%")
                                    .font(.caption2.monospacedDigit())
                            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }.buttonStyle(.plain)
                        Divider()
                    }
                    Text("مقارنة أوسع (كل الوجهات، مرتّبة بفقد الحزم ثم الوسيط — انتبه لاختلاف نوع الوجهة والطريقة):")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(store.gameRecords.sorted {
                        let a = $0.summary, b = $1.summary
                        if a.packetLossPercent != b.packetLossPercent {
                            return (a.packetLossPercent ?? 100) < (b.packetLossPercent ?? 100)
                        }
                        return (a.median ?? .infinity) < (b.median ?? .infinity)
                    }.prefix(10)) { row in
                        Text("\(recordName(row)) · \(row.targetKind?.label ?? row.kind.rawValue) · وسيط \(gamingNumber(row.summary.median)) ms · فقد \(gamingNumber(row.summary.packetLossPercent))% · استقرار \(gamingNumber(row.summary.stabilityPercent))%")
                            .font(.caption2.monospacedDigit()).frame(minHeight: 44)
                    }
                    Button("حذف نتائج الجهاز", role: .destructive) { showClear = true }
                        .frame(minHeight: 44)
                }.font(.subheadline)
            }
        }
    }

    private func recordName(_ record: GameRecord) -> String {
        (record.label.isEmpty ? (record.serverTitle ?? record.kind.rawValue) : record.label)
            + " · " + record.date.formatted(date: .abbreviated, time: .shortened)
    }
    private func recordTitle(_ record: GameRecord) -> String {
        var parts = [record.kind.rawValue, record.target, "\(record.samples.count) عينة"]
        if let kind = record.targetKind { parts.append(kind.label) }
        if let city = record.cityTitle { parts.append(city) }
        return parts.joined(separator: " · ")
    }
}

struct GamingServersView: View {
    @ObservedObject var store: RouterStore
    @ObservedObject var gaming: GamingStore
    @State private var method: ProbeKind = .icmp

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MessiSectionHeader(title: "Servers — المدن والخوادم", icon: "server.rack", tint: MessiDesign.nr)
            Text("لا توجد سيرفرات Speedtest عامة قابلة للدمج قانونيًا في هذه المدن: ترخيص Ookla يمنع، وFast.com بلا واجهة. نقاط Cloudflare تعمل بـAnycast لأقرب نقطة فقط، فلا يمكن استهداف مدينة منفردة؛ القياس يذهب لأقرب نقطة وتظهر نتيجته كما هي.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(GamingCity.allCases) { city in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(city.title) — \(city.country)").font(.subheadline.weight(.semibold))
                        if let pop = city.cloudflarePoP {
                            Text("نقطة Cloudflare موجودة (\(pop)) — تُقاس فقط إن كانت الأقرب إليك")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("لا نقطة Cloudflare في أبوظبي — الأقرب غالبًا دبي، ولا يُدّعى قياس أبوظبي")
                                .font(.caption).foregroundStyle(MessiDesign.warning)
                        }
                    }
                    Spacer(minLength: 0)
                    MessiStatusPill(text: city.cloudflarePoP ?? "لا PoP",
                                    tint: city.cloudflarePoP == nil ? MessiDesign.warning : MessiDesign.nr)
                }.padding(10).frame(minHeight: 56)
                    .background(MessiDesign.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("servers-city-\(city.rawValue)")
            }
            Divider()
            MessiSectionHeader(title: "قياس أقرب نقطة", icon: "waveform.path.ecg", tint: MessiDesign.blue)
            Picker("نوع القياس", selection: $method) {
                ForEach(GamingCatalog.cloudflareNearest.methods, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).frame(minHeight: 44)
            Text(method.explanation + " · الوجهة \(GamingCatalog.cloudflareNearest.targetDescription)")
                .font(.caption).foregroundStyle(.secondary)
            measureButton(target: GamingCatalog.cloudflareNearest, title: "قياس أقرب نقطة Cloudflare")
            ForEach(GamingCatalog.dnsResolvers) { resolver in
                measureButton(target: resolver, title: "قياس \(resolver.title) (UDP DNS)")
            }
            Divider()
            MessiSectionHeader(title: "وجهات ألعاب موثقة", icon: "gamecontroller", tint: MessiDesign.accent)
            Text("الوجهات الموثقة من قاعدة GameServers.json (تحقق \(GamingCatalog.verifiedAt)): Fortnite ثلاث نقاط ICMP، Apex وSiege عبر UDP Beacon لمنطقة الاستضافة، وCS2 Valve Relay حي في دبي/الفجيرة. بقية الألعاب الست بلا وجهة موثوقة وتُعرض تقدير منطقة موسومًا فقط.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(GamingCatalog.entries) { entry in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(entry.gameValue?.title ?? entry.game).font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        MessiStatusPill(text: entry.measurable ? (entry.availability == "live" ? "حي" : "قابل للقياس") : "لا وجهة موثوقة",
                                        tint: entry.measurable ? MessiDesign.accent : MessiDesign.warning)
                    }
                    Text("\(entry.region)\(entry.city.map { " — \($0)" } ?? "") · \(entry.serverType)\(entry.protocolName.map { " · \($0)" } ?? "")\(entry.port.map { ":\($0)" } ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                    if let host = entry.host {
                        Text(host).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            .environment(\.layoutDirection, .leftToRight)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    Text("المصدر: \(entry.source) · تحقق \(entry.verifiedAt)")
                        .font(.caption2).foregroundStyle(.secondary)
                    if !entry.note.isEmpty {
                        Text(entry.note).font(.caption2).foregroundStyle(.secondary)
                    }
                }.padding(10).frame(minHeight: 56)
                    .background(MessiDesign.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("servers-entry-\(entry.id)")
            }
            GamingDiscoverySection(store: store, gaming: gaming)
            GamingDiagnosisCard(gaming: gaming)
            if gaming.activity == .ping {
                ProgressView(value: Double(gaming.samples.count),
                             total: Double(GamingCatalog.sampleCount))
                if let live = gaming.samples.last ?? nil {
                    Text("Ping مباشر: \(gamingNumber(live)) ms")
                        .font(.title3.bold().monospacedDigit()).foregroundStyle(MessiDesign.accent)
                        .accessibilityIdentifier("servers-live-ping")
                }
                Button("إيقاف الاختبار", role: .destructive) { gaming.stop() }
                    .buttonStyle(.bordered).frame(minHeight: 44)
                    .accessibilityIdentifier("servers-stop")
            }
            GamingLockReason(store: store, gaming: gaming)
            if !gaming.samples.isEmpty {
                GamingStatsGrid(summary: gaming.summary)
                GamingSamplesChart(samples: gaming.samples)
            }
            if !gaming.message.isEmpty {
                Text(gaming.message).font(.caption).foregroundStyle(MessiDesign.warning)
            }
        }.surface(tint: MessiDesign.nr)
    }

    private func measureButton(target: GamingTarget, title: String) -> some View {
        Button(title) {
            gaming.runPing(target: target,
                           method: target.methods.contains(method) ? method : target.methods[0],
                           label: target.title)
        }.buttonStyle(.bordered).controlSize(.large)
            .frame(maxWidth: .infinity, minHeight: 48)
            .disabled(!store.ready || store.probing || gaming.busy)
            .accessibilityIdentifier("servers-measure-\(target.id)")
    }
}

struct GamingSpeedtestView: View {
    @ObservedObject var store: RouterStore
    @ObservedObject var gaming: GamingStore
    @State private var confirmData = false
    @State private var showClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MessiSectionHeader(title: "Speedtest داخلي", icon: "speedometer", tint: MessiDesign.orange)
            MessiStatusPill(text: "المصدر: " + CloudflareSpeed.sourceLabel, tint: MessiDesign.orange)
            Text(CloudflareSpeed.disclaimer).font(.caption).foregroundStyle(.secondary)
            Text("يستهلك الاختبار حتى \(CloudflareSpeed.maximumBytes / 1_000_000) MB تقريبًا من بياناتك، ويعمل عبر Wi-Fi الراوتر فقط، ولا يعمل مع قياس Ping في الوقت نفسه.")
                .font(.caption).foregroundStyle(MessiDesign.warning)
            if gaming.activity == .speedtest {
                ProgressView(value: gaming.speedProgress)
                Text(gaming.speedPhase).font(.caption)
                    .accessibilityIdentifier("speedtest-phase")
                Button("إيقاف الاختبار", role: .destructive) { gaming.stop() }
                    .buttonStyle(.bordered).controlSize(.large).frame(minHeight: 44)
                    .accessibilityIdentifier("speedtest-stop")
            } else {
                Button("بدء قياس السرعة") { confirmData = true }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .tint(MessiDesign.orange).foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .disabled(!store.ready || store.probing || gaming.busy)
                    .accessibilityIdentifier("speedtest-start")
            }
            GamingLockReason(store: store, gaming: gaming)
            if let record = gaming.lastSpeed {
                resultCard(record)
            }
            GamingDiagnosisCard(gaming: gaming)
            if !gaming.message.isEmpty {
                Text(gaming.message).font(.caption).foregroundStyle(MessiDesign.warning)
                    .accessibilityIdentifier("speedtest-message")
            }
            if gaming.speedRecords.count > 1 {
                Divider()
                MessiSectionHeader(title: "سجل السرعة", icon: "chart.bar", tint: MessiDesign.blue)
                Chart {
                    ForEach(Array(gaming.speedRecords.reversed().enumerated()), id: \.offset) { index, record in
                        if let down = record.downloadMbps {
                            BarMark(x: .value("الاختبار", index + 1), y: .value("Mbps", down))
                                .foregroundStyle(MessiDesign.accent)
                        }
                    }
                }.frame(height: 130).chartYAxisLabel("Mbps تحميل")
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityIdentifier("speedtest-chart")
                ForEach(gaming.speedRecords) { record in
                    HStack {
                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                        Spacer()
                        Text("↓ \(gamingNumber(record.downloadMbps)) · ↑ \(gamingNumber(record.uploadMbps)) Mbps")
                            .font(.caption.monospacedDigit())
                            .environment(\.layoutDirection, .leftToRight)
                    }.frame(minHeight: 44)
                    Divider()
                }
                Button("حذف سجل السرعة", role: .destructive) { showClear = true }
                    .frame(minHeight: 44)
            }
        }.surface(tint: MessiDesign.orange)
            .confirmationDialog("بدء قياس السرعة عبر Cloudflare؟", isPresented: $confirmData) {
                Button("بدء (حتى \(CloudflareSpeed.maximumBytes / 1_000_000) MB)") {
                    gaming.runSpeedtest()
                }
                Button("إلغاء", role: .cancel) {}
            } message: {
                Text("سيُقاس التحميل والرفع وزمن الاستجابة إلى أقرب نقطة Cloudflare عبر Wi-Fi الراوتر.")
            }
            .confirmationDialog("مسح سجل السرعة؟", isPresented: $showClear) {
                Button("مسح", role: .destructive) { gaming.clearSpeedRecords() }
            }
    }

    private func resultCard(_ record: SpeedRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                speedStat("التحميل", record.downloadMbps, MessiDesign.accent)
                speedStat("الرفع", record.uploadMbps, MessiDesign.nr)
            }
            HStack(spacing: 8) {
                speedStat("Idle خامل (وسيط HTTP)", record.idleLatencyMS ?? record.latencyMS, MessiDesign.blue, unit: "ms")
                speedStat("Loaded تحت الحمل (\(record.loadedSampleCount ?? 0) عينات)", record.loadedLatencyMS, MessiDesign.orange, unit: "ms")
            }
            HStack(spacing: 8) {
                speedStat("تذبذب Idle", record.idleJitterMS ?? record.jitterMS, MessiDesign.violet, unit: "ms")
                speedStat("تذبذب Loaded", record.loadedJitterMS, MessiDesign.violet, unit: "ms")
            }
            if let idle = record.idleLatencyMS ?? record.latencyMS, let loaded = record.loadedLatencyMS {
                Text("فرق الحمل Bufferbloat: Loaded − Idle = \(gamingNumber(loaded - idle)) ms. Loaded قيس أثناء تنزيل الحمولة الكبيرة فعليًا، وعدد عيناته معروض أعلاه.")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("speedtest-bufferbloat")
            }
            Text("نقطة Cloudflare الفعلية: \(record.cityTitle ?? "غير معروفة")\(record.colo.map { " (\($0))" } ?? "") · \(record.date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("speedtest-colo")
        }
    }

    private func speedStat(_ title: String, _ value: Double?, _ tint: Color,
                           unit: String = "Mbps") -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(gamingNumber(value)).font(.title3.bold().monospacedDigit()).foregroundStyle(tint)
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }.environment(\.layoutDirection, .leftToRight)
            Text(title).font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, minHeight: 64).padding(.horizontal, 4)
            .background(MessiDesign.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
    }
}
