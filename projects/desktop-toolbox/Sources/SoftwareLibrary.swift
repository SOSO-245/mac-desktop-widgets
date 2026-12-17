import ToolboxKit
import AppKit
import SwiftUI
import ServiceManagement

private extension SuiteProduct {
    var supportsStartupBridge: Bool { id != "local.homeatlas.HomeEnergy" }
}

@MainActor final class SoftwareLibrary: ObservableObject {
    static let shared = SoftwareLibrary()
    @Published var states: [String:Int] = [:]
    @Published var pending: [String:Bool] = [:]
    @Published var message = "启动、更新和开机启动均在这里管理，各软件仍独立运行。"
    private var receipts: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []
    private var sent: [String: Date] = [:]
    private var lastReceipt: [String: Date] = [:]
    private var retry: DispatchWorkItem?
    private var fallback: DispatchWorkItem?
    private var deadlines: [String:Date] = [:]
    init() {
        for p in SuiteProduct.all where p.supportsStartupBridge {
            let url=GridPreferences.folder.appendingPathComponent("startup/\(p.id).json")
            if let data=try? Data(contentsOf:url), data.count<4096,
               let info=try? JSONSerialization.jsonObject(with:data) as? [String:Any], info["id"] as? String == p.id,
               let status=info["status"] as? Int { states[p.id]=status }
        }
        receipts = SuiteStartupBridge.observe { [weak self] in self?.accept($0) }
        for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didWakeNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
    }
    func running(_ p: SuiteProduct) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier:p.id).isEmpty }
    func send(_ p: SuiteProduct, enabled: Bool? = nil) {
        sent[p.id] = Date()
        var info: [String:Any] = ["protocol":2,"target":p.id,"action":enabled == nil ? "query":"set"]
        if let enabled { info["enabled"]=enabled }
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("local.homeatlas.startup.command.v1"),object:nil,userInfo:info,deliverImmediately:true)
    }
    private func accept(_ state: [String:Any]) {
        guard let id = state["id"] as? String, let p = SuiteProduct.all.first(where: { $0.id == id }),
              running(p), let status = state["status"] as? Int, (0...3).contains(status),
              let stamp = state["time"] as? Double else { return }
        let date = Date(timeIntervalSince1970: stamp)
        guard abs(date.timeIntervalSinceNow) < 8, date >= (sent[id] ?? .distantPast),
              date >= (lastReceipt[id] ?? .distantPast) else { return }
        lastReceipt[id] = date
        states[id] = status
        if let error = state["error"] as? String { message = p.name + "：" + error }
        if let target = pending[id], (target ? [1,2].contains(status) : status == 0) {
            pending[id] = nil
            deadlines[id] = nil
        }
    }
    private func readLegacyReplies() {
        for (id, time) in sent where (lastReceipt[id] ?? .distantPast) < time {
            let url = GridPreferences.folder.appendingPathComponent("startup/" + id + ".json")
            guard let data = try? Data(contentsOf: url), data.count < 4096,
                  let state = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
                  state["id"] as? String == id else { continue }
            accept(state)
        }
    }
    private func scheduleReceipts() {
        fallback?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.readLegacyReplies() }
        fallback = work
        DispatchQueue.main.asyncAfter(deadline: .now()+0.7, execute: work)
        guard !pending.isEmpty, retry == nil else { return }
        let job = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.retry = nil
            if !self.pending.isEmpty { self.refresh(pendingOnly: true) }
        }
        retry = job
        DispatchQueue.main.asyncAfter(deadline: .now()+2, execute: job)
    }
    func refresh(pendingOnly: Bool = false) {
        readLegacyReplies()
        for p in SuiteProduct.all where p.supportsStartupBridge {
            if let target = pending[p.id] {
                if Date() > (deadlines[p.id] ?? .distantPast) {
                    pending[p.id] = nil
                    deadlines[p.id] = nil
                    message = p.name + "尚未完成设置，请启动软件后重试。"
                } else if running(p) { send(p, enabled: target) }
            } else if !pendingOnly {
                if p.id == Bundle.main.bundleIdentifier { states[p.id] = SMAppService.mainApp.status.rawValue }
                else if running(p) { send(p) }
            }
        }
        scheduleReceipts()
        objectWillChange.send()
    }
    func launch(_ p:SuiteProduct) {
        guard let b=p.installed else { message=p.name+"尚未安装。";return }
        let config=NSWorkspace.OpenConfiguration();config.activates=false
        NSWorkspace.shared.openApplication(at:b.bundleURL,configuration:config) { _,error in
            if let error { Task { @MainActor in self.message=p.name+"启动失败："+error.localizedDescription } }
        }
    }
    func launchAll() { for p in SuiteProduct.all where p.id != Bundle.main.bundleIdentifier && p.installed != nil { launch(p) };message="已请求启动所有已安装软件。" }
    func setStartup(_ p:SuiteProduct,_ enabled:Bool) {
        guard p.supportsStartupBridge, p.installed != nil else {return}
        if p.id == Bundle.main.bundleIdentifier {
            do {
                if enabled && SMAppService.mainApp.status != .enabled && SMAppService.mainApp.status != .requiresApproval {try SMAppService.mainApp.register()}
                else if !enabled && SMAppService.mainApp.status != .notRegistered {try SMAppService.mainApp.unregister()}
                states[p.id]=SMAppService.mainApp.status.rawValue
                SuiteStartupBridge.shared.publish()
            } catch {message="工具箱开机启动设置失败："+error.localizedDescription}
        } else {
            sent[p.id] = Date()
            pending[p.id]=enabled;deadlines[p.id]=Date().addingTimeInterval(25)
            if !running(p) { launch(p) } else {send(p,enabled:enabled)}
            scheduleReceipts()
        }
    }
    func setAll(_ enabled:Bool) { for p in SuiteProduct.all where p.supportsStartupBridge && p.installed != nil {setStartup(p,enabled)};message=enabled ? "正在为支持统一设置的软件开启登录启动；若显示待允许，请在系统登录项中允许。":"正在为支持统一设置的软件关闭登录启动。" }
    func status(_ p:SuiteProduct)->String {
        if p.installed == nil {return "未安装"}
        if !p.supportsStartupBridge { return "在应用设置中管理" }
        if pending[p.id] != nil {return "正在设置…"}
        let prefix = running(p) && (lastReceipt[p.id] ?? .distantPast) >= (sent[p.id] ?? .distantFuture) ? "" : "上次确认："
        switch states[p.id] { case 0:return prefix+"已关闭";case 1:return prefix+"已开启";case 2:return prefix+"等待系统允许";case 3:return prefix+"未开启";default:return "启动软件后读取状态" }
    }
    func updateAll() { SuiteUpdates.shared.selected=Set(SuiteProduct.all.filter{$0.installed != nil}.map(\.id));SuiteUpdates.shared.save();SuiteUpdates.shared.show();Task{await SuiteUpdates.shared.check();SuiteUpdates.shared.updateSelected()} }
}

