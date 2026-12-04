import AppKit
import SwiftUI

@main
enum Main {
    @MainActor private static var delegate: AppDelegate?

    @MainActor static func main() {
        if CommandLine.arguments.contains("--selftest") { exit(SelfTest.run() ? 0 : 1) }
        // Login launch plus a manual launch should not give two icons.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains(where: { $0.processIdentifier != getpid() }) { exit(0) }
        let app = NSApplication.shared
        let d = AppDelegate()
        delegate = d
        app.delegate = d
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class MonitorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class HostView: NSHostingView<RootView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = Store()
    private let defaults = UserDefaults.standard
    private let frameName = "AgentMonitorPanel"     // AppKit saves this frame in UserDefaults
    private var panel: MonitorPanel!
    private var statusItem: NSStatusItem!
    private var shownStatus: RunStatus?

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["panelVisible": true, "pinned": true])
        makePanel()
        makeStatusItem()
        store.onChange = { [weak self] in self?.updateIcon() }   // always called on the main queue
        store.start()
        if defaults.bool(forKey: "panelVisible") { setPanel(visible: true) }
    }

    /// Opening the app again (Finder, Spotlight) shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        setPanel(visible: true)
        return false
    }

    private func makePanel() {
        let size = NSSize(width: 340, height: 300)
        let p = MonitorPanel(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        p.title = "Agent Monitor"
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let state = PanelState(pinned: defaults.bool(forKey: "pinned"))
        p.level = state.pinned ? .floating : .normal
        state.onPin = { [weak self, weak state] pinned in
            state?.pinned = pinned
            self?.panel.level = pinned ? .floating : .normal
            self?.defaults.set(pinned, forKey: "pinned")
        }
        state.onClose = { [weak self] in self?.setPanel(visible: false) }
        let host = HostView(rootView: RootView(store: store, panel: state))
        host.frame = NSRect(origin: .zero, size: size)
        p.contentView = host

        let restored = p.setFrameUsingName(frameName)
        p.setContentSize(size)
        let onScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(p.frame) }
        if !restored || !onScreen, let v = NSScreen.main?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: v.maxX - size.width - 16, y: v.maxY - size.height - 16))
        }
        p.setFrameAutosaveName(frameName)
        panel = p
    }

    private func setPanel(visible: Bool) {
        if visible { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
        defaults.set(visible, forKey: "panelVisible")
    }

    private func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateIcon()
    }

    private func updateIcon() {
        let status = store.overall
        guard status != shownStatus, let button = statusItem.button else { return }
        shownStatus = status
        let text = "Agent Monitor: \(status.rawValue)"
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(Theme.color(status))]))
        let image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: text)?
            .withSymbolConfiguration(config)
        image?.isTemplate = false
        button.image = image
        button.toolTip = text
    }

    @objc private func clicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp, let button = statusItem.button else {
            setPanel(visible: !panel.isVisible)
            return
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Quit Agent Monitor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }
}
