import AppKit
import SwiftUI
import DeskCore

// Colors are separate from the layout. Old layouts still decode without migration.
// Missing key = original colors, -1 = system, otherwise an opaque sRGB triplet.
struct MenuPalette: Equatable {
    static let storage = "desktopHost.menuColors.v1"
    static let icon = "icon"
    static let system = -1
    var values: [String: Int] = [:]

    init(defaults: UserDefaults? = nil) {
        guard let saved = defaults?.dictionary(forKey: Self.storage) else { return }
        for (key, value) in saved {
            if let n = value as? Int, (Self.system...0xFFFFFF).contains(n) { values[key] = n }
        }
    }

    // Keep the last custom swatch when switching temporarily to another mode.
    mutating func select(_ key: String, _ value: Int?) {
        if let current = values[key], current != Self.system, value == nil || value == Self.system {
            values[key + ".custom"] = current
        }
        values[key] = value
    }

    static func original(_ tone: DeskMenuTone) -> Int? {
        switch tone {
        case .normal: return 0x66FFAD
        case .high: return 0xFF6EC2
        case .peak: return 0xD67AFF
        case .codex: return 0xFF59A3
        case .antigravity: return 0x2ECCFF
        case .power: return 0x34C759
        case .mint: return 0x59FFC4
        case .neutral, .separator: return nil
        }
    }

    static func toneKey(_ key: Module, _ tone: DeskMenuTone) -> String {
        key.rawValue + "." + tone.rawValue
    }

    func color(_ key: Module, _ tone: DeskMenuTone) -> Int? {
        if tone == .separator { return nil }
        let v = values[key.rawValue] ?? values[Self.toneKey(key, tone)] ?? Self.original(tone)
        return v == Self.system ? nil : v
    }

    static func ink(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    static func rgb(_ color: NSColor) -> Int? {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        return byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
    }
}

struct MenuSummary: Equatable {
    let key: Module
    let runs: [DeskMenuRun]

    @MainActor static func read(_ key: Module, card: DeskCard) -> Self {
        let runs = card.menuRuns?() ?? [DeskMenuRun(card.status(), key == .api ? .mint : .neutral)]
        return Self(key: key, runs: runs)
    }
}

struct MenuLine: Equatable {
    struct Part: Equatable {
        let text: String
        let color: Int?
        init(_ text: String, _ color: Int? = nil) { self.text = text; self.color = color }
    }
    private(set) var parts = [Part]()
    private(set) var icon: Int?
    private(set) var apiDetail: String?

    init(_ summaries: [MenuSummary], palette: MenuPalette) {
        var shown = 0
        var resetColor: Int?
        for summary in summaries where summary.runs.contains(where: { !$0.text.isEmpty }) {
            if summary.key == .api { apiDetail = summary.runs.map(\.text).joined() }
            shown += 1
            guard shown <= 3 else { continue }
            parts.append(Part(shown == 1 ? " " : "  ·  "))
            for run in summary.runs where !run.text.isEmpty {
                let tint = palette.color(summary.key, run.tone)
                if summary.key == .codex && run.tone != .separator && resetColor == nil { resetColor = tint }
                // API runs contain complete monetary amounts. Never cut a number at a character limit.
                if summary.key == .api {
                    parts.append(Part(run.text, tint))
                    continue
                }
                // Cap long labels individually so a second countdown or a delay isn't cut off.
                let limit = summary.runs.count == 1 ? 18 : (summary.key == .codex ? 24 : 12)
                var text = String(run.text.prefix(limit))
                if run.text.hasSuffix(" ") && !text.hasSuffix(" ") { text += " " }
                parts.append(Part(text, tint))
            }
        }
        if shown > 3 { parts.append(Part(" +\(shown - 3)")) }
        let choice = palette.values[MenuPalette.icon] ?? resetColor
        icon = choice == MenuPalette.system ? nil : choice
    }

    func title(font: NSFont) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for part in parts {
            var attrs: [NSAttributedString.Key: Any] = [.font: font]
            if let tint = part.color { attrs[.foregroundColor] = MenuPalette.ink(tint) }
            result.append(NSAttributedString(string: part.text, attributes: attrs))
        }
        return result
    }

    func image() -> NSImage? {
        let grid = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "桌面工具箱")
        guard let icon, let symbol = grid?.withSymbolConfiguration(.init(paletteColors: [MenuPalette.ink(icon)])) else { return grid }
        symbol.isTemplate = false
        return symbol
    }
}

@MainActor final class MenuRenderer {
    private(set) var last: MenuLine?

    @discardableResult func apply(_ line: MenuLine, to button: NSButton) -> Bool {
        guard last != line else { return false }
        if last == nil || last?.apiDetail != line.apiDetail {
            let hint = "桌面工具箱 · 左键设置，右键开关卡片"
            button.toolTip = line.apiDetail.map { hint + "\n" + $0 } ?? hint
        }
        if last == nil || last?.icon != line.icon { button.image = line.image() }
        if last?.parts != line.parts {
            button.attributedTitle = line.title(font: button.font ?? .menuBarFont(ofSize: 0))
        }
        last = line
        return true
    }
}

@MainActor final class MenuColors: ObservableObject {
    @Published private(set) var palette: MenuPalette
    var changed: () -> Void = {}
    private let defaults: UserDefaults?
    private var saved: MenuPalette
    private var pending: DispatchWorkItem?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        let initial = MenuPalette(defaults: defaults)
        saved = initial
        palette = initial
    }

    func set(_ key: String, _ value: Int?) {
        var next = palette
        next.select(key, value)
        replace(next)
    }

    func replace(_ next: MenuPalette) {
        guard next != palette else { return }
        palette = next
        changed()
        pending?.cancel()
        pending = nil
        guard defaults != nil, next != saved else { return }
        // Dragging in the system color panel previews immediately but commits once after a pause.
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func flush() {
        pending?.cancel()
        pending = nil
        guard let defaults, saved != palette else { return }
        if palette.values.isEmpty { defaults.removeObject(forKey: MenuPalette.storage) }
        else { defaults.set(palette.values, forKey: MenuPalette.storage) }
        saved = palette
    }
}