struct SoftwareLibraryView:View {
    @ObservedObject var model=SoftwareLibrary.shared
    var body:some View {
        ScrollView { VStack(alignment:.leading,spacing:20) {
            HStack {Image(nsImage:NSWorkspace.shared.icon(forFile:Bundle.main.bundlePath)).resizable().frame(width:64,height:64);VStack(alignment:.leading){Text("桌面工具箱").font(.largeTitle.bold());Text("所有桌面软件的统一入口").foregroundStyle(.secondary)};Spacer()}
            HStack {Button("启动所有已安装软件"){model.launchAll()}.buttonStyle(.borderedProminent);Button("更新所有软件…"){model.updateAll()};Button("检查更新与选择更新…"){SuiteUpdates.shared.show()}}
            HStack {Text("开机启动").font(.headline);Spacer();Button("全部开启"){model.setAll(true)};Button("全部关闭"){model.setAll(false)};Button("系统登录项…"){SMAppService.openSystemSettingsLoginItems()}}
            Text("开机启动指登录此 Mac 后启动。设置直接交给各软件，状态由系统返回；关闭窗口不等于退出软件。").font(.callout).foregroundStyle(.secondary)
            ForEach(SuiteProduct.all) { p in
                HStack(spacing:16) {
                    Image(nsImage:p.installed.map{NSWorkspace.shared.icon(forFile:$0.bundlePath)} ?? NSImage(systemSymbolName:"app.dashed",accessibilityDescription:nil)!).resizable().frame(width:42,height:42)
                    VStack(alignment:.leading,spacing:4){Text(p.name).font(.headline);Text(p.installed == nil ? "未安装":(model.running(p) ? "运行中":"未启动")).font(.caption).foregroundStyle(.secondary)}
                    Spacer()
                    Text(model.status(p)).font(.caption).foregroundStyle(.secondary).frame(width:160,alignment:.trailing)
                    Toggle("开机启动",isOn:Binding(get:{model.pending[p.id] ?? (model.states[p.id]==1 || model.states[p.id]==2)},set:{model.setStartup(p,$0)})).toggleStyle(.switch).disabled(p.installed == nil || !p.supportsStartupBridge)
                    Button(model.running(p) ? "打开":"启动"){if let b=p.installed {NSWorkspace.shared.open(b.bundleURL)}}.disabled(p.installed == nil).frame(width:55)
                    if p.id != Bundle.main.bundleIdentifier {Button("设置"){model.launch(p);DispatchQueue.main.asyncAfter(deadline:.now()+1){DistributedNotificationCenter.default().postNotificationName(Notification.Name("local.homeatlas.toolbox.command.v1"),object:nil,userInfo:["target":p.id,"action":"settings"],deliverImmediately:true)}}.disabled(p.installed == nil)}
                }.padding(14).background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:14))
            }
            Text(model.message).foregroundStyle(.secondary)
            Text("更新逐个显示软件自带的安装确认并校验签名。未安装的软件不会自动下载；桌面排列在上方独立页面设置。").font(.caption).foregroundStyle(.secondary)
        }.padding(28) }.onAppear { model.refresh() }
    }
}
