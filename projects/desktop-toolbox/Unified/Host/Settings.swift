import AppKit
import SwiftUI
import ServiceManagement
import DeskCore

@MainActor struct ControlCenter: View {
    @State private var showUpdates = false
    @ObservedObject var host: DeskManager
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
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                HStack {
                    Toggle("轻量模式", isOn:option(\.lightweight)).toggleStyle(.switch)
                    Text("保留可见卡片的水面动画，降低采样和菜单刷新频率").foregroundStyle(.secondary).font(.callout)
                    Spacer()
                }
                GroupBox {
                    VStack(spacing:0) {
                        ForEach(host.prefs.order) { key in
                            HStack(spacing:9) {
                                Toggle("",isOn:selected(key)).labelsHidden().accessibilityLabel("启用"+key.name).toggleStyle(.switch).controlSize(.small)
                                Image(systemName:key.symbol).foregroundStyle(Color.accentColor).frame(width:20)
                                Text(key.name).frame(width:108,alignment:.leading)
                                Picker("尺寸",selection:prop(key,\.size)) {
                                    Text("小").tag("small")
                                    Text("中").tag("medium")
                                    Text("大").tag("large")
                                }.labelsHidden().pickerStyle(.segmented).frame(width:128)
                                Toggle("锁定",isOn:prop(key,\.locked))
                                Toggle("置顶",isOn:prop(key,\.pinned))
                                Spacer()
                                Button { shift(key,-1) } label:{Image(systemName:"arrow.up")}.disabled(host.prefs.order.first == key).help("排列顺序前移")
                                Button { shift(key,1) } label:{Image(systemName:"arrow.down")}.disabled(host.prefs.order.last == key).help("排列顺序后移")
                                Button("设置") { host.showOptions(key) }.disabled(!host.prefs[key].enabled)
                            }.padding(.horizontal,6).frame(height:39)
                            if key != host.prefs.order.last { Divider() }
                        }
                    }
                }
                Text("关闭卡片会停止对应服务。按住 Option 右键点击卡片，可调整尺寸、锁定或关闭。").font(.callout).foregroundStyle(.secondary)
                if let item = host.live[.vitals] {
                    GroupBox("Mac 实时监测") {
                        item.card.settings().defaultAppStorage(item.desk.defaults).padding(6)
                    }
                }
                GroupBox("统一外观") {
                    HStack {
                        Toggle("玻璃",isOn:option(\.glass))
                        Slider(value:option(\.brightness,deferred:true),in:-100...100) { Text("明暗") }.disabled(!host.prefs.glass)
                        Slider(value:option(\.transparency,deferred:true),in:0...90) { Text("透明度") }.disabled(!host.prefs.glass)
                    }.padding(8)
                }
                GroupBox("桌面排列") {
                    VStack(alignment:.leading,spacing:10) {
                        HStack {
                            Picker("屏幕",selection:$host.display) {
                                ForEach(Array(NSScreen.screens.enumerated()),id:\.offset) { i,screen in Text(screen.localizedName).tag(i) }
                            }.frame(maxWidth:290)
                            Picker("起点",selection:option(\.right)) {
                                Text("左上").tag(false)
                                Text("右上").tag(true)
                            }.frame(width:140)
                            Toggle("拖动吸附",isOn:option(\.snap))
                            Toggle("自动重排",isOn:option(\.autoArrange))
                        }
                        ArrangementPreview(host:host).frame(height:150)
                        HStack {
                            Text(host.message).font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Button("恢复上次位置"){ host.undoLayout() }.disabled(host.undo.isEmpty)
                            Button("应用排列"){ host.arrange() }.buttonStyle(.borderedProminent).disabled(host.prefs.enabled.isEmpty)
                        }
                    }.padding(8)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,8)
        }
    }
    private func shift(_ key: Module, _ by: Int) {
        guard let i = host.prefs.order.firstIndex(of:key),host.prefs.order.indices.contains(i+by) else { return }
        host.change { $0.order.swapAt(i,i+by) }
    }
    private var menu: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("菜单栏最多显示三项摘要，右键点图标可查看全部或启停卡片。")
            ForEach(host.prefs.order) { key in
                HStack {
                    Toggle(key.name,isOn:prop(key,\.inBar)).disabled(!host.prefs[key].enabled)
                    Spacer()
                    Text(host.live[key]?.card.status() ?? "未启用").foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
        }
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
    var body: some View {
        let frames = host.arrangement()
        let bounds = host.area
        return GeometryReader { proxy in
            let s = min(proxy.size.width / max(1,bounds.width),proxy.size.height / max(1,bounds.height))
            ZStack(alignment:.topLeading) {
                Color.secondary.opacity(0.08)
                ForEach(host.prefs.enabled) { key in
                    if let r = frames[key.id] {
                        RoundedRectangle(cornerRadius:4).fill(Color.accentColor.opacity(0.65))
                            .overlay { Image(systemName:key.symbol).font(.caption).foregroundStyle(.white) }
                            .frame(width:r.width*s,height:r.height*s)
                            .offset(x:(r.minX-bounds.minX)*s,y:(bounds.maxY-r.maxY)*s)
                    }
                }
            }.frame(width:bounds.width*s,height:bounds.height*s).clipShape(RoundedRectangle(cornerRadius:5))
             .frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
}
