import AppKit

extension AppUpdater {
    func attach(to status: NSStatusItem, menu: NSMenu) {
        addMenu(to: menu)
        attach(to: status)
    }
    func addMenu(to menu: NSMenu) {
        AppSettingsController.shared.installMenuItem(in: menu)
    }
}
