import AppKit
import SwiftUI

/// A plain bookmark resolution is only a hint for NSOpenPanel. Only a scoped
/// restoration or an explicit panel selection can authorize a sync folder.
struct CalendarSyncFolders {
    var defaults: UserDefaults = .standard
    var drive = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    var resolve: (Data, URL.BookmarkResolutionOptions) throws -> (URL, Bool) = { data, options in
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
        return (url, stale)
    }
    var beginAccess: (URL) -> Bool = { $0.startAccessingSecurityScopedResource() }
    var endAccess: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
    var makeBookmark: (URL) throws -> Data = {
        try $0.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }
    #if UNIFIED_DESK
    private let bookmarkKey = "desktopSuite.calendarSync.folderBookmark.v1"
    private let enabledKey = "desktopSuite.calendarSync.enabled.v1"
    #else
    private let bookmarkKey = "calendarSync.folderBookmark.v1"
    private let enabledKey = "calendarSync.enabled.v1"
    #endif

    var resumable: Data? { defaults.data(forKey: bookmarkKey) }
    var automatic: Data? { defaults.bool(forKey: enabledKey) ? resumable : nil }

    func disable() { defaults.set(false, forKey: enabledKey) }

    func validate(_ url: URL) throws {
        // Reject the drive root, similarly named siblings, aliases and links escaping the drive.
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              url.standardizedFileURL.path.hasPrefix(drive.standardizedFileURL.path + "/"),
              url.resolvingSymlinksInPath().path.hasPrefix(drive.resolvingSymlinksInPath().path + "/")
        else { throw CocoaError(.fileReadNoPermission) }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey, .isPackageKey])
        guard values.isDirectory == true, values.isSymbolicLink != true, values.isAliasFile != true,
              values.isPackage != true, FileManager.default.isReadableFile(atPath: url.path),
              FileManager.default.isWritableFile(atPath: url.path) else { throw CocoaError(.fileReadNoPermission) }
    }

    func suggestion(_ data: Data) -> URL? {
        guard let (url, _) = try? resolve(data, [.withoutUI, .withoutMounting]),
              (try? validate(url)) != nil else { return nil }
        return url
    }

    func restore(_ data: Data) throws -> URL {
        let (url, stale) = try resolve(data, [.withSecurityScope, .withoutUI, .withoutMounting])
        guard beginAccess(url) else { throw CocoaError(.fileReadNoPermission) }
        defer { endAccess(url) }
        try validate(url)
        // Renew while access is held. A different bundle always creates its own bookmark.
        if stale || defaults.data(forKey: bookmarkKey) != data {
            defaults.set(try makeBookmark(url), forKey: bookmarkKey)
        }
        if !defaults.bool(forKey: enabledKey) { defaults.set(true, forKey: enabledKey) }
        return url
    }

    func acceptSelection(_ url: URL?) throws -> URL? {
        guard let url else { return nil }
        // An explicit panel URL in an unsandboxed process can already be accessible.
        let scope = beginAccess(url)
        defer { if scope { endAccess(url) } }
        try validate(url)
        let bookmark = try makeBookmark(url)
        defaults.set(bookmark, forKey: bookmarkKey)
        defaults.set(true, forKey: enabledKey)
        return url
    }
}

@MainActor final class CalendarCloudSync:ObservableObject {
    @Published var enabled=false
    @Published var busy=false
    @Published var status="未开启 iCloud 同步"
    @Published var folderName=""
    private weak var model:CalendarModel?
    private var folder:URL?
    private var journal=CalendarSyncJournal()
    private var timer:Timer?
    private var observers:[NSObjectProtocol]=[]
    private var epoch=UUID()
    private var ready=false
    private var applying=false
    private let journalURL=CalendarDataStore.localURL.deletingLastPathComponent().appendingPathComponent("sync-journal.json")
    private let folders = CalendarSyncFolders()
    private var folderPanel: NSOpenPanel?
    private var needsScope = true
    #if UNIFIED_DESK
    var canResume: Bool { !enabled && ready && folders.resumable != nil }

    func resume() {
        guard canResume, !busy, let data = folders.resumable else { return }
        do { activate(try folders.restore(data)) }
        catch {
            // Never open a plain resolution as the sync target, even if it is writable.
            chooseFolder(suggested: folders.suggestion(data))
        }
    }

