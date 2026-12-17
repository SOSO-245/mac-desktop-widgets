import ToolboxKit
import AppKit
import SwiftUI

private final class LiveCardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class LiveCardHostingView: NSHostingView<AnyView> {
    override var mouseDownCanMoveWindow: Bool { !CardPositionController.shared.managed }
}

private struct LiveDesktopRootView: View {
    @ObservedObject var card: LiveDesktopCard
    let refresh: () -> Void
    let content: (String, Bool, AnyView) -> AnyView

    @State private var dragStart: NSPoint?
    @State private var dragWindowStart: NSPoint?

    var body: some View {
        let controls = AnyView(
            HStack(spacing: 6) {
                Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                    .help("立即刷新")
                Button(action: { card.toggleLock() }) {
                    Image(systemName: card.locked ? "lock.fill" : "lock.open")
                }
                .foregroundStyle(card.locked ? Color.cyan : Color.mint)
                .help(card.locked ? "解锁位置" : "锁定位置")
            }
            .font(.system(size: 10))
            .buttonStyle(.plain)
            .focusEffectDisabled()
        )

        DesktopCardSurface(
            original: content(card.size, false, controls),
            plain: content(card.size, true, controls)
        )
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .containerShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .environment(\.colorScheme, .dark)
        .onChange(of: card.locked) { _, isLocked in
            if isLocked {
                dragStart = nil
                dragWindowStart = nil
            }
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 4)
                .onChanged { _ in
                    guard !card.locked, let panel = card.currentPanel else { return }
                    let mouse = NSEvent.mouseLocation
                    if dragStart == nil {
                        dragStart = mouse
                        dragWindowStart = panel.frame.origin
                    }
                    guard let start = dragStart, let origin = dragWindowStart else { return }
                    panel.setFrameOrigin(NSPoint(x: origin.x + mouse.x - start.x, y: origin.y + mouse.y - start.y))
                }
                .onEnded { _ in
                    guard dragStart != nil else { return }
                    dragStart = nil
                    dragWindowStart = nil
                    CardPositionController.shared.saveUserMove(card.currentPanel, legacyName: "LiveDesktopCard.Frame", snap: true)
                },
            including: card.locked ? .subviews : .all
        )
    }
}

@MainActor final class LiveDesktopCard: NSObject, ObservableObject {
    private var panel: LiveCardPanel?
    private var host: NSHostingView<AnyView>?
    var changed: (() -> Void)?
    private let prefs = UserDefaults.standard

    @Published private(set) var size: String
    @Published private(set) var locked: Bool
    @Published private(set) var hidden: Bool
    @Published private(set) var top: Bool

    var currentPanel: NSPanel? { panel }
    var visible: Bool { panel?.isVisible == true }
    var settingsContent: AnyView { AnyView(DesktopCardSettings(model: self)) }
    private var dimensions: NSSize { NSSize(width: size == "small" ? 164 : 344, height: size == "large" ? 344 : 164) }

    override init() {
        self.size = prefs.string(forKey: "desktopCard.size") ?? "medium"
        self.locked = prefs.bool(forKey: "desktopCard.locked")
        self.hidden = prefs.bool(forKey: "desktopCard.hidden")
        self.top = prefs.bool(forKey: "desktopCard.top")
        super.init()
    }

    func start(title: String, menu: NSMenu, refresh: @escaping () -> Void, content: @escaping (String, Bool, AnyView) -> AnyView) {
        let p = LiveCardPanel(
            contentRect: NSRect(origin: .zero, size: dimensions),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.title = title + " · 桌面卡片"
        p.identifier = NSUserInterfaceItemIdentifier("LiveDesktopCard")
        p.isMovable = !locked
        p.isMovableByWindowBackground = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        if !CardPositionController.shared.managed {
            p.setFrameAutosaveName("LiveDesktopCard.Frame")
            if !p.setFrameUsingName("LiveDesktopCard.Frame") { p.center() }
        }
        CardPositionController.shared.attach(p)
        panel = p

        // Mount the reactive SwiftUI root view once to avoid per-second view-tree recreation.
        let root = AnyView(LiveDesktopRootView(card: self, refresh: refresh, content: content))
        let h = LiveCardHostingView(rootView: root)
        p.contentView = h
        host = h
        resize()
        updateLevel()
        if !hidden { p.orderFrontRegardless() }
    }

    func update() {
        // State-driven SwiftUI updates handle content rendering without replacing rootView.
    }

    private func resize() {
        guard let panel else { return }
        var frame = panel.frame
        frame.origin.y = frame.maxY - dimensions.height
        frame.size = dimensions
        if let area = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            frame.origin.x = max(area.minX, min(frame.minX, area.maxX - frame.width))
            frame.origin.y = max(area.minY, min(frame.minY, area.maxY - frame.height))
        }
        panel.setFrame(frame, display: true)
        if CardPositionController.shared.managed {
            if panel.alphaValue > 0 { CardPositionController.shared.restore() }
        } else {
            panel.saveFrame(usingName: "LiveDesktopCard.Frame")
        }
    }

    func setSize(_ value: String) {
        guard ["small", "medium", "large"].contains(value), value != size else { return }
        prefs.set(value, forKey: "desktopCard.size")
        size = value
        resize()
    }

    func setHidden(_ value: Bool) {
        guard value != hidden else { return }
        prefs.set(value, forKey: "desktopCard.hidden")
        hidden = value
        if value { panel?.orderOut(nil) } else { panel?.orderFrontRegardless() }
        changed?()
    }

    func setLocked(_ value: Bool) {
        guard value != locked else { return }
        prefs.set(value, forKey: "desktopCard.locked")
        locked = value
        panel?.isMovable = !value
    }

    func setTop(_ value: Bool) {
        guard value != top else { return }
        prefs.set(value, forKey: "desktopCard.top")
        top = value
        updateLevel()
    }

    func toggleLock() { setLocked(!locked) }

    private func updateLevel() {
        panel?.level = top ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    func center() {
        panel?.center()
        CardPositionController.shared.saveUserMove(panel, legacyName: "LiveDesktopCard.Frame")
    }
}

private struct DesktopCardSettings: View {
    @ObservedObject var model: LiveDesktopCard
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Toggle("显示桌面卡片", isOn: Binding(get: { !model.hidden }, set: { model.setHidden(!$0) }))
            Picker("卡片尺寸", selection: Binding(get: { model.size }, set: { model.setSize($0) })) {
                Text("小号").tag("small"); Text("中号").tag("medium"); Text("大号").tag("large")
            }.pickerStyle(.segmented)
            Toggle("锁定位置", isOn: Binding(get: { model.locked }, set: { model.setLocked($0) }))
            Toggle("置于其他窗口上方", isOn: Binding(get: { model.top }, set: { model.setTop($0) }))
            Button("移到屏幕中央") { model.center() }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
