import AppKit

public struct ToolModule:Identifiable,Codable {
    public let id, name, appName, symbol: String
    public static let all:[Self]=[
        .init(id:"local.homeatlas.LunarCalendar",name:"万年历",appName:"万年历",symbol:"calendar"),
        .init(id:"local.homeatlas.HomeEnergy",name:"家庭概览",appName:"家庭概览",symbol:"house.fill"),
        .init(id:"local.homeatlas.CodexResets",name:"重置监测",appName:"Codex 重置",symbol:"arrow.triangle.2.circlepath"),
        .init(id:"local.homeatlas.NikkiMonitor",name:"Nikki",appName:"Nikki 实时卡片",symbol:"wifi.router.fill"),
        .init(id:"local.homeatlas.FlClashMonitor",name:"VPN 监测",appName:"FlClash 实时卡片",symbol:"network"),
        .init(id:"local.homeatlas.MacVitals",name:"Mac 监测",appName:"Mac 实时监测",symbol:"desktopcomputer"),
        .init(id:"local.homeatlas.APIUsage",name:"API 用量",appName:"API用量卡片",symbol:"chart.bar.xaxis")]
}
public struct CardPlacement: Codable, Equatable {
    public var x, y, width, height: Double
    public init(_ r: NSRect) { x = r.minX; y = r.minY; width = r.width; height = r.height }
    public var rect: NSRect { NSRect(x:x, y:y, width:width, height:height) }
    public var valid: Bool {
        [x,y,width,height].allSatisfy { $0.isFinite } && (100...1000).contains(width)
            && (100...1000).contains(height) && abs(x)<100000 && abs(y)<100000
    }
}

public struct CardPresence: Codable, Equatable {
    public let id: String
    public var updated: Date
    public let visible: Bool
    public let size: String
    public let frame: CardPlacement
    public let glass: Bool?
    public let brightness, transparency, smallWidth: Double?

    public init(id: String, updated: Date, visible: Bool, size: String, frame: CardPlacement,
                glass: Bool? = nil, brightness: Double? = nil, transparency: Double? = nil,
                smallWidth: Double? = nil) {
        self.id = id
        self.updated = updated
        self.visible = visible
        self.size = size
        self.frame = frame
        self.glass = glass
        self.brightness = brightness
        self.transparency = transparency
        self.smallWidth = smallWidth
    }

    public func sameLayout(as other: Self) -> Bool {
        var normalized = self
        normalized.updated = other.updated
        return normalized == other
    }
}

public struct GridPreferences: Codable {
    public var snap = false, automatic = false
    public var anchorX: Double?, anchorTop: Double?
    public var screenID: UInt32?
    public init() {}
    public static let folder: URL = {
        #if TOOLBOX_TESTING
        return URL(fileURLWithPath: ProcessInfo.processInfo.environment["TOOLBOX_TEST_ROOT"]!)
        #else
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/HomeAtlasToolbox")
        #endif
    }()
    public static func read()->Self {(try? JSONDecoder().decode(Self.self,from:Data(contentsOf:folder.appendingPathComponent("grid.json")))) ?? Self()}
    public func save(){try? FileManager.default.createDirectory(at:Self.folder,withIntermediateDirectories:true);if let d=try? JSONEncoder().encode(self){try? d.write(to:Self.folder.appendingPathComponent("grid.json"),options:.atomic)}}
}
/// Pack the actual card sizes, preserving order. Two 164 pt cards share a 344 pt lane.
public enum CardGrid {
    public static func pack(_ sizes:[String:NSSize],order:[String],area:NSRect,anchor:NSPoint,gap:CGFloat=16,obstacles:[NSRect]=[])->[String:NSRect] {
        let ids=order.filter{sizes[$0] != nil};guard !ids.isEmpty else{return [:]}
        let lane=max(344,ids.compactMap{sizes[$0]?.width}.max() ?? 344)
        var x=max(area.minX,min(anchor.x,area.maxX-lane));let firstX=x
        var columns=[firstX];var cx=firstX+lane+gap
        while cx+lane<=area.maxX {columns.append(cx);cx+=lane+gap}
        cx=firstX-lane-gap
        while cx>=area.minX {columns.append(cx);cx-=lane+gap}
        var columnIndex=0
        let top=max(area.minY,min(anchor.y,area.maxY));var y=top;var used:CGFloat=0;var rowHeight:CGFloat=0
        var result:[String:NSRect]=[:]
        for id in ids {
            guard let size=sizes[id],size.width>0,size.height>0,size.width<=area.width,size.height<=area.height else{continue}
            if used>0 && (used+size.width>lane+0.5) {y-=rowHeight+gap;used=0;rowHeight=0}
            if y-size.height<area.minY {
                columnIndex+=1
                guard columns.indices.contains(columnIndex) else{break}
                x=columns[columnIndex]
                y=area.maxY;used=0;rowHeight=0
            }
            var r=NSRect(x:x+used,y:y-size.height,width:size.width,height:size.height)
            // Unselected visible windows keep their positions and reserve space.
            // Each retry moves below a blocker or advances to the next column.
            while true {
                let blockers=obstacles.filter { r.insetBy(dx:-gap/2,dy:-gap/2).intersects($0.insetBy(dx:-gap/2,dy:-gap/2)) }
                if blockers.isEmpty { break }
                y=min(y,blockers.map(\.minY).min()!-gap);used=0;rowHeight=0
                if y-size.height<area.minY {
                    columnIndex+=1
                    guard columns.indices.contains(columnIndex) else{return result}
                    x=columns[columnIndex];y=area.maxY
                }
                r=NSRect(x:x+used,y:y-size.height,width:size.width,height:size.height)
            }
            result[id]=r;used+=size.width+gap;rowHeight=max(rowHeight,size.height)
        }
        return result
    }
    public static func snapped(_ rect:NSRect,area:NSRect,anchor:NSPoint)->NSRect {
        var r=rect;let step:CGFloat=180
        r.origin.x=anchor.x+((r.minX-anchor.x)/step).rounded()*step
        let top=anchor.y+((r.maxY-anchor.y)/step).rounded()*step;r.origin.y=top-r.height
        r.origin.x=max(area.minX,min(r.minX,area.maxX-r.width));r.origin.y=max(area.minY,min(r.minY,area.maxY-r.height));return r
    }
}

