import SwiftUI
import Charts

// Gaming Ping / Servers / Speed screens in the 0.8.8 design
// language: glowing tinted cards, icon chips, Arabic RTL, one
// shared GamingStore owned by ContentView. Every target states
// what it really is: official point, Valve relay, region estimate,
// or nearest Cloudflare point. Results, messages and diagnosis are
// scoped to the screen that produced them.

private func gamingNumber(_ value: Double?) -> String {
    value.map(technicalNumber) ?? "—"
}

/// Shared by the ping and servers result sections, which live
/// in different view structs; a member of one is invisible to
/// the other (build #64).
private func gamingResultTitle(_ measured: GamingTarget,
                               _ method: ProbeKind) -> String {
    let title: String = messiBidiIsolate(measured.title)
    let methodText: String = messiBidiIsolate(method.label)
    return "نتيجة \(title) — \(methodText)"
}

/// Arabic spoken form of a visible unit, so VoiceOver never
/// hears a bare Latin abbreviation; the visible unit is unchanged.
private func gamingSpokenUnit(_ unit: String) -> String {
    switch unit {
    case "ms": return "مللي ثانية"
    case "Mbps": return "ميغابت في الثانية"
    case "%": return "بالمئة"
    default: return unit
    }
}

private struct GamingTileModifier: ViewModifier {
    let tint: Color
    let selected: Bool
    func body(content: Content) -> some View {
        let stroke: Color = tint.opacity(selected ? 0.9 : 0.4)
        let lineWidth: CGFloat = selected ? 1.6 : 1
        return content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MessiDesign.tile, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .stroke(stroke, lineWidth: lineWidth))
    }
}

private extension View {
    /// Inner tile inside a glowing card, matching the services rows.
    func gamingTile(tint: Color, selected: Bool = false)
        -> ModifiedContent<Self, GamingTileModifier> {
        modifier(GamingTileModifier(tint: tint, selected: selected))
    }
}

struct GamingHubView: View {
    @ObservedObject var store: RouterStore
    @EnvironmentObject private var gaming: GamingStore
    enum Section: String, CaseIterable {
        case ping, servers, speed
        var title: String {
            switch self {
            case .ping: return "بنق الألعاب"
            case .servers: return "الخوادم والمدن"
            case .speed: return "قياس السرعة"
            }
        }
        var icon: String {
            switch self {
            case .ping: return "gamecontroller"
            case .servers: return "server.rack"
            case .speed: return "speedometer"
            }
        }
        var tint: Color {
            switch self {
            case .ping: return MessiDesign.accent
            case .servers: return MessiDesign.nr
            case .speed: return MessiDesign.orange
            }
        }
    }
    @State private var section: Section
    // Selection state lives in the hub, not in the section views,
    // so switching sections never destroys the chosen game,
    // target, method, label or history selection.
    @AppStorage("gaming.lastGame") private var lastGameRaw = GamingGame.valorant.rawValue
    @State private var pingTargetID: String?
    @State private var pingMethod: ProbeKind = .icmp
    @State private var pingLabel = ""
    @State private var selectedRecordID: String?
    @State private var serversMethod: ProbeKind = .icmp
    @Environment(\.dynamicTypeSize) private var typeSize

    init(store: RouterStore, initialSection: Section = .ping) {
        self.store = store
        _section = State(initialValue: initialSection)
    }

    private var game: Binding<GamingGame> {
        Binding(get: { GamingGame(rawValue: lastGameRaw) ?? .valorant },
                set: { lastGameRaw = $0.rawValue })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionSelector
            switch section {
            case .ping:
                GamingPingView(store: store, gaming: gaming, game: game,
                               targetID: $pingTargetID, method: $pingMethod,
                               label: $pingLabel,
                               selectedRecordID: $selectedRecordID,
                               onSelectDiscovery: selectDiscovery)
            case .servers:
                GamingServersView(store: store, gaming: gaming,
                                  method: $serversMethod,
                                  onSelectEntry: selectEntry,
                                  onSelectDiscovery: selectDiscovery)
            case .speed:
                GamingSpeedtestView(store: store, gaming: gaming)
            }
        }
        // Bind only: appearing again must not reset the section the
        // user left open, and the store itself is the shared one.
        .onAppear { gaming.bind(store) }
        .onChange(of: store.connected?.id) { _ in gaming.bind(store) }
    }

    private var sectionSelector: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 8) { sectionButtons }
            } else {
                HStack(spacing: 8) { sectionButtons }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("gaming-hub-picker")
    }

    @ViewBuilder private var sectionButtons: some View {
        ForEach(Section.allCases, id: \.self) { item in
            sectionButton(item)
        }
    }

    private func sectionButton(_ item: Section) -> some View {
            Button { section = item } label: {
                Label(item.title, systemImage: item.icon)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .padding(.horizontal, 6)
                    .foregroundStyle(section == item ? .white : item.tint)
                    .background {
                        if section == item {
                            RoundedRectangle(cornerRadius: 16)
                                .fill(MessiDesign.selectedGradient)
                        } else {
                            RoundedRectangle(cornerRadius: 16)
                                .fill(MessiDesign.panel)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 16)
                        .stroke(item.tint.opacity(section == item ? 0.9 : 0.45),
                                lineWidth: 1.2))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("gaming-section-" + item.rawValue)
            .accessibilityAddTraits(section == item ? .isSelected : [])
    }

    /// A documented-destination card in Servers opens the same
    /// game/target in the Ping section instead of doing nothing.
    private func selectEntry(_ entry: GameServerEntry) {
        guard let gameValue = entry.gameValue else { return }
        lastGameRaw = gameValue.rawValue
        pingTargetID = entry.measurable && entry.availability == "static"
            ? entry.id : nil
        if let target = GamingCatalog.targets(for: gameValue)
            .first(where: { $0.id == pingTargetID }) {
            pingMethod = target.methods[0]
        }
        section = .ping
    }

    private func selectDiscovery(_ row: DiscoveryResult) {
        guard let gameValue = row.game else { return }
        lastGameRaw = gameValue.rawValue
        pingTargetID = row.measured ? row.id : nil
        if let method = row.method { pingMethod = method }
        section = .ping
    }
}

/// Why a measurement is blocked right now, branch by branch;
/// shared by the visible lock line and the disabled buttons'
/// accessibility hints so both name the same actual reason.
@MainActor private func gamingLockReason(store: RouterStore, gaming: GamingStore) -> String? {
    if gaming.busy { return gaming.activity.label + "؛ انتظر انتهاءه أو أوقفه." }
    if store.probing { return "قياس آخر جارٍ الآن؛ انتظر انتهاءه." }
    if store.ready { return nil }
    if store.connected == nil { return "اتصل بالراوتر أولًا لبدء القياس." }
    if !store.wifiAvailable { return "يلزم اتصال Wi-Fi بالراوتر لبدء القياس." }
    if let reason = store.readOnlyReason {
        return reason + "؛ يلزم تأكيد الجلسة لبدء القياس."
    }
    if !store.targetVerified {
        return "لم يتأكد طراز الراوتر بعد؛ القياس مقفل حتى التأكيد."
    }
    if store.busy { return "عملية جارية الآن؛ انتظر انتهاءها لبدء القياس." }
    return "بانتظار قراءة حديثة من الراوتر لبدء القياس."
}

