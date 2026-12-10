import AppKit
import SwiftUI
import ServiceManagement

@MainActor final class SoftwareLibrary: ObservableObject {
    static let shared = SoftwareLibrary()
    @Published var states: [String:Int] = [:]
    @Published var pending: [String:Bool] = [:]
    @Published var message = "启动、更新和开机启动均在这里管理，各软件仍独立运行。"
    private var timer: Timer?
    private var deadlines: [String:Date] = [:]
    init() {
        for p in SuiteProduct.all {
            let url=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/HomeAtlasToolbox/startup/\(p.id).json")
            if let data=try? Data(contentsOf:url), data.count<4096,
               let info=try? JSONSerialization.jsonObject(with:data) as? [String:Any], info["id"] as? String == p.id,
               let status=info["status"] as? Int { states[p.id]=status }
        }
        refresh()
        timer=Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
    }
    func running(_ p: SuiteProduct) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier:p.id).isEmpty }
    func send(_ p: SuiteProduct, enabled: Bool? = nil) {
        var info: [String:Any] = ["target":p.id,"action":enabled == nil ? "query":"set"]
        if let enabled { info["enabled"]=enabled }
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("local.homeatlas.startup.command.v1"),object:nil,userInfo:info,deliverImmediately:true)
    }
    func refresh() {
        for p in SuiteProduct.all {
            if p.id == Bundle.main.bundleIdentifier { states[p.id]=SMAppService.mainApp.status.rawValue }
            else if running(p) {
                let url=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/HomeAtlasToolbox/startup/\(p.id).json")
                if let data=try? Data(contentsOf:url),data.count<4096,
                   let s=try? JSONSerialization.jsonObject(with:data) as? [String:Any], s["id"] as? String == p.id,
                   let time=s["time"] as? Double, Date().timeIntervalSince1970-time<8, let status=s["status"] as? Int {
                    states[p.id]=status
                    if let error=s["error"] as? String { message=p.name+"："+error }
                    if let target=pending[p.id], (target && (status==1 || status==2)) || (!target && status==0) { pending.removeValue(forKey:p.id); deadlines.removeValue(forKey:p.id) }
                } // Stopped apps retain the explicitly labelled last confirmed login state.
            } // Stopped apps retain the explicitly labelled last confirmed login state.
            if let target=pending[p.id] {
                if Date() > (deadlines[p.id] ?? .distantPast) { pending.removeValue(forKey:p.id); message=p.name+"尚未完成设置，请启动软件后重试。" }
                else if running(p) { send(p,enabled:target) }
            } else if running(p),p.id != Bundle.main.bundleIdentifier { send(p) }
        }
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
        guard p.installed != nil else {return}
        if p.id == Bundle.main.bundleIdentifier {
            do {
                if enabled && SMAppService.mainApp.status != .enabled && SMAppService.mainApp.status != .requiresApproval {try SMAppService.mainApp.register()}
                else if !enabled && SMAppService.mainApp.status != .notRegistered {try SMAppService.mainApp.unregister()}
                states[p.id]=SMAppService.mainApp.status.rawValue
                SuiteStartupBridge.shared.publish()
            } catch {message="工具箱开机启动设置失败："+error.localizedDescription}
        } else {
            pending[p.id]=enabled;deadlines[p.id]=Date().addingTimeInterval(25)
            if !running(p) { launch(p) } else {send(p,enabled:enabled)}
        }
    }
    func setAll(_ enabled:Bool) { for p in SuiteProduct.all where p.installed != nil {setStartup(p,enabled)};message=enabled ? "正在开启已安装软件的开机启动；若显示待允许，请在系统登录项中允许。":"正在关闭已安装软件的开机启动。" }
    func status(_ p:SuiteProduct)->String {
        if p.installed == nil {return "未安装"}
        if pending[p.id] != nil {return "正在设置…"}
        let prefix = running(p) ? "":"上次确认："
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
                    Toggle("开机启动",isOn:Binding(get:{model.pending[p.id] ?? (model.states[p.id]==1 || model.states[p.id]==2)},set:{model.setStartup(p,$0)})).toggleStyle(.switch).disabled(p.installed == nil)
                    Button(model.running(p) ? "打开":"启动"){if let b=p.installed {NSWorkspace.shared.open(b.bundleURL)}}.disabled(p.installed == nil).frame(width:55)
                    if p.id != Bundle.main.bundleIdentifier {Button("设置"){model.launch(p);DispatchQueue.main.asyncAfter(deadline:.now()+1){DistributedNotificationCenter.default().postNotificationName(Notification.Name("local.homeatlas.toolbox.command.v1"),object:nil,userInfo:["target":p.id,"action":"settings"],deliverImmediately:true)}}.disabled(p.installed == nil)}
                }.padding(14).background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:14))
            }
            Text(model.message).foregroundStyle(.secondary)
            Text("更新逐个显示软件自带的安装确认并校验签名。未安装的软件不会自动下载；桌面排列在上方独立页面设置。").font(.caption).foregroundStyle(.secondary)
        }.padding(28) }
    }
}