    func stop() {
        ready = false
        epoch = UUID()
        folderPanel?.cancel(nil)
        folderPanel = nil
        folder = nil
        enabled = false
        busy = false
        timer?.invalidate()
        timer = nil
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
        model = nil
    }
    #endif
    func start(model:CalendarModel) {
        self.model=model
        do {
            if FileManager.default.fileExists(atPath:CalendarDataStore.localURL.path) {
                _ = try JSONDecoder().decode(CalendarUserData.self,from:Data(contentsOf:CalendarDataStore.localURL))
            }
            if FileManager.default.fileExists(atPath:journalURL.path) {
                let bytes=try Data(contentsOf:journalURL);guard bytes.count<8_000_000 else {throw SyncModelError.invalid}
                journal=try JSONDecoder().decode(CalendarSyncJournal.self,from:bytes)
                _ = try journal.document.validated()
                guard UUID(uuidString:journal.device) != nil else {throw SyncModelError.invalid}
            }
            ready=true;try capture()
        } catch {status="本地同步记录无法读取，已暂停同步；原数据保留。";return}
        if let data = folders.automatic {
            do { activate(try folders.restore(data)) }
            catch {
                folders.disable()
                status = "原文件夹授权已失效。请重新确认 iCloud 同步文件夹。"
            }
        }
        #if !UNIFIED_DESK
        timer=Timer.scheduledTimer(withTimeInterval:30,repeats:true) {[weak self] _ in Task {@MainActor in self?.sync()}}
        #endif
        observers.append(NotificationCenter.default.addObserver(forName:UserDefaults.didChangeNotification,object:UserDefaults.standard,queue:.main) {[weak self] _ in Task {@MainActor in self?.localChanged()}})
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) {[weak self] _ in Task {@MainActor in self?.sync()}})
    }
    private func activate(_ url: URL, needsScope: Bool = true) {
        epoch = UUID()
        folder = url
        self.needsScope = needsScope
        folderName = url.lastPathComponent
        enabled = true
        #if UNIFIED_DESK
        scheduleIfEnabled()
        #endif
        sync()
    }
    #if UNIFIED_DESK
    private func scheduleIfEnabled() {
        timer?.invalidate()
        timer = nil
        guard enabled, ready else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sync() }
        }
        timer?.tolerance = 5
    }
    #endif
    private func extras() throws ->[String:Data] {
        ["menu":try CalendarSyncDocument.bytes(MenuCustomization.load()),"popup":try CalendarSyncDocument.bytes(UserDefaults.standard.string(forKey:"statusPopover.style") ?? "glass")]
    }
    private func capture() throws {
        guard let model else {return}
        let before=try CalendarSyncDocument.bytes(journal)
        journal.capture(try CalendarSyncDocument.values(model.data,extras:extras()))
        let bytes=try CalendarSyncDocument.bytes(journal)
        if bytes != before {try persist()}
    }
    private func persist() throws {
        try FileManager.default.createDirectory(at:journalURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        try CalendarSyncDocument.bytes(journal).write(to:journalURL,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:journalURL.path)
    }
    func localChanged() {
        guard ready,!applying else {return}
        do {try capture()} catch {status="本地同步记录未保存，下次同步会重试"}
    }
    func chooseFolder(suggested: URL? = nil) {
        guard ready, !busy, folderPanel == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "选择 iCloud 云盘中的同步文件夹"
        panel.prompt = "确认并开启同步"
        panel.message = "请确认或选择 iCloud 云盘中的专用文件夹。确认后将合并生日、日程和显示设置。"
        if let suggested { panel.directoryURL = suggested }
        else if FileManager.default.fileExists(atPath: folders.drive.path) { panel.directoryURL = folders.drive }
        let token = epoch
        folderPanel = panel
        busy = true
        panel.begin { [weak self, weak panel] response in
            guard let self, let panel, self.folderPanel === panel else { return }
            self.folderPanel = nil
            self.busy = false
            guard self.ready, self.epoch == token else { return }
            do {
                guard let folder = try self.folders.acceptSelection(response == .OK ? panel.url : nil) else {
                    if !self.enabled { self.status = "已取消选择，未开启同步" }
                    return
                }
                self.activate(folder, needsScope: false)
            } catch {
                self.status = "请选择 iCloud 云盘内可读写的专用文件夹，并确认访问权限。"
            }
        }
    }
    func disable() {
        enabled=false;epoch=UUID();folder=nil;folders.disable()
        #if UNIFIED_DESK
        scheduleIfEnabled()
        #endif
        status="已停止同步，本机和云端记录均保留"
    }
    func sync() {
        guard ready,enabled,!busy,let folder,let model else {return}
        do {try capture()} catch {status="本地同步记录未保存，请重试";return}
        busy=true;status="正在检查 iCloud…"
        let token=epoch
        Task {
            defer { busy = false }
            guard ready, enabled, token == epoch else { return }
            let scope = folders.beginAccess(folder)
            defer { if scope { folders.endAccess(folder) } }
            guard scope || !needsScope else {
                disable()
                status = "无法访问原文件夹，已暂停同步。请重新确认 iCloud 同步文件夹。"
                return
            }
            do {
                try folders.validate(folder)
                let documents=try await Task.detached(priority:.utility) {try CalendarCloudIO.read(folder)}.value
                guard enabled,token==epoch else {return}
                try capture() // Preserve edits made while iCloud was downloading.
                var merged=journal.document
                for document in documents {try merged.merge(document)}
                let (data,preferences)=try merged.materialize(preserving:model.data)
                let menu=try preferences["menu"].map {try JSONDecoder().decode(MenuCustomization.self,from:$0)}
                let popup=try preferences["popup"].map {try JSONDecoder().decode(String.self,from:$0)}
                let changed=try CalendarSyncDocument.bytes(data) != CalendarSyncDocument.bytes(model.data)
                if changed {
                    let backup=journalURL.deletingLastPathComponent().appendingPathComponent("同步前备份",isDirectory:true)
                    try FileManager.default.createDirectory(at:backup,withIntermediateDirectories:true)
                    try CalendarDataStore.save(model.data,url:backup.appendingPathComponent(UUID().uuidString+".json"))
                }
                applying=true
                defer {applying=false}
                if changed {guard model.apply(data) else {throw CocoaError(.fileWriteUnknown)}}
                if let menu,menu != MenuCustomization.load() {menu.save()}
                if let popup,popup != UserDefaults.standard.string(forKey:"statusPopover.style") {UserDefaults.standard.set(popup,forKey:"statusPopover.style")}
                let previousJournal = try CalendarSyncDocument.bytes(journal)
                journal.document = merged
                journal.baseline = try CalendarSyncDocument.values(model.data, extras: extras())
                if try CalendarSyncDocument.bytes(journal) != previousJournal { try persist() }
                NotificationCenter.default.post(name:Notification.Name("CalendarSyncApplied"),object:nil)
                let outgoing=journal.document,device=journal.device
                try folders.validate(folder)
                let uploaded=try await Task.detached(priority:.utility) {try CalendarCloudIO.write(outgoing,device:device,folder:folder)}.value
                guard enabled,token==epoch else {return}
                status=uploaded ? "已与 iCloud 文件合并 · "+Date().formatted(date:.omitted,time:.shortened) : "已合并并保存，等待 iCloud 上传"
            } catch {
                guard enabled,token==epoch else {return}
                status="同步暂未完成，本地数据保留；请检查网络、iCloud 或同步文件后重试。"
            }
        }
    }
}

struct CalendarSyncSettings:View {
    @ObservedObject var sync:CalendarCloudSync
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Label("iCloud 多台 Mac 同步",systemImage:"icloud").font(.system(size:14,weight:.semibold))
            Text("同步生日、日程、配色和菜单栏设置；所有 Mac 选择同一个 iCloud 云盘文件夹。").font(.system(size:11)).foregroundStyle(.secondary)
            if sync.enabled {Text("文件夹："+sync.folderName).font(.system(size:11))}
            Text(sync.status).font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                #if UNIFIED_DESK
                if sync.canResume {
                    Button("沿用原文件夹并开启同步") { sync.resume() }.disabled(sync.busy)
                }
                #endif
                Button(sync.enabled ? "更换文件夹…" : "选择文件夹并开启…") {sync.chooseFolder()}.disabled(sync.busy)
                if sync.enabled {
                    Button(sync.busy ? "同步中…" : "立即同步") {sync.sync()}.disabled(sync.busy)
                    Button("停止同步") {sync.disable()}.disabled(sync.busy)
                }
            }
            Text("应用运行时每 30 秒检查。云端传输由 iCloud 决定；不会重复写入通讯录或系统日历。").font(.system(size:10)).foregroundStyle(.secondary)
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:10))
    }
}
