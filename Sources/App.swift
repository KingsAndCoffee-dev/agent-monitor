import AppKit
import Combine
import SwiftUI

@main
enum Main {
    @MainActor private static var delegate: AppDelegate?

    @MainActor static func main() {
        if CommandLine.arguments.contains("--selftest") { exit(SelfTest.run() ? 0 : 1) }
        // Login launch plus a manual launch should not give two icons.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains(where: { $0.processIdentifier != getpid() }) {
            // Asking the running copy to show the panel avoids a second icon
            // and an immediate exit that looks like a crash in Finder.
            DistributedNotificationCenter.default().post(name: AppDelegate.showNote, object: id)
            exit(0)
        }
        let app = NSApplication.shared
        let d = AppDelegate()
        delegate = d
        app.delegate = d
        app.setActivationPolicy(.regular)   // permanent Dock icon: ring and failure bounce always show
        app.run()
    }
}

final class MonitorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class HostView: NSHostingView<RootView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings: AppSettings
    private let store: Store
    private let accounts: Accounts
    private let defaults = UserDefaults.standard
    private let frameName = "AgentMonitorPanel"     // AppKit saves this frame in UserDefaults
    static let showNote = Notification.Name("local.agentmonitor.show")
    private let defaultSize = NSSize(width: 340, height: 360)
    private let simpleWidth: CGFloat = 280
    private let detailedSizeKey = "detailedPanelSize"     // restored when Simple view is turned off
    private var panelIsSimple = false                     // the mode the window is sized for
    private var latestSimpleOverflow: CGFloat = 0         // applied when not live-resizing below 1400 pt
    private var panel: MonitorPanel!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var shownIcon: (status: RunStatus, state: IconState)?
    private var shownToolTip: String?
    private var activity = JobActivity()
    private var failures = FailureTracker(since: Date())
    private let dockProgress = DockProgress()
    private var attentionRequest: Int?
    private var subscriptions: Set<AnyCancellable> = []

    override init() {
        let settings = AppSettings()
        self.settings = settings
        let store = Store(settings: settings)
        self.store = store
        accounts = Accounts(settings: settings, store: store)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["panelVisible": true])
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(showFromNote), name: Self.showNote, object: Bundle.main.bundleIdentifier)
        NSApp.mainMenu = Windows.mainMenu()
        makePanel()
        makeStatusItem()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        store.onChange = { [weak self] in               // always called on the main queue
            self?.alertNewFailures()
            self?.updateIcon()
        }
        Windows.shared.onAllClosed = { [weak self] in
            guard let self, self.defaults.bool(forKey: "panelVisible") else { return }
            self.panel.orderFrontRegardless()
        }
        // Defer start and the first show so SwiftUI can finish its initial
        // layout. Doing setFrame/store updates in this method re-entered layout.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.observeSettings()
            if self.defaults.bool(forKey: "panelVisible") { self.setPanel(visible: true) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        accounts.stopLogin()
    }

    /// Each publisher also delivers the current value, so this starts everything.
    private func observeSettings() {
        // @Published fires before the value is stored; receiving on the main
        // queue runs these after it is.
        settings.$refreshSeconds.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] seconds in
                self?.store.start(every: seconds)
                self?.accounts.schedule(every: seconds)
            }
            .store(in: &subscriptions)
        settings.$pinned.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] pinned in
                self?.panel.level = pinned ? .floating : .normal
                Windows.shared.setFloating(pinned)
            }
            .store(in: &subscriptions)
        settings.$showAntigravity.combineLatest(settings.$showClaude).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.activity = JobActivity()      // hiding an agent is not its jobs finishing
                self?.updateIcon()
                self?.accounts.refreshIfDue()
            }
            .store(in: &subscriptions)
        settings.$simpleView.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] simple in
                self?.applyViewMode(simple)
                self?.updateIcon()
            }
            .store(in: &subscriptions)
    }

    // MARK: Simple view

    private func applyViewMode(_ simple: Bool) {
        guard simple != panelIsSimple else { return }
        if simple { defaults.set(NSStringFromSize(panel.frame.size), forKey: detailedSizeKey) }
        panelIsSimple = simple
        latestSimpleOverflow = 0
        panel.minSize = simple ? Theme.simpleMin : Theme.panelMin
        // The height follows the content once SwiftUI has laid it out.
        resizePanel(to: simple ? NSSize(width: simpleWidth, height: panel.frame.height) : detailedSize())
    }

    private func detailedSize() -> NSSize {
        let saved = defaults.string(forKey: detailedSizeKey).map { NSSizeFromString($0) } ?? .zero
        return saved.width > 0 && saved.height > 0 ? saved : defaultSize
    }

    private func fitSimpleHeight(by overflow: CGFloat) {
        latestSimpleOverflow = overflow
        // Not during SwiftUI's layout pass, which would re-enter it.
        DispatchQueue.main.async { [weak self] in
            self?.applySimpleHeightFit()
        }
    }

    private func applySimpleHeightFit() {
        guard panelIsSimple, panel.frame.width < Theme.wideSplitWidth else {
            latestSimpleOverflow = 0
            return
        }
        guard !panel.inLiveResize, abs(latestSimpleOverflow) >= 1 else { return }
        let overflow = latestSimpleOverflow
        latestSimpleOverflow = 0
        resizePanel(to: NSSize(width: panel.frame.width,
                               height: panel.frame.height + overflow))
    }

    /// Keeps the top-left corner where it is.
    private func resizePanel(to size: NSSize) {
        let old = panel.frame
        let next = NSRect(x: old.minX, y: old.maxY - size.height, width: size.width, height: size.height)
        panel.setFrame(clamp(next), display: true)
        panel.saveFrame(usingName: frameName)
    }

    /// Opening the app again (Finder, Spotlight, Dock) shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        setPanel(visible: true)
        Windows.shared.focusAll()
        return false
    }

    private func makePanel() {
        let size = defaultSize
        // Titled + a transparent title bar keeps native edge-resize, without
        // traffic lights (we already have close and pin in the header).
        let p = MonitorPanel(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true
        panelIsSimple = settings.simpleView
        p.minSize = panelIsSimple ? Theme.simpleMin : Theme.panelMin
        p.title = "Agent Monitor"
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.level = settings.pinned ? .floating : .normal

        let actions = PanelActions(
            close: { [weak self] in self?.setPanel(visible: false) },
            openSettings: { [weak self] in self?.openSettings() },
            fitHeight: { [weak self] overflow in self?.fitSimpleHeight(by: overflow) })
        // Restore the frame before SwiftUI is attached. Assigning an NSHostingView
        // as the content view and then calling setFrame/setContentSize during its
        // first layout is what logged layoutSubtreeIfNeeded recursion.
        var frame = NSRect(origin: .zero, size: size)
        if p.setFrameUsingName(frameName) { frame = p.frame }
        p.setFrame(clamp(frame), display: false)

        let host = HostView(rootView: RootView(store: store, settings: settings,
                                               accounts: accounts, actions: actions,
                                               initialWidth: p.frame.width))
        host.sizingOptions = []
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.autoresizingMask = [.width, .height]
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        p.contentView = container
        p.setFrameAutosaveName(frameName)
        NotificationCenter.default.publisher(for: NSWindow.didEndLiveResizeNotification, object: p)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applySimpleHeightFit() }
            .store(in: &subscriptions)
        panel = p
    }

    private func openSettings() {
        settings.syncLaunchAtLogin()
        accounts.refreshIfDue(evenIfHidden: true)
        let window = settingsWindow ?? makeSettingsWindow()
        settingsWindow = window
        window.level = settings.pinned ? .floating : .normal
        Windows.shared.show(window)
        DispatchQueue.main.async { [weak self] in self?.dockProgress.redraw() }
    }

    private func makeSettingsWindow() -> NSWindow {
        let size = NSSize(width: 400, height: 560)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Agent Monitor Settings"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarSeparatorStyle = .none
        window.contentMinSize = Theme.settingsMin
        let host = NSHostingView(rootView: SettingsView(
            settings: settings, accounts: accounts, resetSize: { [weak self] in self?.resetPanelSize() },
            signOutClaude: { [weak self] in self?.confirmClaudeSignOut() }))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.center()
        return window
    }

    private func confirmClaudeSignOut() {
        guard let window = settingsWindow else { return }
        let alert = NSAlert()
        alert.messageText = "Sign Claude Code out on this Mac?"
        alert.informativeText = "This runs `claude auth logout`. Claude Code in Terminal and anything else "
            + "that uses this sign-in will be signed out too."
        alert.addButton(withTitle: "Cancel")        // first, so Return does not sign out
        alert.addButton(withTitle: "Sign Out")
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertSecondButtonReturn { self?.accounts.signOutClaude() }
        }
    }

    /// Restores the default size, keeping the top-left corner where it is.
    private func resetPanelSize() {
        defaults.removeObject(forKey: detailedSizeKey)
        resizePanel(to: panelIsSimple ? NSSize(width: simpleWidth, height: panel.frame.height) : defaultSize)
    }

    /// Keep the panel on a connected display. A saved frame can land on a
    /// display that is now asleep or unplugged, so the app looks like it died.
    private func clamp(_ frame: NSRect) -> NSRect {
        var frame = frame
        let v = NSScreen.screens.first(where: { $0.visibleFrame.intersects(frame) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 80, y: 80, width: defaultSize.width + 32, height: defaultSize.height + 32)
        let least = panelIsSimple ? Theme.simpleMin : Theme.panelMin
        // Up to the whole visible screen, so a maximized panel keeps its size.
        frame.size.width = min(max(frame.size.width, least.width), max(least.width, v.width))
        frame.size.height = min(max(frame.size.height, least.height), max(least.height, v.height))
        if frame.maxX > v.maxX { frame.origin.x = v.maxX - frame.width }
        if frame.maxY > v.maxY { frame.origin.y = v.maxY - frame.height }
        if frame.minX < v.minX { frame.origin.x = v.minX }
        if frame.minY < v.minY { frame.origin.y = v.minY }
        return frame
    }

    private func setPanel(visible: Bool) {
        if visible {
            let next = clamp(panel.frame)
            if !NSEqualRects(next, panel.frame) { panel.setFrame(next, display: false) }
            panel.orderFrontRegardless()
            if let request = attentionRequest {
                NSApp.cancelUserAttentionRequest(request)
                attentionRequest = nil
            }
        } else {
            panel.orderOut(nil)
        }
        defaults.set(visible, forKey: "panelVisible")
    }

    @objc private func showFromNote(_ notification: Notification) {
        setPanel(visible: true)
    }

    private func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateIcon()
    }

    /// Only failures ask for attention, never successes or warnings.
    private func alertNewFailures() {
        let new = failures.newFailures(in: FailureTracker.outcomes(agy: store.agy, claude: store.claude))
        // Hidden agents are still tracked, so showing one later does not replay its failures.
        let shown = new.contains { $0.agent == .antigravity ? settings.showAntigravity : settings.showClaude }
        if shown { attentionRequest = NSApp.requestUserAttention(.informationalRequest) }
    }

    @objc private func displayOptionsChanged(_ notification: Notification) {
        updateIcon()
    }

    /// The menu-bar cup, its tooltip and the Dock ring.
    private func updateIcon() {
        let status = store.overall
        guard let button = statusItem?.button else { return }
        let now = Date()
        let snapshot = ProjectMonitor.analyze(agy: store.agy, claude: store.claude, now: now,
                                              showAntigravity: settings.showAntigravity,
                                              showClaude: settings.showClaude)
        if activity.update(active: JobActivity.activeIDs(in: snapshot), now: now) {
            // "Done" must end on time even if the next refresh is further off.
            DispatchQueue.main.asyncAfter(deadline: .now() + JobActivity.doneDuration + 0.1) { [weak self] in
                self?.updateIcon()
            }
        }
        let state = activity.iconState(now: now)
        dockProgress.set(fraction: activity.dockFraction(now: now))
        MenuBarIcon.setPulsing(state == .running && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                               on: button)
        var lines = ["Agent Monitor: \(status.rawValue)" + (settings.simpleView ? " (Simple view)" : "")]
        if settings.showAntigravity { lines.append("Antigravity: \(store.agyStatus.rawValue)") }
        if settings.showClaude { lines.append("Claude Code: \(store.claudeStatus.rawValue)") }
        let toolTip = lines.joined(separator: "\n")
        if toolTip != shownToolTip {
            shownToolTip = toolTip
            button.toolTip = toolTip
        }
        if let shownIcon, shownIcon == (status, state) { return }
        shownIcon = (status, state)
        button.image = MenuBarIcon.image(state, description: "Agent Monitor: \(status.rawValue), \(state.rawValue)")
        // Problems keep their colour; otherwise the menu bar picks the tint.
        let isProblem = status == .error || status == .notSignedIn
        button.contentTintColor = isProblem ? NSColor(Theme.color(status)) : nil
    }

    @objc private func clicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp, let button = statusItem.button else {
            let offScreen = !NSScreen.screens.contains { $0.visibleFrame.intersects(panel.frame) }
            setPanel(visible: offScreen || !panel.isVisible)
            return
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Quit Agent Monitor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }
}