#if !UNIFIED_DESK
/// A card's position in the Toolbox layout, relative to the display's top-left.
public struct ToolboxPosition: Codable {
    let screen: String
    let left: Double
    let top: Double

    static func file(for id: String) -> URL {
        GridPreferences.folder.appendingPathComponent("positions").appendingPathComponent(id + ".json")
    }

    public static func read(_ id: String) -> Self? {
        guard let data = try? Data(contentsOf: file(for: id)),
              let position = try? JSONDecoder().decode(Self.self, from: data),
              position.left.isFinite, position.top.isFinite else { return nil }
        return position
    }

    func origin(size: NSSize, in area: NSRect) -> NSPoint? {
        guard size.width > 0, size.height > 0, size.width <= area.width,
              size.height <= area.height else { return nil }
        return NSPoint(x: min(max(area.minX + left, area.minX), area.maxX - size.width),
                       y: min(max(area.maxY - top - size.height, area.minY), area.maxY - size.height))
    }

    @MainActor static func screenKey(_ screen: NSScreen) -> String? {
        guard let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(display.uint32Value) else { return nil }
        return CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
    }

    @MainActor public static func save(_ frame: NSRect, for id: String) throws {
        guard CardPlacement(frame).valid,
              let display = NSScreen.screens.first(where: { $0.visibleFrame.contains(frame) }),
              let key = screenKey(display) else { throw CocoaError(.fileWriteInvalidFileName) }
        let area = display.visibleFrame
        let position = Self(screen: key, left: frame.minX - area.minX, top: area.maxY - frame.maxY)
        let destination = file(for: id)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(position).write(to: destination, options: .atomic)
    }
}

/// Managed cards use the Toolbox record even when its settings window is closed.
@MainActor public final class CardPositionController: NSObject {
    public static let shared = CardPositionController()
    private weak var panel: NSWindow?
    private var restoreWork: DispatchWorkItem?
    private var observing = false
    private var id: String { Bundle.main.bundleIdentifier ?? "" }
    public var managed: Bool { FileManager.default.fileExists(atPath: ToolboxPosition.file(for: id).path) }

    public func attach(_ window: NSWindow) {
        panel = window
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                name: NSApplication.didChangeScreenParametersNotification, object: nil)
        }
        if managed {
            window.setFrameAutosaveName("")
            window.alphaValue = 0
            restore(allowOtherDisplay: false)
            screensChanged()
        }
    }

    @objc private func screensChanged() {
        guard managed else { return }
        restoreWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.restore() }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    public func restore(allowOtherDisplay: Bool = true) {
        guard let panel, let saved = ToolboxPosition.read(id) else { return }
        panel.setFrameAutosaveName("")
        let screens = NSScreen.screens
        let preferred = screens.first { ToolboxPosition.screenKey($0) == saved.screen }
        let candidates = [preferred].compactMap { $0 } + (allowOtherDisplay ? screens : [])
        for screen in candidates {
            guard let origin = saved.origin(size: panel.frame.size, in: screen.visibleFrame) else { continue }
            if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
            panel.alphaValue = 1
            return
        }
    }

    public func saveUserMove(_ window: NSWindow?, legacyName: String, snap: Bool = false) {
        guard let window else { return }
        guard managed else { window.saveFrame(usingName: legacyName); return }
        var frame = window.frame
        let grid = GridPreferences.read()
        if snap, grid.snap, let area = window.screen?.visibleFrame {
            frame = CardGrid.snapped(frame, area: area,
                                     anchor: NSPoint(x: grid.anchorX ?? area.minX + 20, y: grid.anchorTop ?? area.maxY - 20))
        }
        if !place(window, frame: frame) { restore() }
    }

    @discardableResult
    public func place(_ window: NSWindow, frame: NSRect) -> Bool {
        do { try ToolboxPosition.save(frame, for: id) }
        catch { return false }
        restoreWork?.cancel()
        window.setFrameAutosaveName("")
        window.setFrame(frame, display: true)
        window.alphaValue = 1
        return true
    }
}
#endif
