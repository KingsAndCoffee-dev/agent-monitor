import AppKit
import Combine

enum Provider: String, CaseIterable {
    case claude, antigravity

    var title: String { self == .claude ? "Claude" : "Antigravity" }
}

/// Every address the app asks the default browser to open. The app itself loads none of them.
enum Links {
    static let claudeUsage = URL(string: "https://claude.ai/settings/usage")!
    static let grokUsage = URL(string: "https://grok.com/dashboard")!
}

/// Reads the local Grok usage files. Only `grok-usage.json` and the weekly-usage
/// `.blob` are opened: never Grok Bot's secrets or cookies, and nothing goes online.
enum GrokFiles {
    private static var support: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support")
    }
    static var usageFile: URL { support.appendingPathComponent("AgentMonitor/grok-usage.json") }
    static var cacheFolder: URL { support.appendingPathComponent("Grok Bot/sand-client-persistence") }

    static func readUsage(_ file: URL) -> GrokFileResult {
        do {
            let data = try Data(contentsOf: file)
            guard let reading = GrokUsage.parseFile(data) else { return .failed("it could not be parsed") }
            return .reading(reading)
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        } catch {
            return .failed("it could not be read")
        }
    }

    /// The most recently read usable blob. Every failure is silent: this source is a bonus.
    static func readCache(_ folder: URL, now: Date) -> GrokReading? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        return files.compactMap { file -> GrokReading? in
            // A symlink is not a regular file, so it cannot point the read elsewhere.
            guard GrokUsage.isCacheBlob(file.lastPathComponent),
                  let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true,
                  let data = try? Data(contentsOf: file) else { return nil }
            return GrokUsage.parseCache(data, modified: info.contentModificationDate, now: now)
        }.max { $0.updated < $1.updated }
    }
}

struct Account: Equatable {
    var signedIn: Bool?         // nil: not known
    var detail = "Checking…"    // status line
    var usage: QuotaUsage?      // last good values; Antigravity only
    var updated: Date?
    var warning: String?        // newest failure; any shown values are then stale
    var waiting = false         // a sign-in is being watched for
}

/// Sign-in (Claude by its own command, Antigravity in Terminal), the Antigravity
/// quota, and Grok usage. Claude's state comes from the store's `claude auth status`.
@MainActor
final class Accounts: ObservableObject {
    static let usageInterval: TimeInterval = 120
    private static let signInWindow: TimeInterval = 300
    private static let pollNanoseconds: UInt64 = 5_000_000_000

    @Published private(set) var accounts: [Provider: Account] = [:]
    @Published private(set) var grok = GrokUsageState()

    private let settings: AppSettings
    private let store: Store
    private let usageQueue = DispatchQueue(label: "agentmonitor.usage", qos: .utility)
    // Its own queue, so a slow `agy usage` does not hold up the local files.
    private let grokQueue = DispatchQueue(label: "agentmonitor.grok", qos: .utility)
    private var timer: Timer?
    private var lastUsageRead = Date.distantPast
    private var readingUsage = false
    private var polls: [Provider: Task<Void, Never>] = [:]
    private var subscription: AnyCancellable?

