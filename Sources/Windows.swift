import AppKit
import WebKit

/// The app is normally an accessory (no Dock icon). While a Settings or sign-in
/// window is open it becomes a regular app so typing, paste and focus work.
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

    /// Without an Edit menu, Command-C, V, X and A do nothing in a text field or web page.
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

/// One provider's sign-in page in its own window, plus any popups it opens.
/// The app looks at the address to see when sign-in has finished. Login forms are
/// handled only by `LoginAutofill`, and credentials are never logged.
@MainActor
final class SignInController: NSObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    var onSignedIn: () -> Void = {}
    var onError: (String) -> Void = { _ in }
    var onClose: () -> Void = {}

    @MainActor private final class Page {
        let view: WKWebView
        let window: NSWindow
        let address = NSTextField(labelWithString: "")
        var observer: NSKeyValueObservation?
        let fillButton = NSButton(title: "Fill saved login", target: nil, action: nil)
        var form: LoginForm?
        var accounts: [String] = []
        init(view: WKWebView, window: NSWindow) {
            self.view = view
            self.window = window
        }
    }

    private let config: WebProviderConfig
    private var main: Page?
    private var popups: [Page] = []
    private var finished = false
    private let autofill = LoginAutofill()
    private var contentController: WKUserContentController?
    private var awaitingPrompt = false      // signed in, but the save sheet is still open

    init(config: WebProviderConfig) {
        self.config = config
    }

    func open() {
        // These additions are for sign-in windows only, not the hidden usage reader.
        let configuration = WebSession.configuration(config)
        let content = configuration.userContentController
        contentController = content
        autofill.install(in: content)
        autofill.sheetWindow = { [weak self] in self?.main?.window }
        autofill.onForm = { [weak self] view, form in self?.show(form, in: view) }
        autofill.onPromptDone = { [weak self] in
            guard let self, self.awaitingPrompt else { return }
            self.awaitingPrompt = false
            self.onSignedIn()
        }
        let page = makePage(configuration, size: NSSize(width: 520, height: 700))
        main = page
        // Single-page apps change the address without a navigation, so watch the property.
        page.observer = page.view.observe(\.url, options: [.new]) { [weak self, weak page] _, _ in
            Task { @MainActor in
                guard let self, let page else { return }
                self.showHost(page)
                self.checkSignedIn()
            }
        }
        Windows.shared.show(page.window)
        // Load only once the block list is in place.
        OneTapBlock.install(in: content) { [weak self] in
            guard let self, !self.finished, let view = self.main?.view else { return }
            view.load(URLRequest(url: self.config.signInURL))
        }
    }

    func focus() {
        guard let main else { return }
        Windows.shared.show(main.window)
        popups.forEach { Windows.shared.show($0.window) }
    }

    func close() {
        finished = true
        dropPrompt()
        popups.map(\.window).forEach { $0.close() }
        main?.window.close()
    }

    private func makePage(_ configuration: WKWebViewConfiguration, size: NSSize) -> Page {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Sign in to \(config.provider.title)"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.titlebarSeparatorStyle = .none

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.customUserAgent = WebSession.userAgent
        view.navigationDelegate = self
        view.uiDelegate = self
        let page = Page(view: view, window: window)

        // The host line lets the user check where they are typing.
        page.address.font = .systemFont(ofSize: 11)
        page.address.textColor = .secondaryLabelColor
        page.address.lineBreakMode = .byTruncatingTail
        page.address.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Frosted strip behind the address line. It follows the system appearance, as the label does.
        let content = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        content.material = .underWindowBackground
        content.blendingMode = .behindWindow
        content.state = .active
        let bar = page.address
        bar.frame = NSRect(x: 8, y: size.height - 20, width: size.width - 152, height: 16)
        bar.autoresizingMask = [.width, .minYMargin]
        view.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height - 24)
        view.autoresizingMask = [.width, .height]
        let fill = page.fillButton
        fill.bezelStyle = .rounded
        fill.controlSize = .small
        fill.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        fill.frame = NSRect(x: size.width - 138, y: size.height - 23, width: 134, height: 22)
        fill.autoresizingMask = [.minXMargin, .minYMargin]
        fill.target = self
        fill.action = #selector(fillClicked(_:))
        fill.isHidden = true
        content.addSubview(bar)
        content.addSubview(fill)
        content.addSubview(view)
        window.contentView = content
        window.center()
        return page
    }

    private func page(for view: WKWebView) -> Page? {
        main?.view === view ? main : popups.first { $0.view === view }
    }

    private func showHost(_ page: Page) {
        guard let url = page.view.url, let host = url.host else { return }
        page.address.stringValue = "\(url.scheme == "https" ? "Secure" : "NOT SECURE"): \(host)"
    }

    private func checkSignedIn() {
        guard !finished, let url = main?.view.url, config.isSignedInURL(url) else { return }
        // Give the page a moment to finish storing its session, then confirm the address held.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.finished, let url = self.main?.view.url,
                  self.config.isSignedInURL(url) else { return }
            self.finished = true
            // Closing now would take the save sheet with it.
            if self.autofill.isPrompting {
                self.awaitingPrompt = true
            } else {
                self.onSignedIn()
            }
        }
    }

    // MARK: Saved logins

    private func show(_ form: LoginForm, in view: WKWebView) {
        guard let page = page(for: view) else { return }
        page.form = form
        page.accounts = autofill.accounts(for: form)
        page.fillButton.isHidden = page.accounts.isEmpty
    }

    private func hideFill(_ page: Page) {
        page.form = nil
        page.accounts = []
        page.fillButton.isHidden = true
    }

    @objc private func fillClicked(_ sender: NSButton) {
        guard let page = ([main].compactMap { $0 } + popups).first(where: { $0.fillButton === sender }),
              let form = page.form, page.view.url?.host == form.host else { return }
        if page.accounts.count == 1 {
            autofill.fill(page.accounts[0], form: form, in: page.view)
            return
        }
        let menu = NSMenu()
        for account in page.accounts {
            let item = menu.addItem(withTitle: account, action: #selector(accountPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = page
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func accountPicked(_ item: NSMenuItem) {
        guard let page = item.representedObject as? Page, let form = page.form,
              page.view.url?.host == form.host else { return }
        autofill.fill(item.title, form: form, in: page.view)
    }

    private func dropPrompt() {
        awaitingPrompt = false
        autofill.onPromptDone = {}
        autofill.cancel()
    }

    // MARK: Navigation and popups

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let page = page(for: webView) { hideFill(page) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let page = page(for: webView) { showHost(page) }
        autofill.rescan(webView)
        if webView === main?.view { checkSignedIn() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(error, in: webView)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        report(error, in: webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        onError("web content process stopped")
    }

    private func report(_ error: Error, in webView: WKWebView) {
        guard !finished, let message = WebSession.describe(error, host: webView.url?.host) else { return }
        page(for: webView)?.address.stringValue = "Could not load: " + message
        onError(message)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // The given configuration keeps window.opener and the same data store.
        let popup = makePage(configuration, size: NSSize(width: 480, height: 620))
        popup.observer = popup.view.observe(\.url, options: [.new]) { [weak self, weak popup] _, _ in
            Task { @MainActor in
                if let self, let popup { self.showHost(popup) }
            }
        }
        popups.append(popup)
        Windows.shared.show(popup.window)
        return popup.view
    }

    func webViewDidClose(_ webView: WKWebView) {
        popups.first { $0.view === webView }?.window.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if let i = popups.firstIndex(where: { $0.window === window }) {
            release(popups.remove(at: i))
        } else if window === main?.window {
            finished = true
            dropPrompt()
            popups.map(\.window).forEach { $0.close() }
            if let main { release(main) }
            if let contentController { autofill.uninstall(from: contentController) }
            contentController = nil
            main = nil
            onClose()
        }
    }

    private func release(_ page: Page) {
        page.observer = nil
        page.view.stopLoading()
        page.view.navigationDelegate = nil
        page.view.uiDelegate = nil
    }
}
