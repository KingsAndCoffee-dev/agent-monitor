import Foundation

/// General settings, kept in UserDefaults and applied live.
final class AppSettings: ObservableObject {
    static let intervals = [5, 10, 30, 60]
    private let defaults = UserDefaults.standard
    static let permissionsChanged = Notification.Name("agentmonitor.permissions")

    func allows(_ s: Consent.Source) -> Bool { Consent.allows(s) }
    func allow(_ s: Consent.Source, _ on: Bool) {
        var allowed = Set(Consent.Source.allCases.filter { Consent.allows($0) })
        if on { allowed.insert(s) } else { allowed.remove(s) }
        Consent.save(allowed)
        objectWillChange.send()
        NotificationCenter.default.post(name: Self.permissionsChanged, object: nil)
    }

    @Published var refreshSeconds: Int { didSet { defaults.set(refreshSeconds, forKey: "refreshSeconds") } }
    @Published var showAntigravity: Bool { didSet { defaults.set(showAntigravity, forKey: "showAntigravity") } }
    @Published var showClaude: Bool { didSet { defaults.set(showClaude, forKey: "showClaude") } }
    /// Grok is not an agent, so it can be hidden even when it is the last usage tab.
    @Published var showGrok: Bool { didSet { defaults.set(showGrok, forKey: "showGrok") } }
    /// Native macOS RAM, swap, CPU, and process hog monitor tab.
    @Published var showSystem: Bool { didSet { defaults.set(showSystem, forKey: "showSystem") } }
    /// Ask confirmation before quitting or restarting an app from the System tab.
    @Published var confirmProcessActions: Bool { didSet { defaults.set(confirmProcessActions, forKey: "confirmProcessActions") } }
    /// Grok Bot's cache is an unofficial source, so reading it is opt-in.
    @Published var readGrokBotCache: Bool { didSet { defaults.set(readGrokBotCache, forKey: "readGrokBotCache") } }
    /// The one state behind both the push pin and "Always on top".
    @Published var pinned: Bool { didSet { defaults.set(pinned, forKey: "pinned") } }
    /// Compact panel: status, usage bar and reset time only.
    @Published var simpleView: Bool { didSet { defaults.set(simpleView, forKey: "simpleView") } }
    /// Mirrors whether the LaunchAgent file exists; change it with `setLaunchAtLogin`.
    @Published private(set) var launchAtLogin = LaunchAgent.isEnabled

    init() {
        defaults.register(defaults: ["refreshSeconds": 5, "showAntigravity": true,
                                     "showClaude": true, "showGrok": true, "showSystem": true,
                                     "confirmProcessActions": true, "pinned": true, "readGrokBotCache": false,
                                     "simpleView": true])
        let saved = defaults.integer(forKey: "refreshSeconds")
        refreshSeconds = Self.intervals.contains(saved) ? saved : 5
        let agy = defaults.bool(forKey: "showAntigravity")
        let claude = defaults.bool(forKey: "showClaude")
        showAntigravity = agy || !claude
        showClaude = claude || !agy
        showGrok = defaults.bool(forKey: "showGrok")
        showSystem = defaults.bool(forKey: "showSystem")
        confirmProcessActions = defaults.bool(forKey: "confirmProcessActions")
        pinned = defaults.bool(forKey: "pinned")
        readGrokBotCache = defaults.bool(forKey: "readGrokBotCache")
        simpleView = defaults.bool(forKey: "simpleView")
    }

    func syncLaunchAtLogin() { launchAtLogin = LaunchAgent.isEnabled }

    func setLaunchAtLogin(_ on: Bool) {
        do { try LaunchAgent.set(on) } catch {
            ErrorLog.shared.log("login-item", "could not \(on ? "write" : "remove") the LaunchAgent file")
        }
        syncLaunchAtLogin()
    }
}

/// The same login item `install.sh --login` writes. SMAppService is not used.
enum LaunchAgent {
    static var path: String { NSHomeDirectory() + "/Library/LaunchAgents/local.agentmonitor.plist" }
    static var installedExecutable: String {
        NSHomeDirectory() + "/Applications/AgentMonitor.app/Contents/MacOS/AgentMonitor"
    }
    static var isEnabled: Bool { FileManager.default.fileExists(atPath: path) }

    /// Keep byte-for-byte in step with the heredoc in install.sh.
    static func plist(executable: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>Label</key><string>local.agentmonitor</string>
          <key>ProgramArguments</key><array><string>\(executable)</string></array>
          <key>RunAtLoad</key><true/>
        </dict>
        </plist>

        """
    }

    static func set(_ on: Bool) throws {
        let fm = FileManager.default
        if on {
            try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                   withIntermediateDirectories: true)
            try plist(executable: installedExecutable).write(toFile: path, atomically: true, encoding: .utf8)
        } else if isEnabled {
            try fm.removeItem(atPath: path)
        }
    }
}
