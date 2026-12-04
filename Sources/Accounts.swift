import AppKit

struct WebAccount: Equatable {
    var signedIn = false
    var usage: WebUsage?        // last good values
    var updated: Date?
    var warning: String?        // newest failure; any shown values are then stale

    var statusText: String { warning != nil ? "Error" : (signedIn ? "Signed in" : "Not signed in") }
}

/// Sign-in state and periodic usage reads. Only a yes/no "signed in" flag is
/// saved; nothing is loaded for a provider until the user has signed in.
@MainActor
final class WebAccounts: ObservableObject {
    static let minimumInterval = 120

    @Published private(set) var accounts: [WebProvider: WebAccount] = [:]

    private let settings: AppSettings
    private let defaults = UserDefaults.standard
    private var tasks: [WebProvider: Task<Void, Never>] = [:]
    private var signInWindows: [WebProvider: SignInController] = [:]
    private var clearing: Set<WebProvider> = []
    private var timer: Timer?

    init(settings: AppSettings) {
        self.settings = settings
        for p in WebProvider.allCases {
            accounts[p] = WebAccount(signedIn: defaults.bool(forKey: Self.key(p)))
        }
    }

    subscript(_ p: WebProvider) -> WebAccount { accounts[p] ?? WebAccount() }

    private static func key(_ p: WebProvider) -> String { "webSignedIn." + p.rawValue }

    private func visible(_ p: WebProvider) -> Bool {
        p == .claude ? settings.showClaude : settings.showAntigravity
    }

    // MARK: Refresh

    func schedule(every seconds: Int) {
        timer?.invalidate()
        let t = Timer(timeInterval: TimeInterval(max(seconds, Self.minimumInterval)), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshAll() }
        }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refreshAll() {
        for p in WebProvider.allCases where visible(p) { refresh(p) }
    }

    /// Reads providers that have no values yet, for example after a tab is shown again.
    func refreshMissing() {
        for p in WebProvider.allCases where visible(p) && self[p].updated == nil { refresh(p) }
    }

    private func refresh(_ p: WebProvider) {
        guard self[p].signedIn, tasks[p] == nil, signInWindows[p] == nil, !clearing.contains(p) else { return }
        tasks[p] = Task { [weak self] in
            let result = await PageScrape(config: p.config).run()
            // A cancelled read belongs to a session that was signed out or replaced.
            guard let self, !Task.isCancelled else { return }
            self.tasks[p] = nil
            self.apply(result, to: p)
        }
    }

    private func apply(_ result: WebParse, to p: WebProvider) {
        var a = self[p]
        switch result {
        case .usage(let usage):
            a.usage = usage
            a.updated = Date()
            a.warning = nil
        case .notSignedIn:
            ErrorLog.shared.log("\(p.rawValue)-web", "session is not signed in; sign in again from Settings")
            a = WebAccount()
            defaults.set(false, forKey: Self.key(p))
        case .failed(let reason):
            ErrorLog.shared.log("\(p.rawValue)-web", "usage read failed: " + reason)
            a.warning = reason
        }
        accounts[p] = a
    }

    private func cancel(_ p: WebProvider) {
        tasks[p]?.cancel()
        tasks[p] = nil
    }

    // MARK: Sign in and out

    func signIn(_ p: WebProvider) {
        if let open = signInWindows[p] {
            open.focus()
            return
        }
        guard !clearing.contains(p) else { return }
        cancel(p)
        accounts[p]?.warning = nil
        let controller = SignInController(config: p.config)
        controller.onSignedIn = { [weak self] in self?.signedIn(p) }
        controller.onError = { [weak self] message in
            ErrorLog.shared.log("\(p.rawValue)-signin", message)
            self?.accounts[p]?.warning = "sign-in " + message
        }
        controller.onClose = { [weak self] in self?.signInWindows[p] = nil }
        signInWindows[p] = controller
        controller.open()
    }

    private func signedIn(_ p: WebProvider) {
        defaults.set(true, forKey: Self.key(p))
        accounts[p] = WebAccount(signedIn: true)
        signInWindows[p]?.close()
        signInWindows[p] = nil
        refresh(p)
    }

    func signOut(_ p: WebProvider) {
        cancel(p)
        signInWindows[p]?.close()
        signInWindows[p] = nil
        defaults.set(false, forKey: Self.key(p))
        accounts[p] = WebAccount()
        clearing.insert(p)
        WebSession.clear(p.config) { [weak self] in
            self?.clearing.remove(p)
        }
    }
}
