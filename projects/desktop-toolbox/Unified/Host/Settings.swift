import AppKit
import SwiftUI
import ServiceManagement
import DeskCore

@MainActor struct ControlCenter: View {
    @State private var showUpdates = false
    @ObservedObject var host: DeskManager
    @State private var cardColumnHeight: CGFloat = 0
    @State private var showWholeScreen = false
    @State private var login = false
    @State private var loginInfo = ""
    private var choices: [Module] { host.prefs.order.filter { $0.section == host.section } }
    private func selected(_ key: Module) -> Binding<Bool> {
        Binding(get: { host.prefs[key].enabled }, set: { host.enable(key, $0) })
    }
    private func prop<T>(_ key: Module, _ path: WritableKeyPath<Choice,T>) -> Binding<T> {
        Binding(get: { host.prefs[key][keyPath:path] }, set: { v in host.edit(key) { $0[keyPath:path] = v } })
    }
    private func option<T>(_ path: WritableKeyPath<Preferences,T>, deferred: Bool = false) -> Binding<T> {
        Binding(get: { host.prefs[keyPath:path] }, set: { v in host.change({ $0[keyPath:path] = v }, deferred:deferred) })
    }
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment:.leading,spacing: 6) {
                Label("桌面工具箱", systemImage: "square.grid.2x2.fill").font(.headline).padding(.bottom,16)
                ForEach(SectionID.allCases) { page in
                    Button {
                        host.section = page
                        if !choices.contains(host.focus) { host.focus = choices.first ?? .home }
                    } label: {
                        HStack {
                            Image(systemName: page.icon).frame(width:20)
                            Text(page.rawValue)
                            Spacer()
                        }
                        .frame(height:32).padding(.horizontal,8).contentShape(Rectangle())
                        .background(RoundedRectangle(cornerRadius:7).fill(host.section == page ? Color.accentColor : .clear))
                        .foregroundStyle(host.section == page ? Color.white : .primary)
                    }.buttonStyle(.plain)
                }
                Spacer()
                Label(host.prefs.lightweight ? "轻量模式" : "标准模式", systemImage: "leaf")
                Text("已启用 \(host.prefs.enabled.count) / 7 张卡片").font(.caption)
                if host.preview { Text("隔离预览 · 模拟数据").foregroundStyle(.orange) }
                if !host.preview {
                    Button("软件更新…") { showUpdates = true }
                        .popover(isPresented: $showUpdates) {
                            AppUpdater.shared.settingsContent.frame(width: 420).padding(16)
                        }
                }
                Text("统一版 " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")).font(.caption2).foregroundStyle(.secondary)
            }.padding(16).frame(width:205).background(.bar)
            Divider()
            VStack(alignment:.leading,spacing:14) {
                Text(host.section.rawValue).font(.title2.weight(.semibold))
                switch host.section {
                case .desktop: desktop
                case .menu: menu
                case .login: startup
                default: business
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(22)
        }.frame(minWidth:820,minHeight:500)
         .background(Color(nsColor:.windowBackgroundColor))
    }

    private var desktop: some View {
        GeometryReader { proxy in
            let available = proxy.size.width - 18
            let side = min(470, max(222, min(available * 0.40, available - 514)))
            let left = available - side
            let height = max(396, min(proxy.size.height, cardColumnHeight > 0 ? cardColumnHeight : proxy.size.height))
            HStack(alignment: .top, spacing: 18) {
                ScrollView {
                    cardOptions(compact: left < 510)
                        .padding(.trailing, 5)
                        .background {
                            GeometryReader { column in
                                Color.clear
                                    .onAppear { cardColumnHeight = ceil(column.size.height) }
                                    .onChange(of: column.size.height) { _, value in cardColumnHeight = ceil(value) }
                            }
                        }
                }.frame(width: left)
                arrangementOptions(width: side)
                    .frame(width: side)
            }.frame(height: height, alignment: .top)
        }
    }

    private func cardOptions(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("桌面卡片") {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Toggle("轻量模式", isOn: option(\.lightweight)).toggleStyle(.switch).fixedSize()
                        Text("保留水面动画，降低采样和菜单刷新频率")
                            .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }.padding(.vertical, 7)
                    Divider()
                    ForEach(host.prefs.order) { key in
                        cardRow(key, compact: compact)
                        if key != host.prefs.order.last { Divider() }
                    }
                }.padding(.horizontal, 4)
            }
            Text("勾选锁定后，卡片无法拖动。关闭卡片会停止对应服务。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let item = host.live[.vitals] {
                GroupBox("Mac 实时监测") {
                    item.card.settings().defaultAppStorage(item.desk.defaults)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
            }
            GroupBox("统一外观") {
                let layout = compact ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Toggle("玻璃", isOn: option(\.glass)).fixedSize()
                    Slider(value: option(\.brightness, deferred: true), in: -100...100) { Text("明暗") }.disabled(!host.prefs.glass)
                    Slider(value: option(\.transparency, deferred: true), in: 0...90) { Text("透明度") }.disabled(!host.prefs.glass)
                }.padding(7)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cardRow(_ key: Module, compact: Bool) -> some View {
        let name = HStack(spacing: 7) {
            Toggle("", isOn: selected(key)).labelsHidden().accessibilityLabel("启用" + key.name).toggleStyle(.switch)
            Image(systemName: key.symbol).foregroundStyle(Color.accentColor).frame(width: 18)
            Text(key.name).font(.system(size: compact ? 12 : 13, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        let options = HStack(spacing: 10) {
            Picker("尺寸", selection: prop(key, \.size)) {
                Text("小").tag("small")
                Text("中").tag("medium")
                Text("大").tag("large")
            }.labelsHidden().pickerStyle(.segmented).frame(width: 105)
            Toggle("锁定", isOn: prop(key, \.locked)).fixedSize().accessibilityLabel(key.name + "锁定")
            Toggle("置顶", isOn: prop(key, \.pinned)).fixedSize().accessibilityLabel(key.name + "置顶")
        }
        let actions = HStack(spacing: 5) {
            Button { shift(key,-1) } label: { Image(systemName:"arrow.up").frame(width: 12) }
                .disabled(host.prefs.order.first == key).help("排列顺序前移")
            Button { shift(key,1) } label: { Image(systemName:"arrow.down").frame(width: 12) }
                .disabled(host.prefs.order.last == key).help("排列顺序后移")
            Button("设置") { host.showOptions(key) }.disabled(!host.prefs[key].enabled)
        }.fixedSize()
        return Group {
            if compact {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 4) { name; actions }
                    HStack { Spacer(minLength: 0); options }
                }.padding(.vertical, 8)
            } else {
                HStack(spacing: 12) {
                    name
                    options
                    actions
                }.frame(height: 39)
            }
        }.controlSize(.small)
    }

    private func arrangementOptions(width: CGFloat) -> some View {
        GroupBox("桌面排列") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("屏幕").fixedSize()
                    Spacer(minLength: 4)
                    Picker("屏幕", selection: $host.display) {
                        ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { i, screen in
                            Text(screen.localizedName).lineLimit(1).truncationMode(.middle).tag(i)
                        }
                    }.labelsHidden().frame(maxWidth: width - 76, alignment: .trailing)
                }
                HStack {
                    Text("起点").fixedSize()
                    Spacer(minLength: 4)
                    Picker("起点", selection: option(\.right)) {
                        Text("左上").tag(false)
                        Text("右上").tag(true)
                    }.labelsHidden().pickerStyle(.segmented)
                }
                HStack {
                    Toggle("拖动吸附", isOn: option(\.snap))
                    Spacer(minLength: 4)
                    Toggle("自动重排", isOn: option(\.autoArrange))
                }
                Divider()
                HStack {
                    Text("排列预览").font(.headline)
                    Spacer(minLength: 2)
                    Picker("预览范围", selection: $showWholeScreen) {
                        Text("卡片").tag(false)
                        Text("全屏").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize()
                }
                ArrangementPreview(host: host, wholeScreen: showWholeScreen)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !host.message.isEmpty {
                    Text(host.message).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(2).help(host.message)
                }
                Divider()
                let buttons = width < 265 ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
                buttons {
                    Button { host.undoLayout() } label: {
                        Text("恢复上次位置").frame(maxWidth: .infinity)
                    }.disabled(host.undo.isEmpty)
                    Button { host.arrange() } label: {
                        Text("应用排列").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).disabled(host.prefs.enabled.isEmpty)
                }
            }.padding(8).frame(maxHeight: .infinity)
        }
    }

    private func shift(_ key: Module, _ by: Int) {
        guard let i = host.prefs.order.firstIndex(of:key),host.prefs.order.indices.contains(i+by) else { return }
        host.change { $0.order.swapAt(i,i+by) }
    }
    private var menu: some View {
        MenuColorSettings(host: host, colors: host.menuColors)
    }
    private var business: some View {
        let key = choices.contains(host.focus) ? host.focus : (choices.first ?? .home)
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                if choices.count > 1 {
                    Picker("",selection:Binding(get:{key},set:{host.focus=$0})) {
                        ForEach(choices){ m in Text(m.name).tag(m) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width:320)
                } else { Label(key.name,systemImage:key.symbol).font(.headline) }
                Spacer()
                Toggle("启用",isOn:selected(key)).toggleStyle(.switch)
            }
            Divider()
            if let item = host.live[key] {
                GeometryReader { proxy in
                    ScrollView([.horizontal,.vertical]) {
                        item.card.settings().id(key).defaultAppStorage(item.desk.defaults).disabled(host.preview)
                            .frame(minWidth:max(820,proxy.size.width-12),minHeight:max(660,proxy.size.height-12),alignment:.topLeading)
                            .padding(4)
                    }
                }
            } else {
                ContentUnavailableView("未启用"+key.name,systemImage:key.symbol,description:Text("启用后才会创建卡片并加载其设置。"))
            }
        }
    }
    private var startup: some View {
        VStack(alignment:.leading,spacing:16) {
            Toggle("登录 Mac 时启动桌面工具箱", isOn: Binding(get:{login},set:{ setLogin($0) }))
                .toggleStyle(.switch).disabled(host.preview || !Bundle.main.bundleURL.path.hasPrefix(NSHomeDirectory()+"/Applications/") && !Bundle.main.bundleURL.path.hasPrefix("/Applications/"))
            Text(loginInfo).foregroundStyle(.secondary)
            Divider()
            Text("随工具箱一起启动").font(.headline)
            Text("选择立即生效，下次沿用相同组合。旧版单品的登录项由原应用单独管理。").foregroundStyle(.secondary)
            ForEach(host.prefs.order) { key in Toggle(key.name,isOn:selected(key)) }
            Spacer()
        }.onAppear { reportLogin() }
    }
    private func reportLogin() {
        guard !host.preview else { loginInfo = "预览不会更改登录项。"; return }
        let state = SMAppService.mainApp.status
        login = state == .enabled || state == .requiresApproval
        switch state {
        case .enabled: loginInfo = "登录后仅恢复下方已选择的卡片。"
        case .requiresApproval: loginInfo = "请在系统设置的登录项中允许桌面工具箱。"
        default: loginInfo = "开启后，登录时自动恢复所选卡片。"
        }
    }
    private func setLogin(_ enabled: Bool) {
        guard !host.preview else { return }
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            reportLogin()
        } catch { reportLogin(); loginInfo = "系统未接受登录项设置，错误码 \((error as NSError).code)。" }
    }
}

