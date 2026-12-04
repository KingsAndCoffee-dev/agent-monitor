import AppKit

/// The app is normally an accessory (no Dock icon). While the Settings window is
/// open it becomes a regular app so copy, paste and focus work.
@MainActor
final class Windows: NSObject {
    static let shared = Windows()
    private var open: [NSWindow] = []
    var onAllClosed: () -> Void = {}

    func show(_ window: NSWindow) {
        if !open.contains(window) {
            open.append(window)
            NotificationCenter.default.addObserver(
                self, selector: #selector(willClose), name: NSWindow.willCloseNotification, object: window)
        }
        NSApp.setActivationPolicy(.regular)
        // Activation only takes effect after the policy change has been processed.
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    func focusAll() {
        guard !open.isEmpty else { return }
        NSApp.activate(ignoringOtherApps: true)
        open.forEach { $0.makeKeyAndOrderFront(nil) }
    }

    /// Keeps these windows from opening underneath a pinned panel.
    func setFloating(_ floating: Bool) {
        open.forEach { $0.level = floating ? .floating : .normal }
    }

    @objc private func willClose(_ note: Notification) {
        guard let window = note.object as? NSWindow else { return }
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: window)
        open.removeAll { $0 === window }
        DispatchQueue.main.async {
            guard self.open.isEmpty else { return }
            NSApp.setActivationPolicy(.accessory)
            self.onAllClosed()
        }
    }

    /// Without an Edit menu, Command-C, V, X and A do nothing in a text field.
    static func mainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        submenu("Agent Monitor", [("Quit Agent Monitor", #selector(NSApplication.terminate(_:)), "q")])
        submenu("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"),
                         ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                         ("Paste", #selector(NSText.paste(_:)), "v"),
                         ("Select All", #selector(NSText.selectAll(_:)), "a")])
        submenu("Window", [("Close", #selector(NSWindow.performClose(_:)), "w"),
                           ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        return main
    }
}