/// Why a measurement button is disabled, in words, next to it:
/// router gate, legacy probe, or the gaming activity in flight.
private struct GamingLockReason: View {
    @ObservedObject var store: RouterStore
    @ObservedObject var gaming: GamingStore
    let suffix: String
    var body: some View {
        if let reason {
            Label(reason, systemImage: "lock")
                .font(.caption).foregroundStyle(MessiDesign.warning)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("gaming-lock-reason-" + suffix)
        }
    }
    private var reason: String? { gamingLockReason(store: store, gaming: gaming) }
}

/// Scoped result message: success is green, information is blue,
/// only real problems are amber, and it shows on its own screen.
private struct GamingMessageView: View {
    @ObservedObject var gaming: GamingStore
    let origins: [GamingStore.Origin]
    let suffix: String
    var body: some View {
        if !gaming.message.isEmpty, origins.contains(gaming.messageOrigin) {
            Label(gaming.message, systemImage: icon)
                .font(.caption.weight(.medium)).foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("gaming-message-\(suffix)")
        }
    }
    private var icon: String {
        switch gaming.messageKind {
        case .success: return "checkmark.circle"
        case .info: return "info.circle"
        case .warning: return "exclamationmark.triangle"
        }
    }
    private var tint: Color {
        switch gaming.messageKind {
        case .success: return MessiDesign.accent
        case .info: return MessiDesign.blue
        case .warning: return MessiDesign.warning
        }
    }
}

private struct GamingStatsGrid: View {
    let summary: ProbeSummary
    let identifier: String
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        // Fixed ten stats: eager rows, never lazy. A lazy grid
        // leaves below-fold stats unbuilt until scrolled near,
        // which is what made UI tests flake (builds #55/#56).
        VStack(spacing: 8) {
          ForEach(statRowStarts, id: \.self) { start in
            HStack(spacing: 8) {
              ForEach(statRows[start..<min(start + columnCount, statRows.count)], id: \.title) { row in
                stat(row.slug, row.title, row.value, row.unit)
              }
              if statRows.count - start < columnCount {
                ForEach(0..<(columnCount - (statRows.count - start)), id: \.self) { _ in
                  Color.clear.frame(maxWidth: .infinity, minHeight: 56)
                }
              }
            }
          }
          HStack(spacing: 8) {
            countStat("timeouts", "\(summary.timeoutCount)", "عينات بلا رد (مهلة)")
            countStat("replies", "\(summary.received)/\(summary.sent)", "ردود من المحاولات")
          }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
    private var columnCount: Int { typeSize.isAccessibilitySize ? 2 : 3 }
    private var statRowStarts: [Int] {
        Array(stride(from: 0, to: statRows.count, by: columnCount))
    }
    private var statRows: [(slug: String, title: String, value: Double?, unit: String)] {[
            ("median", "الوسيط", summary.median, "ms"),
            ("average", "المتوسط", summary.average, "ms"),
            ("minimum", "الأدنى", summary.minimum, "ms"),
            ("maximum", "الأعلى", summary.maximum, "ms"),
            ("p95", "المئوي 95", summary.p95, "ms"),
            ("jitter", "التذبذب", summary.jitter, "ms"),
            ("packet-loss", "فقد الحزم", summary.packetLossPercent, "%"),
            ("stability", "الاستقرار", summary.stabilityPercent, "%"),
        ]}
    private func stat(_ slug: String, _ title: String, _ value: Double?, _ unit: String) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(gamingNumber(value)).font(.headline.monospacedDigit())
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }.environment(\.layoutDirection, .leftToRight)
            Text(title).font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, minHeight: 56).padding(.horizontal, 4)
            .background(MessiDesign.tile, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(MessiDesign.cardBorder, lineWidth: 1))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title): \(messiBidiIsolate(gamingNumber(value))) \(gamingSpokenUnit(unit))")
            .accessibilityIdentifier(identifier + "-stat-" + slug)
    }
    private func countStat(_ slug: String, _ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline.monospacedDigit())
                .environment(\.layoutDirection, .leftToRight)
            Text(title).font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, minHeight: 56).padding(.horizontal, 4)
            .background(MessiDesign.tile, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(MessiDesign.cardBorder, lineWidth: 1))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title): \(value)")
            .accessibilityIdentifier(identifier + "-stat-" + slug)
    }
}