@MainActor private struct ArrangementPreview: View {
    @ObservedObject var host: DeskManager
    let wholeScreen: Bool

    var body: some View {
        let frames = host.arrangement()
        let extent = frames.values.reduce(CGRect.null) { $0.union($1) }
        let bounds = wholeScreen || extent.isNull ? host.area : extent
        GeometryReader { proxy in
            let scale = min(max(1, proxy.size.width - 20) / max(1, bounds.width),
                            max(1, proxy.size.height - 20) / max(1, bounds.height))
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.075))
                if frames.isEmpty {
                    Text(host.prefs.enabled.isEmpty ? "请先启用卡片" : "屏幕空间不足")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    ZStack(alignment: .topLeading) {
                        if wholeScreen {
                            RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.12))
                                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.3)) }
                        }
                        ForEach(host.prefs.enabled) { key in
                            if let rect = frames[key.id] {
                                previewCard(key, width: rect.width * scale, height: rect.height * scale)
                                    .position(x: (rect.midX - bounds.minX) * scale, y: (bounds.maxY - rect.midY) * scale)
                            }
                        }
                    }.frame(width: bounds.width * scale, height: bounds.height * scale)
                }
            }.frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func previewCard(_ key: Module, width: CGFloat, height: CGFloat) -> some View {
        let small = min(width, height)
        let tile = RoundedRectangle(cornerRadius: min(8, small * 0.18), style: .continuous)
        return tile.fill(Color.accentColor.opacity(0.77))
            .overlay { tile.strokeBorder(Color.white.opacity(0.16)) }
            .overlay {
                VStack(spacing: 3) {
                    Image(systemName: key.symbol).font(.system(size: min(19, small * 0.45), weight: .medium))
                    if !wholeScreen && width > 78 && height > 41 {
                        Text(key.name).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
                    }
                }.foregroundStyle(.white).padding(.horizontal, 3)
            }
            .frame(width: width, height: height).help(key.name)
    }
}
