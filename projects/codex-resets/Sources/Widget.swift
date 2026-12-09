import SwiftUI
import WidgetKit
import AppIntents

struct RefreshResetsIntent: AppIntent {
    static var title: LocalizedStringResource = "刷新重置公告"
    static var openAppWhenRun: Bool = false
    func perform() async throws -> some IntentResult {
        async let c = ResetClient.load(platform: .codex, force: true)
        async let a = ResetClient.load(platform: .antigravity, force: true)
        _ = await (c, a)
        WidgetCenter.shared.reloadTimelines(ofKind: resetsWidgetKind)
        return .result()
    }
}

struct SwitchResetPlatformIntent: AppIntent {
    static var title: LocalizedStringResource = "切换监测平台"
    static var openAppWhenRun: Bool = false
    func perform() async throws -> some IntentResult {
        let next = ResetPlatform.current().other
        next.save()
        _ = await ResetClient.load(platform: next, force: false)
        WidgetCenter.shared.reloadTimelines(ofKind: resetsWidgetKind)
        return .result()
    }
}

struct ResetEntry: TimelineEntry {
    let date: Date
    let platform: ResetPlatform
    let snapshot: ResetSnapshot
    let otherSnapshot: ResetSnapshot
}

struct ResetProvider: TimelineProvider {
    func placeholder(in context: Context) -> ResetEntry {
        let p = ResetPlatform.current()
        return ResetEntry(date: Date(), platform: p, snapshot: .empty(for: p), otherSnapshot: .empty(for: p.other))
    }

    func getSnapshot(in context: Context, completion: @escaping (ResetEntry) -> Void) {
        let p = ResetPlatform.current()
        if context.isPreview {
            completion(ResetEntry(date: Date(), platform: p, snapshot: .sample(for: p), otherSnapshot: .empty(for: p.other)))
            return
        }
        Task {
            async let primary = ResetClient.load(platform: p)
            async let secondary = ResetClient.load(platform: p.other)
            let (s1, s2) = await (primary, secondary)
            completion(ResetEntry(date: Date(), platform: p, snapshot: s1, otherSnapshot: s2))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ResetEntry>) -> Void) {
        let p = ResetPlatform.current()
        Task {
            async let primary = ResetClient.load(platform: p)
            async let secondary = ResetClient.load(platform: p.other)
            let (snapshot, otherSnapshot) = await (primary, secondary)
            let now = Date()
            let dates = ResetTimelineDates.dates(now: now, snapshot: snapshot, showClock: context.family != .systemSmall)
            let entries = dates.map { ResetEntry(date: $0, platform: p, snapshot: snapshot, otherSnapshot: otherSnapshot) }
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(300))))
        }
    }
}

struct ResetWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: ResetEntry
    private var size: CardSize { family == .systemSmall ? .small : family == .systemLarge ? .large : .medium }

    var body: some View {
        let codex = entry.platform == .codex ? entry.snapshot : entry.otherSnapshot
        let antigravity = entry.platform == .antigravity ? entry.snapshot : entry.otherSnapshot
        let banner = ResetAttention.resolveBanner(
            viewing: entry.platform,
            codex: codex,
            antigravity: antigravity,
            now: entry.date,
            acknowledged: []
        )
        let otherAlert = ResetAttention.platformAlert(for: entry.platform.other, snapshot: entry.otherSnapshot, now: entry.date) != nil

        let switchControl = AnyView(
            Button(intent: SwitchResetPlatformIntent()) {
                HStack(spacing: 3) {
                    Image(systemName: entry.platform.symbolName)
                        .font(.system(size: family == .systemSmall ? 10 : 11, weight: .semibold))
                        .foregroundStyle(entry.platform.accentColor)
                    Text(entry.platform.shortTitle)
                        .font(.system(size: family == .systemSmall ? 11 : 12, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                    if otherAlert {
                        Circle().fill(entry.platform.other.accentColor).frame(width: 5, height: 5)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(entry.platform.accentColor.opacity(0.22), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换监测平台")
        )

        ResetCard(
            snapshot: entry.snapshot,
            size: size,
            now: entry.date,
            refresh: AnyView(
                Button(intent: RefreshResetsIntent()) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold)).frame(width: 17, height: 17)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("刷新重置公告")
            ),
            platform: entry.platform,
            widgetSwitchButton: switchControl,
            otherPlatformHasAlert: otherAlert,
            alertBanner: banner
        )
        .containerBackground(for: .widget) { ResetBackground(platform: entry.platform) }
        .widgetURL(entry.platform.widgetRouteURL)
    }
}

@main
struct CodexResetsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: resetsWidgetKind, provider: ResetProvider()) { ResetWidgetView(entry: $0) }
            .configurationDisplayName("Codex / 反重力重置")
            .description("追踪 Codex 与反重力（Antigravity）官方重置公告、预测窗口与历史记录。")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
            .containerBackgroundRemovable(false)
    }
}
