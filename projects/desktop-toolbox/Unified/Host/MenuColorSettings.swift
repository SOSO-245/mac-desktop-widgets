import SwiftUI
import AppKit
import DeskCore

extension DeskManager {
    func menuSummaries() -> [MenuSummary] {
        prefs.enabled.compactMap { key in
            guard prefs[key].inBar, let card = live[key]?.card else { return nil }
            return MenuSummary.read(key, card: card)
        }
    }
}

@MainActor struct MenuColorSettings: View {
    @ObservedObject var host: DeskManager
    let colors: MenuColors

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("菜单栏预览").font(.headline)
                    Spacer()
                    Button("全部跟随系统") {
                        var next = colors.palette
                        for key in [MenuPalette.icon] + Module.allCases.map(\.rawValue) {
                            next.select(key, MenuPalette.system)
                        }
                        colors.replace(next)
                    }
                    Button("恢复原配色") { colors.replace(MenuPalette()) }
                        .help("恢复图标和七张卡片的默认配色，不更改显示项目")
                }
                MenuPreview(colors: colors, summaries: host.menuSummaries())
                Text("按桌面顺序显示前三张卡片的摘要。API 可多选指标，仍算一张卡片。右键可查看全部。")
                    .foregroundStyle(.secondary).font(.callout)
                VStack(spacing: 0) {
                    HStack {
                        Label("四格图标", systemImage: "square.grid.2x2")
                        Spacer()
                        MenuColorControl(colors: colors, key: nil)
                    }.frame(height: 46)
                    ForEach(host.prefs.order) { key in
                        Divider()
                        HStack(spacing: 12) {
                            Toggle(key.name, isOn: Binding(
                                get: { host.prefs[key].inBar },
                                set: { value in host.edit(key) { $0.inBar = value } }
                            ))
                            .disabled(!host.prefs[key].enabled)
                            .frame(width: 134, alignment: .leading)
                            let summary = host.live[key]?.card.status() ?? "未启用"
                            Text(summary)
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1).help(summary)
                            Spacer(minLength: 0)
                            if key == .api {
                                Button("选择指标…") { host.showOptions(.api) }
                                    .controlSize(.small).fixedSize()
                                    .help("选择菜单栏的 API 指标和显示货币")
                            }
                            MenuColorControl(colors: colors, key: key)
                        }.frame(height: 46)
                    }
                }
                .padding(.horizontal, 14)
                .background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 12))
                StatusColorOptions(colors: colors)
            }
            .padding(.trailing, 8)
            .padding(.bottom, 14)
        }
    }
}

private struct MenuPreview: View {
    @ObservedObject var colors: MenuColors
    let summaries: [MenuSummary]
    var body: some View {
        let line = MenuLine(summaries, palette: colors.palette)
        HStack(spacing: 4) {
            Image(systemName: "square.grid.2x2")
                .foregroundStyle(line.icon.map { Color(nsColor: MenuPalette.ink($0)) } ?? .white)
            line.parts.reduce(Text("")) { text, part in
                text + Text(part.text).foregroundColor(part.color.map { Color(nsColor: MenuPalette.ink($0)) } ?? .white)
            }.fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(Color(red: 0.08, green: 0.17, blue: 0.28), in: RoundedRectangle(cornerRadius: 11))
        .help("深色背景示例。跟随系统时，实际颜色由菜单栏外观决定。")
    }
}

private struct MenuColorControl: View {
    @ObservedObject var colors: MenuColors
    let key: Module?
    private enum Mode { case original, system, custom }
    private var id: String { key?.rawValue ?? MenuPalette.icon }
    private var label: String { key?.name ?? "四格图标" }
    private var mode: Mode {
        guard let n = colors.palette.values[id] else { return .original }
        return n == MenuPalette.system ? .system : .custom
    }
    private var initial: Int {
        if let saved = colors.palette.values[id + ".custom"] { return saved }
        switch key {
        case .codex: return colors.palette.values[MenuPalette.toneKey(.codex,.codex)] ?? 0xFF59A3
        case .api: return 0x59FFC4
        case .calendar: return 0xB296FF
        default: return 0x66FFAD
        }
    }
    var body: some View {
        HStack(spacing: 10) {
            Picker(label + "配色", selection: Binding(get: { mode }, set: { value in
                switch value {
                case .original: colors.set(id, nil)
                case .system: colors.set(id, MenuPalette.system)
                case .custom: if mode != .custom { colors.set(id, initial) }
                }
            })) {
                Text(key == nil ? "随重置摘要" : "原配色").tag(Mode.original)
                Text("跟随系统").tag(Mode.system)
                Text("自选颜色").tag(Mode.custom)
            }.labelsHidden().frame(width: 116)
            MenuColorWell(colors: colors, id: id, label: label, fallback: initial)
                .help("选择固定颜色，会自动切换到自选颜色")
        }
    }
}

private struct MenuColorWell: View {
    @ObservedObject var colors: MenuColors
    let id: String
    let label: String
    let fallback: Int
    var body: some View {
        ColorPicker(label, selection: Binding(get: {
            let rgb = colors.palette.values[id] ?? fallback
            return Color(nsColor: MenuPalette.ink(rgb == MenuPalette.system ? fallback : rgb))
        }, set: { color in
            if let rgb = MenuPalette.rgb(NSColor(color)) { colors.set(id, rgb) }
        }), supportsOpacity: false)
        .labelsHidden().accessibilityLabel(label + "颜色")
    }
}

private struct StatusColorOptions: View {
    @ObservedObject var colors: MenuColors

    private func well(_ key: Module, _ tone: DeskMenuTone, _ label: String) -> some View {
        HStack(spacing: 5) {
            MenuColorWell(colors: colors, id: MenuPalette.toneKey(key, tone), label: key.name + label,
                          fallback: MenuPalette.original(tone) ?? 0xFFFFFF)
            Text(label).font(.callout)
        }
    }
    var body: some View {
        DisclosureGroup("按状态调整原配色") {
            VStack(alignment: .leading, spacing: 12) {
                Text("仅在对应摘要选择「原配色」时生效。四格图标可跟随正在显示的重置摘要。")
                    .font(.callout).foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text("Codex 重置")
                        well(.codex, .codex, "Codex 预告")
                        well(.codex, .antigravity, "反重力预告")
                        well(.codex, .normal, "无计划")
                    }
                    GridRow {
                        Text("家庭概览")
                        well(.home, .normal, "≤ 1000 W")
                        well(.home, .high, "1000–3000 W")
                            .help("超过 1000 W 至 3000 W，含 3000 W")
                        well(.home, .peak, "> 3000 W")
                    }
                    ForEach([Module.nikki, .vpn]) { key in
                        GridRow {
                            Text(key.name)
                            well(key, .normal, "≤ 2000 ms")
                            well(key, .high, "> 2000 ms")
                        }
                    }
                }
            }.padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
