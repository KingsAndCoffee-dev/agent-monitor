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
    private let resources: ResourceStore
    private let accounts: Accounts
    private let defaults = UserDefaults.standard
    private let frameName = "AgentMonitorPanel"     // AppKit saves this frame in UserDefaults
    static let showNote = Notification.Name("local.agentmonitor.show")
    private let defaultSize = NSSize(width: 340, height: 360)
    private let detailedSizeKey = "detailedPanelSize"     // restored when Simple view is turned off
    private var panelIsSimple = false                     // the mode the window is sized for
    private var simpleTargetHeight: CGFloat?              // the height Simple view's content wants
    private var pendingFit: DispatchWorkItem?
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
        self.resources = ResourceStore()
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
        resources.onChange = { [weak self] in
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
            if Consent.isNeeded { Consent.ask() }
            self.observeSettings()
            if self.defaults.bool(forKey: "panelVisible") { self.setPanel(visible: true) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
    }

    /// Each publisher also delivers the current value, so this starts everything.
    private func observeSettings() {
        // @Published fires before the value is stored; receiving on the main
        // queue runs these after it is.
        settings.$refreshSeconds.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] seconds in
                guard let self else { return }
                self.store.start(every: seconds)
                self.accounts.schedule(every: seconds)
                if self.settings.showSystem { self.resources.start(every: seconds) }
            }
            .store(in: &subscriptions)
        settings.$showSystem.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] show in
                guard let self else { return }
                if show { self.resources.start(every: self.settings.refreshSeconds) }
                else { self.resources.stop() }
                self.updateIcon()
            }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: AppSettings.permissionsChanged).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.activity = JobActivity()
                self.store.start(every: self.settings.refreshSeconds)    // reads again, or clears
                self.accounts.refreshIfDue()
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
        settings.$showGrok.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.accounts.refreshIfDue() }
            .store(in: &subscriptions)
        settings.$readGrokBotCache.removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.accounts.resetGrok() }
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
        cancelSimpleHeightFit()
        Self.applySizeLimits(to: panel, simple: simple)
        // The height follows the content once SwiftUI has laid it out.
        resizePanel(to: simple ? NSSize(width: Theme.simpleWidth, height: panel.frame.height) : detailedSize())
    }

    private func detailedSize() -> NSSize {
        let saved = defaults.string(forKey: detailedSizeKey).map { NSSizeFromString($0) } ?? .zero
        return saved.width > 0 && saved.height > 0 ? saved : defaultSize
    }

    // The bottom edge follows Simple view's content after a short pause, then eases
    // into place, so a change reads as deliberate instead of a jump.
    private static let fitDelay: TimeInterval = 0.3             // content changed
    private static let fitDelayAfterDrag: TimeInterval = 0.8    // the user let go of an edge
    private static let fitDuration: TimeInterval = 0.4

    /// `overflow` is measured against the current height, so the target is fixed now:
    /// it stays right even if the panel moves before the fit runs.
    private func fitSimpleHeight(by overflow: CGFloat) {
        guard panelIsSimple else { return }
        simpleTargetHeight = panel.frame.height + overflow
        scheduleSimpleHeightFit(after: Self.fitDelay)
    }

    private func scheduleSimpleHeightFit(after delay: TimeInterval) {
        pendingFit?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.applySimpleHeightFit() }
        pendingFit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelSimpleHeightFit() {
        pendingFit?.cancel()
        pendingFit = nil
        simpleTargetHeight = nil
    }

    private func applySimpleHeightFit() {
        pendingFit = nil
        guard panelIsSimple, let target = simpleTargetHeight else { return }
        if panel.inLiveResize { return }    // retried when the drag ends
        guard abs(target - panel.frame.height) >= 1 else { return }
        simpleTargetHeight = nil
        resizePanel(to: NSSize(width: panel.frame.width, height: target), eased: true)
    }

    /// Keeps the top-left corner where it is. `eased` animates the change, unless
    /// Reduce Motion is on.
    private func resizePanel(to size: NSSize, eased: Bool = false) {
        let old = panel.frame
        let next = clamp(NSRect(x: old.minX, y: old.maxY - size.height, width: size.width, height: size.height))
        guard eased, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.setFrame(next, display: true)
            panel.saveFrame(usingName: frameName)
            return
        }
        let panel: NSPanel = self.panel, name = frameName
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.fitDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(next, display: true)
        }, completionHandler: {
            panel.saveFrame(usingName: name)
        })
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
        Self.applySizeLimits(to: p, simple: panelIsSimple)
        p.title = "Percolator Agent Monitor"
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
            fitHeight: { [weak self] overflow in self?.fitSimpleHeight(by: overflow) },
            quitGroup: { [weak self] group in self?.requestQuit(group) },
            restartGroup: { [weak self] group in self?.requestRestart(group) })
        // Restore the frame before SwiftUI is attached. Assigning an NSHostingView
        // as the content view and then calling setFrame/setContentSize during its
        // first layout is what logged layoutSubtreeIfNeeded recursion.
        var frame = NSRect(origin: .zero, size: size)
        if p.setFrameUsingName(frameName) { frame = p.frame }
        p.setFrame(clamp(frame), display: false)

        let host = HostView(rootView: RootView(store: store, resources: resources, settings: settings,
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
            .sink { [weak self] _ in self?.scheduleSimpleHeightFit(after: Self.fitDelayAfterDrag) }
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
        window.title = "Percolator Agent Monitor Settings"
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
        resizePanel(to: panelIsSimple ? NSSize(width: Theme.simpleWidth, height: panel.frame.height) : defaultSize)
    }

    /// Simple view: the width is fixed, so only the top and bottom edges resize.
    /// Detailed view: from `Theme.panelMin` up to one column wide. Height is free in both.
    private static func applySizeLimits(to panel: NSPanel, simple: Bool) {
        panel.minSize = simple ? Theme.simpleMin : Theme.panelMin
        panel.maxSize = NSSize(width: simple ? Theme.simpleWidth : Theme.panelMaxWidth,
                               height: .greatestFiniteMagnitude)
    }

    /// Keep the panel on a connected display. A saved frame can land on a
    /// display that is now asleep or unplugged, so the app looks like it died.
    private func clamp(_ frame: NSRect) -> NSRect {
        var frame = frame
        let v = NSScreen.screens.first(where: { $0.visibleFrame.intersects(frame) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 80, y: 80, width: defaultSize.width + 32, height: defaultSize.height + 32)
        let least = panelIsSimple ? Theme.simpleMin : Theme.panelMin
        // Simple view: its one width. Detailed: one column wide at most. Both: up to the screen tall.
        let widest = panelIsSimple ? Theme.simpleWidth : Theme.panelMaxWidth
        frame.size.width = min(max(frame.size.width, least.width), max(least.width, min(v.width, widest)))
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
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.title = " Percolator Agent Monitor"
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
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
        var lines = ["Percolator Agent Monitor: \(status.rawValue)" + (settings.simpleView ? " (Simple view)" : "")]
        if settings.showAntigravity { lines.append("Antigravity: \(store.agyStatus.rawValue)") }
        if settings.showClaude { lines.append("Claude Code: \(store.claudeStatus.rawValue)") }
        if settings.showSystem && resources.snapshot.memory.totalBytes > 0 {
            let m = resources.snapshot.memory, c = resources.snapshot.cpu
            lines.append("System (\(resources.snapshot.overallPressure.rawValue)): RAM \(Fmt.bytes(m.usedBytes))/\(Fmt.bytes(m.totalBytes)) · CPU \(Fmt.percent(c.totalPercent))")
        }
        let toolTip = lines.joined(separator: "\n")
        if toolTip != shownToolTip {
            shownToolTip = toolTip
            button.toolTip = toolTip
        }
        if let shownIcon, shownIcon == (status, state) { return }
        shownIcon = (status, state)
        button.image = MenuBarIcon.image(state, description: "Percolator Agent Monitor: \(status.rawValue), \(state.rawValue)")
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
        menu.addItem(withTitle: "Quit Percolator Agent Monitor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    // MARK: System Process Actions

    private func requestQuit(_ group: AppGroup) {
        guard group.canQuit else { return }
        if !settings.confirmProcessActions {
            applyQuit(group, force: false)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Quit \(group.displayName)?"
        alert.informativeText = "Using \(Fmt.bytes(group.totalFootprintBytes)) RAM across \(group.processCount) process(es). Unsaved work may be lost."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Force Quit")
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            applyQuit(group, force: false)
        } else if response == .alertThirdButtonReturn {
            applyQuit(group, force: true)
        }
    }

    private func applyQuit(_ group: AppGroup, force: Bool) {
        switch ProcessActions.quit(group, force: force) {
        case .ok(let msg), .failed(let msg):
            resources.showNotice(msg)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.resources.refreshNow()
        }
    }

    private func requestRestart(_ group: AppGroup) {
        guard group.canRestart else { return }
        if !settings.confirmProcessActions {
            applyRestart(group)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Restart \(group.displayName)?"
        alert.informativeText = "Closes \(group.displayName) (\(Fmt.bytes(group.totalFootprintBytes)) RAM) and relaunches it cleanly."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Restart")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            applyRestart(group)
        }
    }

    private func applyRestart(_ group: AppGroup) {
        resources.showNotice("Restarting \(group.displayName)…")
        ProcessActions.restart(group) { [weak self] result in
            switch result {
            case .ok(let msg), .failed(let msg):
                self?.resources.showNotice(msg)
            }
            self?.resources.refreshNow()
        }
    }
}
