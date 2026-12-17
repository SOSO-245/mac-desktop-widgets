#if UNIFIED_DESK
import AppKit
import SwiftUI
import DeskCore

/// API 的业务数据由原 Store 管理，面板、拖动、更新和登录项由宿主管理。
@MainActor public func makeCard(_ context: DeskContext) -> DeskCard {
    let card = DeskCard()
    let module = APIModule(context)
    card.start = { module.start() }
    card.stop = { module.stop() }
    card.view = { module.content() }
    card.settings = { module.settings() }
    card.refresh = { module.store?.requestRefresh(manual: true) }
    card.status = { module.status }
    card.condition = {
        guard let states = module.store?.access.values, !states.isEmpty else { return .waiting }
        if module.store?.siliconNeedsLogin == true { return .needsAccess }
        if states.contains(where: { $0.retry }) { return .needsAccess }
        if states.contains(.checking) { return .waiting }
        return states.contains(.ready) ? .active : .needsSetup
    }
    return card
}

@MainActor private final class APIModule {
    let context: DeskContext
    private(set) var store: Store?
    private var running = false

    init(_ context: DeskContext) {
        self.context = context
        // 首帧在 start 之前绘制，先装入已有数值缓存，尚不请求凭据或联网。
        store = Store(preview: context.preview, defaults: context.defaults)
    }

    func start() {
        guard !running else { return }
        running = true
        if store == nil { store = Store(preview: context.preview, defaults: context.defaults) }
        guard let store, !context.preview else { return }
        store.onChange = { [weak context] in context?.invalidate() }
        store.start()
    }

    func stop() {
        running = false
        store?.stopHosted()
        store = nil
    }

    func content() -> AnyView {
        guard let store else { return AnyView(EmptyView()) }
        let card = Card(store: store, size: context.size, desktop: true,
                        refresh: { [weak store] in store?.requestRefresh(manual: true) },
                        lock: { [weak context] in context?.toggleLock() },
                        settings: { [weak context] in context?.showSettings() },
                        locked: context.locked, glass: context.glass,
                        brightness: context.brightness, transparency: context.transparency)
        return AnyView(card.defaultAppStorage(store.defaults).allowsHitTesting(!context.preview))
    }

    func settings() -> AnyView {
        guard let store else { return AnyView(EmptyView()) }
        if context.preview {
            return AnyView(GroupBox("API 用量 · 示例数据") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("OpenAI · " + store.costText)
                    Text("Gemini · " + store.geminiPrimary)
                    Text("DeepSeek · " + store.balanceText)
                    Text("硅基流动 · " + (store.displayedSilicon.siliconBalance.map { money($0.value.amount, $0.value.currency) } ?? "—"))
                    Text("预览使用示例数据，不读取连接信息。").foregroundStyle(.secondary)
                }.padding().frame(maxWidth: .infinity, alignment: .leading)
            })
        }
        return AnyView(SettingsPanel(store: store, changed: { [weak context] in
            context?.invalidate()
        }).defaultAppStorage(store.defaults))
    }

    var status: String {
        guard let store else { return "API" }
        let selection = context.preview ? "openai" : store.defaults.string(forKey: "selection")
        switch selection {
        case "gemini": return "Gemini " + store.geminiTitle + " " + store.geminiPrimary
        case "deepseek": return "DeepSeek · " + store.balanceText
        case "tokens": return "API · " + (store.snapshot.usage.map { compact($0.value.total) + " Token" } ?? "—")
        default: return "API · " + store.costText
        }
    }
}

/// 只监听外部余额导入工具的原子替换。监视目录而非被替换的 inode。
@MainActor final class StudioImportWatcher {
    private var watch: DispatchSourceFileSystemObject?
    private var identity: Identity?
    private struct Identity: Equatable {
        let inode: UInt64
        let modified: timespec
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.inode == rhs.inode && lhs.modified.tv_sec == rhs.modified.tv_sec &&
            lhs.modified.tv_nsec == rhs.modified.tv_nsec
        }
        init?(_ url: URL) {
            var metadata = stat()
            guard lstat(url.path, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else { return nil }
            inode = metadata.st_ino
            modified = metadata.st_mtimespec
        }
    }

    private var token = 0

    func start(folder: URL, changed: @escaping @MainActor () -> Void) {
        guard watch == nil else { return }
        let importing = folder.appendingPathComponent("studio-balances.json")
        identity = Identity(importing)
        observe(folder: folder, importing: importing, changed: changed)
    }

    private func observe(folder: URL, importing: URL, changed: @escaping @MainActor () -> Void) {
        watch?.cancel()
        watch = nil
        token &+= 1
        let thisWatch = token
        // 首次启动时 APIUsageCard 可能尚未创建。只监听其父目录直到首次导入。
        let flags = O_EVTONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY
        let folderFD = open(folder.path, flags)
        let watchingParent = folderFD < 0
        let fd = watchingParent ? open(folder.deletingLastPathComponent().path, flags) : folderFD
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            guard let self, self.token == thisWatch, let current = self.watch else { return }
            let moved = !current.data.intersection([.rename, .delete]).isEmpty
            if moved || (watchingParent && FileManager.default.fileExists(atPath: folder.path)) {
                self.observe(folder: folder, importing: importing, changed: changed)
            }
            self.notifyIfChanged(importing, changed: changed)
        }
        watch = source
        source.resume()
        notifyIfChanged(importing, changed: changed)
    }

    private func notifyIfChanged(_ file: URL, changed: @MainActor () -> Void) {
        let newValue = Identity(file)
        guard identity != newValue else { return }
        identity = newValue
        if newValue != nil { changed() }
    }

    func stop() { token &+= 1; watch?.cancel(); watch = nil }
    deinit { watch?.cancel() }
}
#endif