private struct GamingSamplesChart: View {
    let samples: [Double?]
    let identifier: String
    private var runs: [(offset: Int, element: [GamingChartSegments.Point])] {
        Array(GamingChartSegments.segments(samples).enumerated())
    }
    private var timeouts: [Int] {
        GamingChartSegments.timeoutIndices(samples)
    }
    var body: some View {
        if samples.contains(where: { $0 != nil }) {
            VStack(alignment: .leading, spacing: 4) {
                Chart {
                    // One series per contiguous reply run: a timeout
                    // breaks the line instead of being bridged.
                    ForEach(runs, id: \.offset) { run in
                        ForEach(run.element) { point in
                            LineMark(x: .value("العينة", point.index + 1),
                                     y: .value("مللي ثانية", point.value),
                                     series: .value("المقطع", run.offset))
                                .foregroundStyle(MessiDesign.accent)
                            PointMark(x: .value("العينة", point.index + 1),
                                      y: .value("مللي ثانية", point.value))
                                .foregroundStyle(MessiDesign.nr)
                        }
                    }
                    ForEach(timeouts, id: \.self) { index in
                        PointMark(x: .value("العينة", index + 1),
                                  y: .value("مللي ثانية", 0))
                            .foregroundStyle(MessiDesign.danger)
                            .symbol(.cross)
                    }
                }.frame(height: 140)
                    .chartXAxisLabel("العينة").chartYAxisLabel("ms")
                    .accessibilityLabel("رسم عينات البنق بالمللي ثانية")
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityIdentifier(identifier)
                if samples.contains(where: { $0 == nil }) {
                    Text("العلامات الحمراء أسفل الرسم عينات بلا رد، والخط ينقطع عندها.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Live readout while measuring: the latest sample even when it
/// timed out, plus the running median and reply counts.
private struct GamingLivePing: View {
    let samples: [Double?]
    let total: Int
    let identifier: String
    var body: some View {
        let summary = ProbeSummary(samples: samples)
        let summaryText: String = liveSummaryText(summary)
        let summarySpoken: String = summaryText
            .replacingOccurrences(of: " ms", with: " مللي ثانية")
        VStack(alignment: .leading, spacing: 3) {
            if let last = samples.last {
                if let value = last {
                    Text("البنق الآن: \(gamingNumber(value)) ms")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(MessiDesign.accent)
                        .accessibilityLabel("البنق الآن: " +
                            messiBidiIsolate(gamingNumber(value)) + " مللي ثانية")
                } else {
                    Text("آخر عينة: بلا رد (مهلة)")
                        .font(.title3.bold())
                        .foregroundStyle(MessiDesign.warning)
                }
            }
            Text(summaryText)
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(summarySpoken)
        }.accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
    }
    private func liveSummaryText(_ summary: ProbeSummary) -> String {
        "العينة \(samples.count) من \(total) · الوسيط حتى الآن \(gamingNumber(summary.median)) ms · ردود \(summary.received) · بلا رد \(summary.timeoutCount)"
    }
}

private struct GamingDiagnosisCard: View {
    @ObservedObject var gaming: GamingStore
    let origins: [GamingStore.Origin]
    let suffix: String
    private var radioLineRows: [(offset: Int, element: String)] {
        Array(gaming.radioLines.enumerated())
    }
    private var diagnosisLineRows: [(offset: Int, element: String)] {
        Array(gaming.diagnosisLines.enumerated())
    }
    var body: some View {
        if origins.contains(gaming.diagnosisOrigin),
           !gaming.diagnosisLines.isEmpty || !gaming.radioLines.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                MessiSectionHeader(title: "تشخيص مرتبط بإشارة الراوتر",
                                   icon: "antenna.radiowaves.left.and.right",
                                   tint: MessiDesign.violet)
                ForEach(radioLineRows, id: \.offset) { row in
                    let line: String = row.element
                    Text(line).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        // Direction follows the content, like
                        // DetailRow: the Arabic no-signal line must
                        // not be forced LTR, technical lines stay LTR.
                        .environment(\.layoutDirection,
                                     line.unicodeScalars.contains {
                                         (0x0600...0x06FF).contains($0.value)
                                     } ? .rightToLeft : .leftToRight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(line.replacingOccurrences(
                            of: " dBm", with: " ديسيبل ميلي واط"))
                }
                ForEach(diagnosisLineRows, id: \.offset) { row in
                    Text("• " + row.element).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.accessibilityElement(children:.contain)
            .accessibilityIdentifier("gaming-diagnosis-\(suffix)")
        }
    }
}

private struct GamingDiscoverySection: View {
    @ObservedObject var store: RouterStore
    @ObservedObject var gaming: GamingStore
    let suffix: String
    let showLockReason: Bool = true
    let onSelect: (DiscoveryResult) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    private var discoveryRows: [(offset: Int, element: DiscoveryResult)] {
        Array(gaming.discoveryResults.enumerated())
    }
    @ViewBuilder private var discoveryControls: some View {
            if gaming.activity == .discovery {
                ProgressView().accessibilityLabel("جارٍ اكتشاف سيرفرات الألعاب")
                Text(gaming.discoveryProgress).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("gaming-discovery-progress-\(suffix)")
                if !gaming.discoveryLiveTitle.isEmpty {
                    GamingLivePing(samples: gaming.discoveryLiveSamples,
                                   total: GamingCatalog.discoverySampleCount,
                                   identifier: "gaming-discovery-live-\(suffix)")
                }
                Button("إيقاف الاكتشاف", role: .destructive) { gaming.stop() }
                    .buttonStyle(.bordered).controlSize(.large).frame(minHeight: 44)
                    .accessibilityIdentifier("gaming-discovery-stop-\(suffix)")
            } else {
                Button("اكتشاف سيرفرات الألعاب") { gaming.runDiscovery() }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .buttonStyle(ApplyBandStyle(tint: MessiDesign.accent))
                    .disabled(!store.ready || store.probing || gaming.busy)
                    .accessibilityHint(gamingLockReason(store: store, gaming: gaming)
                        .map { "غير متاح الآن: " + $0 } ?? "")
                    .accessibilityIdentifier("gaming-discovery-start-\(suffix)")
                if showLockReason {
                    GamingLockReason(store: store, gaming: gaming,
                                     suffix: "discovery-\(suffix)")
                }
            }
    }
    private var discoveryPartialText: String {
        let count: String = ArabicCount.destinations(
            done: gaming.discoveryDoneCount,
            total: gaming.discoveryTotalCount)
        return "نتائج جزئية: لم يكتمل الاكتشاف (\(count))، فلا شارة «الأفضل» ولا ترتيب نهائي."
    }
    @ViewBuilder private var discoveryResults: some View {
            if gaming.discoveryPartial, !gaming.discoveryResults.isEmpty {
                Label(discoveryPartialText,
                      systemImage: "exclamationmark.triangle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(MessiDesign.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("gaming-discovery-partial-\(suffix)")
            }
            ForEach(discoveryRows, id: \.element.id) { entry in
                Button { onSelect(entry.element) } label: {
                    discoveryRow(entry.offset, entry.element)
                }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(
                        "gaming-discovery-row-\(suffix)-\(entry.element.id)")
                    .accessibilityLabel(
                        discoverySpokenLabel(entry.offset, entry.element))
                    .accessibilityHint("يفتح هذه اللعبة في قسم بنق الألعاب")
            }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            MessiSectionHeader(title: "اكتشاف سيرفرات الألعاب",
                               icon: "magnifyingglass", tint: MessiDesign.accent)
            Text("يفحص الوجهات الموثقة للألعاب العشر (\(GamingCatalog.discoverySampleCount) عينات لكل وجهة) ويرتّبها بفقد الحزم ثم الوسيط ثم التذبذب. تقدير المنطقة لا يدخل الترتيب، ومن لا وجهة موثوقة له يظهر صراحة.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            discoveryControls
            discoveryResults
            GamingDiagnosisCard(gaming: gaming, origins: [.discovery],
                                suffix: "discovery-\(suffix)")
        }
    }

    /// Concise spoken label for the long discovery card: name,
    /// destination type, and median only; the visible card and
    /// its full statistics are unchanged.
    private func discoverySpokenLabel(_ index: Int, _ row: DiscoveryResult) -> String {
        var parts: [String] = [row.targetTitle, row.kindLabel]
        if gaming.discoveryBestID == row.id { parts.append("الأفضل في هذا الاكتشاف") }
        if row.measured {
            parts.append(row.summary.median.map {
                "الوسيط " + messiBidiIsolate(gamingNumber($0)) + " مللي ثانية"
            } ?? "لا ردود")
        } else {
            parts.append("غير قابل للقياس")
        }
        return parts.joined(separator: "، ")
    }

    private func discoveryRow(_ index: Int, _ row: DiscoveryResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    rowHead(index, row, horizontal: false)
                }
            } else {
                HStack(spacing: 8) { rowHead(index, row, horizontal: true) }
            }
            Text(messiBidiIsolate(row.kindLabel)).font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if row.measured {
                Text(discoveryStatsText(row))
                    .font(.caption2.monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !row.note.isEmpty {
                Text(row.note).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.gamingTile(tint: MessiDesign.accent,
                     selected: gaming.discoveryBestID == row.id)
    }

    // Typed String helpers, not chained expressions inside Text:
    // build #52 failed type-checking that pattern in Dashboard.
    private func discoveryStatsText(_ row: DiscoveryResult) -> String {
        let s = row.summary
        return "الوسيط \(gamingNumber(s.median)) · المتوسط \(gamingNumber(s.average)) · الأدنى \(gamingNumber(s.minimum)) · الأعلى \(gamingNumber(s.maximum)) · التذبذب \(gamingNumber(s.jitter)) مللي ثانية · فقد الحزم \(gamingNumber(s.packetLossPercent))% · الاستقرار \(gamingNumber(s.stabilityPercent))% · بلا رد \(s.timeoutCount)/\(s.sent)"
    }

    @ViewBuilder private func rowHead(_ index: Int, _ row: DiscoveryResult,
                                      horizontal: Bool) -> some View {
        HStack(spacing: 8) {
            Text(row.measured ? "\(index + 1)." : "—")
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(MessiDesign.accent)
            Text(messiBidiIsolate(row.targetTitle)).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        if gaming.discoveryBestID == row.id {
            MessiStatusPill(text: "الأفضل في هذا الاكتشاف", tint: MessiDesign.accent)
        }
        if horizontal { Spacer(minLength: 0) }
        MessiStatusPill(text: messiBidiIsolate(row.methodLabel), tint: MessiDesign.blue)
    }
}

struct GamingPingView: View {
    @ObservedObject var store: RouterStore
    @ObservedObject var gaming: GamingStore
    @Binding var game: GamingGame
    @Binding var targetID: String?
    @Binding var method: ProbeKind
    @Binding var label: String
    @Binding var selectedRecordID: String?
    let onSelectDiscovery: (DiscoveryResult) -> Void
    @State private var showClear = false

    private var targets: [GamingTarget] {
        let relays = (gaming.relays[game] ?? []).map { $0.target(game: game) }
        return relays + GamingCatalog.targets(for: game)
    }
    private var target: GamingTarget? {
        targets.first { $0.id == targetID } ?? targets.first
    }
    private var canMeasure: Bool {
        store.ready && !store.probing && !gaming.busy
            && target?.methods.contains(method) == true
    }
    private func fetchRelaysIfNeeded() {
        if game.steamAppID != nil, gaming.relays[game] == nil,
           store.ready, !store.probing, !gaming.busy {
            gaming.fetchRelays(for: game)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            gameSection
            targetSection
            measureSection
            resultSection
            GamingMessageView(gaming: gaming, origins: [.ping, .discovery],
                              suffix: "ping")
            GamingDiagnosisCard(gaming: gaming, origins: [.ping], suffix: "ping")
            GamingDiscoverySection(store: store, gaming: gaming, suffix: "ping",
                                   onSelect: onSelectDiscovery)
            history
        }.glowCard(tint: MessiDesign.accent)
            .onAppear {
                if let target, !target.methods.contains(method) {
                    method = target.methods[0]
                }
                fetchRelaysIfNeeded()
            }
            .onChange(of: store.ready) { _ in fetchRelaysIfNeeded() }
            .onChange(of: target?.id) { _ in
                // Relays arriving after a fetch change the target
                // without changing targetID; the method must follow.
                if let target, !target.methods.contains(method) {
                    method = target.methods[0]
                }
            }
            .confirmationDialog("مسح الاختبارات المحفوظة؟", isPresented: $showClear) {
                Button("مسح", role: .destructive) {
                    store.clearGames(); selectedRecordID = nil
                }
                Button("إلغاء", role: .cancel) {}
            }
    }

    // Sections are computed ViewBuilders inside the same VStack:
    // same elements, order and spacing, smaller expressions for
    // the type checker (build #52 pattern).
    @ViewBuilder private var gameSection: some View {
            Text("قياس فعلي من جهازك عبر Wi-Fi الراوتر: \(GamingCatalog.sampleCount) عينة لكل اختبار، ونوع الوجهة موضح دائمًا فلا يُعرض التقدير كسيرفر لعبة.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("اللعبة", selection: $game) {
                ForEach(GamingGame.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.menu).frame(minHeight: 44)
                .accessibilityIdentifier("gaming-game-picker")
                .onChange(of: game) { _ in
                    // A selection arriving from Servers/Discovery for
                    // this same game must survive: only reset when
                    // the chosen target does not belong to the game.
                    if let targetID, let chosen = targets.first(where: { $0.id == targetID }) {
                        if !chosen.methods.contains(method) {
                            method = chosen.methods[0]
                        }
                    } else {
                        targetID = nil
                        if let first = targets.first { method = first.methods[0] }
                    }
                    fetchRelaysIfNeeded()
                }
            Text(game.evidenceNote).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if game.steamAppID != nil { relayControls }
    }

    @ViewBuilder private var targetSection: some View {
            if let target {
                Picker("الوجهة", selection: Binding(
                    get: { target.id }, set: { targetID = $0 })) {
                    ForEach(targets) { Text($0.title).tag($0.id) }
                }.pickerStyle(.menu).frame(minHeight: 44)
                    .accessibilityIdentifier("gaming-target-picker")
                    .onChange(of: targetID) { _ in
                        if !target.methods.contains(method) {
                            method = target.methods[0]
                        }
                    }
                targetBadge(target)
                methodControl(target)
                Text(method.explanation).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label("لا عناوين وسيط مجلوبة بعد لهذه اللعبة. اجلبها حيًا أولًا؛ لا يُعرض تقدير منطقة بدلًا منها.",
                      systemImage: "server.rack")
                    .font(.caption).foregroundStyle(MessiDesign.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("gaming-no-relays")
            }
    }

    private var measureHint: String {
        if let reason = gamingLockReason(store: store, gaming: gaming) {
            return "غير متاح الآن: " + reason
        }
        if target == nil {
            return "غير متاح: زر القياس مقفل حتى تُجلب عناوين الوسيط حيًا"
        }
        return ""
    }
    @ViewBuilder private var measureSection: some View {
            TextField("وصف التجربة، مثل: قرب النافذة", text: $label)
                .textFieldStyle(.roundedBorder).disabled(gaming.busy)
                .frame(minHeight: 44)
                .accessibilityHint(gaming.busy
                    ? gaming.activity.label + "؛ وصف التجربة مقفل حتى ينتهي" : "")
                .accessibilityIdentifier("gaming-label")
                .onChange(of: label) { [old = label] new in
                    if new.count > 40 { label = old }
                }
            if label.count >= 40 {
                Text("بلغت الحد الأقصى لوصف التجربة (40 حرفًا).")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if gaming.activity == .ping, gaming.resultOrigin == .ping {
                ProgressView(value: Double(gaming.samples.count),
                             total: Double(GamingCatalog.sampleCount))
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel("تقدم قياس البنق")
                GamingLivePing(samples: gaming.samples,
                               total: GamingCatalog.sampleCount,
                               identifier: "gaming-live-ping")
                Button("إيقاف الاختبار", role: .destructive) { gaming.stop() }
                    .buttonStyle(.bordered).controlSize(.large).frame(minHeight: 44)
                    .accessibilityIdentifier("gaming-stop")
            } else {
                Button("بدء القياس (\(GamingCatalog.sampleCount) عينة)") {
                    guard let target else { return }
                    selectedRecordID = nil
                    gaming.runPing(target: target, method: method,
                                   label: label, origin: .ping)
                }.font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .buttonStyle(ApplyBandStyle(tint: MessiDesign.accent))
                    .disabled(!canMeasure)
                    .accessibilityHint(measureHint)
                    .accessibilityIdentifier("gaming-start")
                if target == nil {
                    Text("زر القياس مقفل حتى تُجلب عناوين الوسيط حيًا.")
                        .font(.caption).foregroundStyle(MessiDesign.warning)
                }
                GamingLockReason(store: store, gaming: gaming, suffix: "ping")
            }
    }

    @ViewBuilder private var resultSection: some View {
            if gaming.resultOrigin == .ping, !gaming.samples.isEmpty,
               let measured = gaming.resultTarget {
                Text(gamingResultTitle(measured, gaming.resultMethod))
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                GamingStatsGrid(summary: gaming.summary,
                                identifier: "gaming-stats-ping")
                Text(stabilityText)
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                GamingSamplesChart(samples: gaming.samples,
                                   identifier: "gaming-chart-ping")
                if !gaming.dnsNote.isEmpty {
                    Text(dnsText)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("gaming-dns-resolution")
                }
            }
    }

    private var stabilityText: String {
        ProbeSummary.stabilityDefinition
            + " مهلة كل عينة بهذه الطريقة " + ArabicCount.seconds(gaming.resultMethod.timeoutSeconds) + "."
    }
    private var dnsText: String {
        guard let ms = gaming.dnsResolutionMS else { return gaming.dnsNote }
        return "زمن حل الأسماء: \(gamingNumber(ms)) مللي ثانية — " + gaming.dnsNote
    }

    private var relayControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("تحديث عناوين الوسيط حيًا") { gaming.fetchRelays(for: game) }
                .buttonStyle(.bordered).frame(minHeight: 44)
                .disabled(gaming.busy || store.probing || !store.ready)
                .accessibilityHint(gaming.busy || store.probing || !store.ready
                    ? "غير متاح الآن: " + relayLockText : "")
                .accessibilityIdentifier("gaming-fetch-relays")
            if gaming.busy || store.probing || !store.ready {
                Text(relayLockText)
                    .font(.caption).foregroundStyle(MessiDesign.warning)
            }
            if !gaming.relayMessage.isEmpty {
                Text(gaming.relayMessage).font(.caption)
                    .foregroundStyle(relayTint)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("gaming-relay-message")
            }
        }.announceChanges(of: gaming.relayMessage)
    }
    private var relayLockText: String {
        if gaming.busy { return gaming.activity.label + "؛ انتظر انتهاءه." }
        if store.probing { return "قياس آخر جارٍ الآن؛ انتظر انتهاءه." }
        return "يلزم اتصال مؤكد بالراوتر وقراءة حديثة قبل جلب عناوين الوسيط."
    }
    private var relayTint: Color {
        switch gaming.relayMessageKind {
        case .success: return MessiDesign.accent
        case .info: return MessiDesign.blue
        case .warning: return MessiDesign.warning
        }
    }

    @ViewBuilder private func methodControl(_ target: GamingTarget) -> some View {
        if target.methods.count > 1 {
            Picker("نوع القياس", selection: $method) {
                ForEach(target.methods, id: \.self) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented).controlSize(.large).frame(minHeight: 44)
                .accessibilityIdentifier("gaming-method-picker")
        } else {
            // One possible method is a fact, not a choice.
            HStack(spacing: 8) {
                Text("نوع القياس").font(.subheadline).foregroundStyle(.secondary)
                MessiStatusPill(text: messiBidiIsolate(target.methods[0].label), tint: MessiDesign.blue)
                Spacer(minLength: 0)
            }.frame(minHeight: 44)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("gaming-method-single")
        }
    }

    private func targetBadge(_ target: GamingTarget) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            MessiStatusPill(text: messiBidiIsolate(target.kind.label),
                            tint: target.kind.isEstimate
                                ? MessiDesign.warning : MessiDesign.accent)
            Text(target.endpointDescription(method: method)).font(.caption.monospacedDigit())
                .environment(\.layoutDirection, .leftToRight)
                .textSelection(.enabled)
            if let city = target.city {
                Text("المدينة: \(city.title) — \(city.country)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let region = target.region {
                Text("المنطقة: " + messiBidiIsolate(region)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let type = target.serverTypeLabel {
                Text("نوع الوجهة: " + messiBidiIsolate(type)).font(.caption2).foregroundStyle(.secondary)
            }
            if let source = target.sourceName {
                Text(sourceText(target, source))
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let url = target.sourceURL {
                Text(url).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityLabel("رابط المصدر: " + url)
            }
        }
    }

    private func sourceText(_ target: GamingTarget, _ source: String) -> String {
        let verified: String = target.verifiedAt.map { " · تحقق " + messiBidiIsolate($0) } ?? ""
        return "المصدر: " + messiBidiIsolate(source) + verified
    }

    private var currentRecord: GameRecord? {
        store.gameRecords.first { $0.id.uuidString == selectedRecordID }
            ?? store.gameRecords.first
    }
    private func rankedRecords(_ current: GameRecord) -> [GameRecord] {
        Array(current.ranked(store.gameRecords).prefix(5))
    }

    @ViewBuilder private func historyRanked(_ current: GameRecord) -> some View {
                let ranked: [GameRecord] = rankedRecords(current)
                if ranked.count > 1 {
                    Text("الأفضل بين قياسات اللعبة والوجهة والطريقة والعدد وسياق الإشارة أنفسهم:")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(ranked) { row in
                        HStack(spacing: 8) {
                            Text(recordName(row)).font(.caption.weight(.semibold))
                                .foregroundStyle(MessiDesign.accent)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Text("الوسيط \(gamingNumber(row.summary.median)) مللي ثانية · فقد الحزم \(gamingNumber(row.summary.packetLossPercent))%")
                                .font(.caption.monospacedDigit())
                                .fixedSize(horizontal: false, vertical: true)
                        }.frame(minHeight: 44)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("gaming-history-ranked-\(row.id.uuidString)")
                    }
                } else {
                    Text("لا قياسات متماثلة كافية للمقارنة بعد؛ المقارنة لا تخلط ألعابًا أو وجهات أو طرقًا مختلفة.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
    }
    @ViewBuilder private func historyDisclosure(_ current: GameRecord) -> some View {
                DisclosureGroup("كل الاختبارات المحفوظة (\(store.gameRecords.count))") {
                    ForEach(store.gameRecords) { row in
                        Button { selectedRecordID = row.id.uuidString } label: {
                            HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(recordName(row)).font(.caption.weight(.semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(recordTitle(row)).font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(historyStatsText(row))
                                    .font(.caption2.monospacedDigit())
                                    .fixedSize(horizontal: false, vertical: true)
                            }.frame(maxWidth: .infinity, minHeight: 44,
                                    alignment: .leading)
                            if row.id == current.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(MessiDesign.accent)
                                    .accessibilityHidden(true)
                            }
                            }.padding(.horizontal, 8).padding(.vertical, 4)
                            .background(row.id == current.id
                                        ? MessiDesign.accent.opacity(0.12)
                                        : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain)
                            .accessibilityLabel(historySpokenLabel(row))
                            .accessibilityIdentifier("gaming-history-\(row.id.uuidString)")
                            .accessibilityAddTraits(row.id == current.id ? .isSelected : [])
                        Divider()
                    }
                    Button("حذف نتائج الجهاز", role: .destructive) {
                        showClear = true
                    }.frame(minHeight: 44).disabled(gaming.busy || store.probing)
                        .accessibilityHint(gaming.busy || store.probing
                            ? "غير متاح الآن: " + historyDeleteLockText : "")
                        .accessibilityIdentifier("gaming-history-delete")
                    if gaming.busy || store.probing {
                        Text(historyDeleteLockText)
                            .font(.caption).foregroundStyle(MessiDesign.warning)
                    }
                }.frame(minHeight:44).font(.subheadline).accessibilityIdentifier("gaming-history-disclosure")
    }
    private var history: some View {
        Group {
            if let current = currentRecord {
                Divider()
                MessiSectionHeader(title: "السجل والمقارنة", icon: "chart.bar",
                                   tint: MessiDesign.blue)
                Text(recordTitle(current)).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if current.samples.isEmpty {
                    Text("سجل قديم بلا عينات محفوظة؛ لا إحصاءات له ولا يدخل المقارنة.")
                        .font(.caption).foregroundStyle(MessiDesign.warning)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    GamingStatsGrid(summary: current.summary,
                                    identifier: "gaming-stats-history")
                }
                GamingSamplesChart(samples: current.samples,
                                   identifier: "gaming-chart-history")
                historyRanked(current)
                historyDisclosure(current)
            }
        }.announceChanges(of: historyAnnouncement)
    }
    /// Spoken when a saved record is picked: its detail renders
    /// above the list, so VoiceOver would otherwise never hear it.
    private var historyAnnouncement: String {
        guard selectedRecordID != nil, let current = currentRecord else { return "" }
        return "تفاصيل السجل المختار: " + recordTitle(current)
            + "، " + historyStatsText(current)
    }

    private var historyDeleteLockText: String {
        let head: String = gaming.busy ? gaming.activity.label
            : "قياس آخر جارٍ الآن"
        return head + "؛ الحذف مقفل حتى ينتهي."
    }
    private func historyStatsText(_ row: GameRecord) -> String {
        let s = row.summary
        return "الوسيط \(gamingNumber(s.median)) · المتوسط \(gamingNumber(s.average)) · المئوي 95 \(gamingNumber(s.p95)) · التذبذب \(gamingNumber(s.jitter)) مللي ثانية · فقد الحزم \(gamingNumber(s.packetLossPercent))%"
    }
    private func recordName(_ record: GameRecord) -> String {
        messiBidiIsolate(record.label.isEmpty
            ? (record.serverTitle ?? record.kind.label) : record.label)
            + " · " + messiBidiIsolate(
                record.date.formatted(date: .abbreviated, time: .shortened))
    }
    private func recordTitle(_ record: GameRecord) -> String {
        var parts = [record.gameTitle, record.serverTitle,
                     record.kind.label, record.target,
                     ArabicCount.samples(record.samples.count)].compactMap { $0 }
        if let kind = record.targetKind { parts.append(kind.label) }
        if let city = record.cityTitle { parts.append(city) }
        return parts.map(messiBidiIsolate).joined(separator: " · ")
    }
    /// Concise spoken label for the long history card: name,
    /// destination type, and median only; visible card unchanged.
    private func historySpokenLabel(_ record: GameRecord) -> String {
        let name: String = record.label.isEmpty
            ? (record.serverTitle ?? record.gameTitle ?? record.kind.label)
            : record.label
        let median: String = record.summary.median.map {
            "الوسيط " + messiBidiIsolate(gamingNumber($0)) + " مللي ثانية"
        } ?? "لا ردود"
        return [name, record.targetKind?.label ?? record.kind.label, median]
            .joined(separator: "، ")
    }
}

struct GamingServersView: View {
    @ObservedObject var store: RouterStore
    @ObservedObject var gaming: GamingStore
    @Binding var method: ProbeKind
    let onSelectEntry: (GameServerEntry) -> Void
    let onSelectDiscovery: (DiscoveryResult) -> Void
    @State private var selectedCity: GamingCity?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            nearestSection
            citiesSection
            entriesSection
            GamingDiscoverySection(store: store, gaming: gaming, suffix: "servers",
                                   onSelect: onSelectDiscovery)
            GamingMessageView(gaming: gaming, origins: [.discovery],
                              suffix: "servers-discovery")
        }.glowCard(tint: MessiDesign.nr)
            .onAppear { fetchCS2IfNeeded() }
            .onChange(of: store.ready) { _ in fetchCS2IfNeeded() }
    }

    @ViewBuilder private var nearestSection: some View {
            Text("لا توجد خوادم سرعة عامة يمكن دمجها قانونيًا في هذه المدن، ونقاط Cloudflare تجيب من الأقرب إليك فقط فلا يمكن استهداف مدينة منفردة. اضغط أي مدينة أو وجهة لعرض تفاصيلها.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            MessiSectionHeader(title: "قياس أقرب نقطة", icon: "waveform.path.ecg",
                               tint: MessiDesign.blue)
            Picker("نوع القياس", selection: $method) {
                ForEach(GamingCatalog.cloudflareNearest.methods, id: \.self) {
                    Text($0.label).tag($0)
                }
            }.pickerStyle(.segmented).controlSize(.large).frame(minHeight: 44)
                .accessibilityIdentifier("servers-method-picker")
            Text(endpointText)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            measureButton(target: GamingCatalog.cloudflareNearest,
                          title: "قياس أقرب نقطة Cloudflare")
            ForEach(GamingCatalog.dnsResolvers) { resolver in
                measureButton(target: resolver,
                              title: "قياس \(resolver.title) (أسماء عبر UDP)")
            }
            // Feedback sits directly under the buttons that produce
            // it, never below the city and destination lists.
            feedback
    }

    @ViewBuilder private var citiesSection: some View {
        Group {
            Divider()
            MessiSectionHeader(title: "المدن ونقاط Cloudflare", icon: "mappin.and.ellipse",
                               tint: MessiDesign.nr)
            ForEach(GamingCity.allCases) { city in
                Button { selectedCity = city } label: { cityRow(city) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("servers-city-" + city.rawValue)
                    .accessibilityLabel(citySpokenLabel(city))
                    .accessibilityAddTraits(selectedCity == city ? .isSelected : [])
                    .accessibilityHint("يعرض تفاصيل نقطة هذه المدينة")
            }
            if let city = selectedCity { cityDetail(city) }
        }.announceChanges(of: selectedCity.map { cityDetailText($0) } ?? "")
    }

    @ViewBuilder private var entriesSection: some View {
            Divider()
            MessiSectionHeader(title: "وجهات ألعاب موثقة", icon: "gamecontroller",
                               tint: MessiDesign.accent)
            Text("من قاعدة الوجهات الموثقة (تحقق \(GamingCatalog.verifiedAt)). اضغط أي وجهة لفتحها في قسم بنق الألعاب.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(GamingCatalog.entries) { entry in
                Button { onSelectEntry(entry) } label: { entryRow(entry) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("servers-entry-" + entry.id)
                    .accessibilityLabel(entrySpokenLabel(entry))
                    .accessibilityHint("يفتح هذه اللعبة في قسم بنق الألعاب")
            }
    }

    private var endpointText: String {
        method.explanation + " الوجهة: "
            + messiBidiIsolate(
                GamingCatalog.cloudflareNearest.endpointDescription(method: method))
    }

    private func fetchCS2IfNeeded() {
        if gaming.relays[.cs2] == nil, store.ready,
           !store.probing, !gaming.busy {
            gaming.fetchRelays(for: .cs2)
        }
    }

    @ViewBuilder private var feedback: some View {
        if gaming.activity == .ping, gaming.resultOrigin == .servers {
            ProgressView(value: Double(gaming.samples.count),
                         total: Double(GamingCatalog.sampleCount))
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityLabel("تقدم قياس الخادم")
            GamingLivePing(samples: gaming.samples,
                           total: GamingCatalog.sampleCount,
                           identifier: "servers-live-ping")
            Button("إيقاف الاختبار", role: .destructive) { gaming.stop() }
                .buttonStyle(.bordered).frame(minHeight: 44)
                .accessibilityIdentifier("servers-stop")
        }
        GamingLockReason(store: store, gaming: gaming, suffix: "servers")
        if gaming.resultOrigin == .servers, !gaming.samples.isEmpty,
           let measured = gaming.resultTarget {
            Text(gamingResultTitle(measured, gaming.resultMethod))
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            GamingStatsGrid(summary: gaming.summary,
                            identifier: "gaming-stats-servers")
            GamingSamplesChart(samples: gaming.samples,
                               identifier: "gaming-chart-servers")
        }
        GamingMessageView(gaming: gaming, origins: [.servers], suffix: "servers")
        GamingDiagnosisCard(gaming: gaming, origins: [.servers], suffix: "servers")
    }

    /// Concise spoken labels for the long city/destination
    /// cards: name and type only (no median exists before a
    /// measurement); the visible cards are unchanged.
    private func citySpokenLabel(_ city: GamingCity) -> String {
        let point: String = city.cloudflarePoP.map {
            "نقطة Cloudflare " + $0
        } ?? "لا نقطة Cloudflare"
        return "\(city.title)، \(city.country)، \(point)"
    }
    private func entrySpokenLabel(_ entry: GameServerEntry) -> String {
        let game: String = entry.gameValue?.title ?? entry.game
        let badge: String = entryBadge(entry)
        return "\(game)، \(entry.serverTypeLabel)، \(badge)"
    }

    private func cityPopText(_ city: GamingCity) -> String {
        let brand: String = messiBidiIsolate("Cloudflare")
        guard let pop = city.cloudflarePoP else {
            return "لا نقطة \(brand) في أبوظبي؛ الأقرب غالبًا دبي، ولا يُدّعى قياس أبوظبي"
        }
        let point: String = messiBidiIsolate(pop)
        return "توجد نقطة \(brand) (\(point))، وتُقاس فقط إن كانت الأقرب إليك"
    }
    private func cityRow(_ city: GamingCity) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(city.title) — \(city.country)")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(cityPopText(city))
                    .font(.caption)
                    .foregroundStyle(city.cloudflarePoP == nil
                        ? MessiDesign.warning : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            MessiStatusPill(text: city.cloudflarePoP ?? "لا نقطة",
                            tint: city.cloudflarePoP == nil
                                ? MessiDesign.warning : MessiDesign.nr)
        }.gamingTile(tint: MessiDesign.nr, selected: selectedCity == city)
    }

    private func cityDetail(_ city: GamingCity) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(cityDetailText(city))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            measureButton(target: GamingCatalog.cloudflareNearest,
                          title: "قياس أقرب نقطة إليّ الآن",
                          identifier: "servers-measure-nearest-city")
            GamingLockReason(store: store, gaming: gaming,
                             suffix: "servers-city")
        }.gamingTile(tint: MessiDesign.blue, selected: true)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("servers-city-detail")
    }

    private func cityDetailText(_ city: GamingCity) -> String {
        let brand: String = messiBidiIsolate("Cloudflare")
        guard let pop = city.cloudflarePoP else {
            return "\(city.title): لا نقطة \(brand) فيها، فأي قياس يذهب لأقرب نقطة أخرى ولا يمثل \(city.title)."
        }
        let point: String = messiBidiIsolate(pop)
        return "\(city.title): توجد نقطة \(brand) (\(point))، لكن القياس يذهب دائمًا لأقرب نقطة إليك فعليًا وقد لا تكون \(city.title)."
    }

    private func entryRow(_ entry: GameServerEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    entryHead(entry, horizontal: false)
                }
            } else {
                HStack(spacing: 8) { entryHead(entry, horizontal: true) }
            }
            Text(entrySubtitle(entry))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let host = entry.host {
                Text(host).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            Text(entrySourceText(entry))
                .font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !entry.note.isEmpty {
                Text(entry.note).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.gamingTile(tint: MessiDesign.accent)
    }

    private func entrySourceText(_ entry: GameServerEntry) -> String {
        let source: String = messiBidiIsolate(entry.source)
        let verified: String = messiBidiIsolate(entry.verifiedAt)
        return "المصدر: \(source) · تحقق \(verified)"
    }
    private func entrySubtitle(_ entry: GameServerEntry) -> String {
        // Never repeat a place the region already names
        // («الشرق الأوسط — مومباي — مومباي»).
        let city: String = entry.city.flatMap {
            entry.region.contains($0) ? nil : " — \($0)"
        } ?? ""
        let proto: String = entry.protocolName.map { " · \($0)" } ?? ""
        let port: String = entry.port.map { ":\($0)" } ?? ""
        let region: String = messiBidiIsolate(entry.region)
        let type: String = messiBidiIsolate(entry.serverTypeLabel)
        let endpoint: String = messiBidiIsolate(proto + port)
        return "\(region)\(city) · \(type)\(endpoint)"
    }

    @ViewBuilder private func entryHead(_ entry: GameServerEntry,
                                        horizontal: Bool) -> some View {
        Text(messiBidiIsolate(entry.gameValue?.title ?? entry.game))
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
        if horizontal { Spacer(minLength: 0) }
        MessiStatusPill(text: entryBadge(entry),
                        tint: entry.measurable
                            ? MessiDesign.accent : MessiDesign.warning)
    }

    /// «Live» is claimed only after addresses were actually
    /// fetched; before that the badge says how they arrive.
    private func entryBadge(_ entry: GameServerEntry) -> String {
        guard entry.measurable else { return "تقدير منطقة فقط" }
        if entry.availability == "live" {
            if let game = entry.gameValue,
               let relays = gaming.relays[game], !relays.isEmpty {
                return "عناوين مجلوبة: \(relays.count)"
            }
            return "يُجلب حيًا عند الطلب"
        }
        return "قابل للقياس"
    }

    private func measureButton(target: GamingTarget, title: String,
                               identifier: String? = nil) -> some View {
        Button(title) {
            gaming.runPing(target: target,
                           method: target.methods.contains(method)
                               ? method : target.methods[0],
                           label: target.title, origin: .servers)
        }.buttonStyle(.bordered).controlSize(.large)
            .frame(maxWidth: .infinity, minHeight: 48)
            .disabled(!store.ready || store.probing || gaming.busy)
            .accessibilityHint(gamingLockReason(store: store, gaming: gaming)
                .map { "غير متاح الآن: " + $0 } ?? "")
            .accessibilityIdentifier(identifier ?? "servers-measure-\(target.id)")
    }
}

struct GamingSpeedtestView: View {
    @ObservedObject var store: RouterStore
    @ObservedObject var gaming: GamingStore
    @State private var confirmData = false
    @State private var showClear = false
    @Environment(\.dynamicTypeSize) private var typeSize

    @ViewBuilder private var speedIntro: some View {
            MessiStatusPill(text: "المصدر: " + messiBidiIsolate(CloudflareSpeed.sourceLabel),
                            tint: MessiDesign.orange)
            Text(CloudflareSpeed.disclaimer).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("يستهلك الاختبار حتى \(CloudflareSpeed.maximumBytes / 1_000_000) ميغابايت تقريبًا من بياناتك، ويعمل عبر Wi-Fi الراوتر فقط، ولا يعمل مع قياس آخر في الوقت نفسه.")
                .font(.caption).foregroundStyle(MessiDesign.warning)
                .fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private var speedControls: some View {
            if gaming.activity == .speedtest {
                ProgressView(value: gaming.speedProgress)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel("تقدم قياس السرعة")
                Text(gaming.speedPhase).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("speedtest-phase")
                Button("إيقاف الاختبار", role: .destructive) { gaming.stop() }
                    .buttonStyle(.bordered).controlSize(.large).frame(minHeight: 44)
                    .accessibilityIdentifier("speedtest-stop")
            } else {
                Button("بدء قياس السرعة") { confirmData = true }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .buttonStyle(ApplyBandStyle(tint: MessiDesign.orange))
                    .disabled(!store.ready || store.probing || gaming.busy)
                    .accessibilityHint(gamingLockReason(store: store, gaming: gaming)
                        .map { "غير متاح الآن: " + $0 } ?? "")
                    .accessibilityIdentifier("speedtest-start")
                GamingLockReason(store: store, gaming: gaming, suffix: "speed")
            }
    }
    @ViewBuilder private var speedRecordsSection: some View {
            if !gaming.speedRecords.isEmpty {
                Divider()
                MessiSectionHeader(title: "سجل السرعة", icon: "chart.bar",
                                   tint: MessiDesign.blue)
                if gaming.speedRecords.count > 1 {
                    speedChart
                }
                ForEach(gaming.speedRecords) { record in
                    speedRow(record)
                    Divider()
                }
                Button("حذف سجل السرعة", role: .destructive) { showClear = true }
                    .frame(minHeight: 44).disabled(gaming.busy)
                    .accessibilityHint(gaming.busy
                        ? "غير متاح الآن: " + gaming.activity.label + "؛ الحذف مقفل حتى ينتهي" : "")
                    .accessibilityIdentifier("speedtest-clear")
                if gaming.busy {
                    Text(gaming.activity.label + "؛ الحذف مقفل حتى ينتهي.")
                        .font(.caption).foregroundStyle(MessiDesign.warning)
                }
            }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            speedIntro
            speedControls
            if let record = gaming.lastSpeed {
                resultCard(record)
            }
            GamingDiagnosisCard(gaming: gaming, origins: [.speed], suffix: "speed")
            GamingMessageView(gaming: gaming, origins: [.speed], suffix: "speed")
            speedRecordsSection
        }.glowCard(tint: MessiDesign.orange)
            .confirmationDialog("بدء قياس السرعة عبر Cloudflare؟",
                                isPresented: $confirmData) {
                Button("بدء (حتى \(CloudflareSpeed.maximumBytes / 1_000_000) ميغابايت)") {
                    gaming.runSpeedtest()
                }
                Button("إلغاء", role: .cancel) {}
            } message: {
                Text("سيُقاس التحميل والرفع وزمن الاستجابة إلى أقرب نقطة Cloudflare عبر Wi-Fi الراوتر.")
            }
            .confirmationDialog("مسح سجل السرعة؟", isPresented: $showClear) {
                Button("مسح", role: .destructive) { gaming.clearSpeedRecords() }
                Button("إلغاء", role: .cancel) {}
            }
    }

    private var speedChart: some View {
        let records: [(offset: Int, element: SpeedRecord)] =
            Array(gaming.speedRecords.reversed().enumerated())
        // KeyValuePairs literal, not a Dictionary: the Charts
        // scale API takes KeyValuePairs (build #53).
        let scale: KeyValuePairs<String, Color> =
            ["تحميل": MessiDesign.accent, "رفع": MessiDesign.nr]
        return Chart {
            ForEach(records, id: \.element.id) { entry in
                if let down = entry.element.downloadMbps {
                    BarMark(x: .value("الاختبار", entry.offset + 1),
                            y: .value("ميغابت/ثانية", down))
                        .foregroundStyle(by: .value("الاتجاه", "تحميل"))
                        .position(by: .value("الاتجاه", "تحميل"))
                }
                if let up = entry.element.uploadMbps {
                    BarMark(x: .value("الاختبار", entry.offset + 1),
                            y: .value("ميغابت/ثانية", up))
                        .foregroundStyle(by: .value("الاتجاه", "رفع"))
                        .position(by: .value("الاتجاه", "رفع"))
                }
            }
        }.frame(height: 130).chartXAxisLabel("الاختبار").chartYAxisLabel("Mbps")
            .chartForegroundStyleScale(scale)
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityLabel("رسم سجل قياسات السرعة، تحميل ورفع")
            .accessibilityIdentifier("speedtest-chart")
    }

    @ViewBuilder private func speedRowLayout(_ record: SpeedRecord) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 3) {
                speedRowContent(record, horizontal: false)
            }
        } else {
            HStack(spacing: 8) { speedRowContent(record, horizontal: true) }
        }
    }
    private func speedRow(_ record: SpeedRecord) -> some View {
        let date: String = messiBidiIsolate(
            record.date.formatted(date: .abbreviated, time: .shortened))
        let download: String = messiBidiIsolate(gamingNumber(record.downloadMbps))
        let upload: String = messiBidiIsolate(gamingNumber(record.uploadMbps))
        let spoken: String = "قياس سرعة \(date)، تحميل \(download) ميغابت في الثانية، رفع \(upload) ميغابت في الثانية"
        return speedRowLayout(record)
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier("speedtest-record-\(record.id.uuidString)")
    }

    @ViewBuilder private func speedRowContent(_ record: SpeedRecord,
                                              horizontal: Bool) -> some View {
        Text(record.date.formatted(date: .abbreviated, time: .shortened))
            .font(.caption).fixedSize(horizontal: false, vertical: true)
        if horizontal { Spacer(minLength: 0) }
        Text("تحميل \(gamingNumber(record.downloadMbps)) · رفع \(gamingNumber(record.uploadMbps)) Mbps")
            .font(.caption.monospacedDigit())
            .fixedSize(horizontal: false, vertical: true)
    }

    private func resultCard(_ record: SpeedRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            statPair(("download", "التحميل", record.downloadMbps, MessiDesign.accent, "Mbps"),
                     ("upload", "الرفع", record.uploadMbps, MessiDesign.nr, "Mbps"))
            statPair(("idle-latency", "زمن الاستجابة قبل الحمل",
                      record.idleLatencyMS ?? record.latencyMS,
                      MessiDesign.blue, "ms"),
                     ("loaded-latency", "زمن الاستجابة تحت الحمل (" + ArabicCount.samples(record.loadedSampleCount ?? 0) + ")",
                      record.loadedLatencyMS, MessiDesign.orange, "ms"))
            statPair(("idle-jitter", "تذبذب قبل الحمل",
                      record.idleJitterMS ?? record.jitterMS,
                      MessiDesign.violet, "ms"),
                     ("loaded-jitter", "تذبذب تحت الحمل", record.loadedJitterMS,
                      MessiDesign.violet, "ms"))
            if let idle = record.idleLatencyMS ?? record.latencyMS,
               let loaded = record.loadedLatencyMS {
                Text("فرق الحمل: تحت الحمل ناقص قبل الحمل = \(gamingNumber(loaded - idle)) مللي ثانية. قيس تحت الحمل أثناء تنزيل الحمولة الكبيرة فعليًا، وعدد عيناته معروض أعلاه.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("speedtest-bufferbloat")
            }
            Text(coloText(record))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("speedtest-colo")
        }
    }

    private func coloText(_ record: SpeedRecord) -> String {
        let city: String = record.cityTitle ?? "غير معروفة"
        let colo: String = record.colo.map { " (" + messiBidiIsolate($0) + ")" } ?? ""
        let date: String = record.date.formatted(date: .abbreviated,
                                                 time: .shortened)
        let brand: String = messiBidiIsolate("Cloudflare")
        let stamp: String = messiBidiIsolate(date)
        return "نقطة \(brand) الفعلية: \(city)\(colo) · \(stamp)"
    }

    @ViewBuilder private func statPair(
        _ first: (String, String, Double?, Color, String),
        _ second: (String, String, Double?, Color, String)) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                speedStat(first.0, first.1, first.2, first.3, unit: first.4)
                speedStat(second.0, second.1, second.2, second.3, unit: second.4)
            }
        } else {
            HStack(spacing: 8) {
                speedStat(first.0, first.1, first.2, first.3, unit: first.4)
                speedStat(second.0, second.1, second.2, second.3, unit: second.4)
            }
        }
    }

    private func speedStat(_ slug: String, _ title: String, _ value: Double?,
                           _ tint: Color, unit: String) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(gamingNumber(value)).font(.title3.bold().monospacedDigit())
                    .foregroundStyle(tint)
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }.environment(\.layoutDirection, .leftToRight)
            Text(title).font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, minHeight: 64).padding(.horizontal, 4)
            .background(MessiDesign.tile, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(MessiDesign.cardBorder, lineWidth: 1))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title): \(messiBidiIsolate(gamingNumber(value))) \(gamingSpokenUnit(unit))")
            .accessibilityIdentifier("speedtest-stat-" + slug)
    }
}
