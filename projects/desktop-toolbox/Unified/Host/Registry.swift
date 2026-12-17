import AppKit
import SwiftUI
import DeskCore
import ToolboxKit
import CardHome
import CardVitals
import CardNikki
import CardFlClash
import CardCodex
import CardCalendar
import CardAPI

enum SectionID: String, CaseIterable, Identifiable {
    case desktop = "桌面排列与外观"
    case menu = "菜单栏显示聚合"
    case home = "家庭 HA"
    case network = "网络代理"
    case ai = "AI 与 API 用量"
    case calendar = "万年历"
    case login = "开机启动"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .desktop: return "rectangle.3.group"
        case .menu: return "menubar.rectangle"
        case .home: return "house"
        case .network: return "network"
        case .ai: return "sparkles"
        case .calendar: return "calendar"
        case .login: return "power"
        }
    }
}

enum Module: String, CaseIterable, Identifiable, Codable {
    case home = "HomeEnergy"
    case vitals = "MacVitals"
    case nikki = "NikkiMonitor"
    case vpn = "FlClashMonitor"
    case codex = "CodexResets"
    case calendar = "LunarCalendar"
    case api = "APIUsage"
    var id: String { "local.homeatlas." + rawValue }
    var name: String {
        switch self {
        case .home: return "家庭概览"
        case .vitals: return "Mac 实时监测"
        case .nikki: return "Nikki"
        case .vpn: return "FlClash"
        case .codex: return "Codex 重置"
        case .calendar: return "万年历"
        case .api: return "API 用量"
        }
    }
    var symbol: String { ToolModule.all.first { $0.id == id }?.symbol ?? "app" }
    var section: SectionID {
        switch self {
        case .home: return .home
        case .vitals: return .desktop
        case .nikki, .vpn: return .network
        case .codex, .api: return .ai
        case .calendar: return .calendar
        }
    }
    @MainActor func make(_ context: DeskContext) -> DeskCard {
        switch self {
        case .home: return CardHome.makeCard(context)
        case .vitals: return CardVitals.makeCard(context)
        case .nikki: return CardNikki.makeCard(context)
        case .vpn: return CardFlClash.makeCard(context)
        case .codex: return CardCodex.makeCard(context)
        case .calendar: return CardCalendar.makeCard(context)
        case .api: return CardAPI.makeCard(context)
        }
    }
}

struct Choice: Codable, Equatable {
    var enabled = false
    var size = "medium"
    var locked = false
    var pinned = false
    var inBar = false
    var origin: CGPoint?
    var initialized = false
}
struct Preferences: Codable, Equatable {
    var lightweight = true
    var glass = true
    var brightness = -45.0
    var transparency = 20.0
    var snap = false
    var right = false
    var autoArrange = false
    var order = Module.allCases
    var choices: [String:Choice] = [:]
    subscript(_ key: Module) -> Choice {
        get { choices[key.rawValue] ?? Choice() }
        set { choices[key.rawValue] = newValue }
    }
    var enabled: [Module] { order.filter { self[$0].enabled } }
    static let storage = "desktopHost.preferences.v1"
    static func load(from defaults: UserDefaults) -> Self {
        guard let bytes = defaults.data(forKey: storage),
              var p = try? PropertyListDecoder().decode(Self.self, from: bytes) else { return Self() }
        if Set(p.order) != Set(Module.allCases) || p.order.count != Module.allCases.count { p.order = Module.allCases }
        for m in p.order where !["small","medium","large"].contains(p[m].size) { p[m].size = "medium" }
        return p
    }
}