    init(settings: AppSettings, store: Store) {
        self.settings = settings
        self.store = store
        for p in Provider.allCases { accounts[p] = Account() }
        // dropFirst: the starting value only says "Checking…".
        subscription = store.$commands.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] info in
            Task { @MainActor in self?.apply(info) }
        }
    }

    subscript(_ p: Provider) -> Account { accounts[p] ?? Account() }

    private func update(_ p: Provider, _ change: (inout Account) -> Void) {
        var a = self[p]
        change(&a)
        if a != self[p] { accounts[p] = a }
    }

    private func apply(_ info: CommandInfo) {
        update(.claude) { a in
            if info.auth?.loggedIn == true && a.signedIn != true { a.warning = nil }
            a.signedIn = info.auth?.loggedIn
            a.detail = info.authText
        }
    }

    // MARK: Grok usage

    /// Drops what was read, so switching the cache off also removes its figures.
    func resetGrok() {
        grok = GrokUsageState()
        readGrok()
    }

    private func readGrok() {
        guard Consent.allows(.grok) else { grok = GrokUsageState(); return }
        let useCache = settings.readGrokBotCache     // unofficial source, off unless chosen
        grokQueue.async { [weak self] in
            let now = Date()
            let file = GrokFiles.readUsage(GrokFiles.usageFile)
            let cache = useCache ? GrokFiles.readCache(GrokFiles.cacheFolder, now: now) : nil
            Task { @MainActor [weak self] in self?.apply(file, cache: cache, now: now) }
        }
    }

    private func apply(_ file: GrokFileResult, cache: GrokReading?, now: Date) {
        if case .failed(let reason) = file {
            ErrorLog.shared.log("grok-usage", "grok-usage.json: " + reason)
        }
        var next = grok
        next.apply(file, cache: cache, now: now)
        if next != grok { grok = next }
        if let r = next.reading, !next.isStale(now: now) { UsageLog.shared.record("grok", [r.weekly], at: r.updated) }
    }

    // MARK: Antigravity usage

    func schedule(every seconds: Int) {
        timer?.invalidate()
        let t = Timer(timeInterval: TimeInterval(seconds), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshIfDue() }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refreshIfDue()
    }

    /// The Grok files are local, so they are read every time while the Grok tab is shown.
    /// `agy usage` uses the network, so the normal refresh runs it at most every 2 minutes.
    /// `evenIfHidden` is for Settings, which lists every account even when its tab is off.
    func refreshIfDue(evenIfHidden: Bool = false) {
        if settings.showGrok || evenIfHidden { readGrok() }
        if !Consent.allows(.antigravity) { update(.antigravity) { $0 = Account(detail: "Permission not given") }; return }
        guard settings.showAntigravity || evenIfHidden, !readingUsage, polls[.antigravity] == nil,
              Date().timeIntervalSince(lastUsageRead) >= Self.usageInterval else { return }
        readingUsage = true     // set now, so a second call cannot start another read
        Task { _ = await readUsage() }
    }

    /// Returns true when the command showed a signed-in account.
    private func readUsage() async -> Bool {
        readingUsage = true
        lastUsageRead = Date()
        let queue = usageQueue
        let result: UsageResult = await withCheckedContinuation { done in
            queue.async {
                switch Command.agyUsage.run() {
                case .output(let out, let errors, let code):
                    done.resume(returning: AgyUsage.parse(out, errors: errors, exit: code))
                case .notFound: done.resume(returning: .failed("agy not found"))
                case .timedOut: done.resume(returning: .failed("timed out"))
                case .failed: done.resume(returning: .failed("agy could not be started"))
                }
            }
        }
        readingUsage = false
        apply(result)
        if case .usage = result { return true }
        return false
    }

    private func apply(_ result: UsageResult) {
        func report(_ problem: String) {
            ErrorLog.shared.log("antigravity-usage", "`agy usage --json` " + problem)
        }
        update(.antigravity) { a in
            switch result {
            case .usage(let usage):
                a.signedIn = true
                a.detail = "Signed in"
                a.usage = usage
                a.updated = Date()
                UsageLog.shared.record("antigravity", usage.limits, at: Date())
                a.warning = nil
            case .notSignedIn:
                // Expected while waiting for the sign-in, so not logged then.
                if !a.waiting { report("says not signed in") }
                a.signedIn = false
                a.detail = "Not signed in"
                a.usage = nil
                a.updated = nil
                a.warning = nil
            case .failed(let reason):
                report("failed: " + reason)
                if a.signedIn == nil { a.detail = notAvailable }
                a.warning = "usage read failed: " + reason
            }
        }
        // So an old daemon log line cannot say "Not signed in" over a good read.
        if store.agySignedIn != self[.antigravity].signedIn {
            store.agySignedIn = self[.antigravity].signedIn
            store.onChange?()
        }
    }

    // MARK: Sign in and out

    func signIn(_ p: Provider) {
        polls[p]?.cancel()
        polls[p] = nil
        // `process()` looks in ~/.local/bin first. It is only used for the path.
        let agy = p == .antigravity ? Command.agyUsage.process()?.executableURL?.path : nil
        if p == .antigravity && agy == nil {
            ErrorLog.shared.log("antigravity-signin", "agy not found")
            update(p) { $0.waiting = false; $0.warning = "agy is not installed, so sign-in cannot start" }
            return
        }
        update(p) { $0.waiting = true; $0.warning = nil }
        // Registered first, so a failure reported while opening is kept.
        polls[p] = Task { [weak self] in
            let deadline = Date().addingTimeInterval(Self.signInWindow)
            var signedIn = false
            while !signedIn && Date() < deadline {
                do { try await Task.sleep(nanoseconds: Self.pollNanoseconds) } catch { return }
                guard let self else { return }
                signedIn = await self.checkSignedIn(p)
                if Task.isCancelled { return }
            }
            self?.finishPolling(p, signedIn: signedIn)
        }
        if let agy { openAgyInTerminal(agy) } else { copyClaudeSignIn() }
    }

    private func checkSignedIn(_ p: Provider) async -> Bool {
        if p == .antigravity { return await readUsage() }
        let store = store
        return await withCheckedContinuation { done in
            store.checkAuth { auth in done.resume(returning: auth?.loggedIn == true) }
        }
    }

    private func finishPolling(_ p: Provider, signedIn: Bool) {
        polls[p] = nil
        update(p) { $0.waiting = false }
        guard !signedIn else { return }
        ErrorLog.shared.log("\(p.rawValue)-signin", "no sign-in detected within 5 minutes")
        update(p) { $0.warning = "no sign-in detected within 5 minutes" }
    }

    /// What the Terminal window runs.
    static func agySignInScript(_ path: String) -> String {
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "#!/bin/sh\ncd \"$HOME\"\nexec \(quoted)\n"
    }

    /// `agy` has no sign-in subcommand: it signs in on an interactive run, so it
    /// is run in Terminal, where the user can answer it.
    private func openAgyInTerminal(_ agy: String) {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("agent-monitor-signin")
        let script = dir.appendingPathComponent("agy-sign-in.command")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(Self.agySignInScript(agy).utf8).write(to: script, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch {
            terminalFailed("could not write the Terminal script")
            return
        }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            terminalFailed("Terminal was not found")
            return
        }
        NSWorkspace.shared.open([script], withApplicationAt: terminal,
                                configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            guard error != nil else { return }
            Task { @MainActor in self?.terminalFailed("could not open Terminal") }
        }
    }

    private func terminalFailed(_ reason: String) {
        polls[.antigravity]?.cancel()
        polls[.antigravity] = nil
        ErrorLog.shared.log("antigravity-signin", reason)
        update(.antigravity) { $0.waiting = false; $0.warning = reason + ". Run agy in a terminal to sign in." }
    }

    /// Anthropic does not let other apps offer Claude sign-in, so the user runs
    /// Claude Code's own command. This app only copies it and watches the status.
    static let claudeSignInCommand = "claude auth login"

    private func copyClaudeSignIn() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.claudeSignInCommand, forType: .string)
    }

    /// The caller must have confirmed this: it signs Claude Code out on this Mac.
    func signOutClaude() {
        polls[.claude]?.cancel()
        polls[.claude] = nil
        update(.claude) { $0.waiting = false; $0.warning = nil }
        store.logout { [weak self] ok in
            guard !ok else { return }
            Task { @MainActor in
                ErrorLog.shared.log("claude-signout", "`claude auth logout` failed")
                self?.update(.claude) { $0.warning = "sign-out failed" }
            }
        }
    }
}
