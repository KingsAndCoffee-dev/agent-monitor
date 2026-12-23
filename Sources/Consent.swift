import AppKit

/// Which AI tools may be read. The list is curated from providers/CONTEXT.md;
/// nothing of a tool is read or run until the user allows it.
enum Consent {
    /// Raise this when what is read changes, so the user is asked again.
    static let version = 2

    enum Source: String, CaseIterable {
        case claude, antigravity, grok, toolkit

        var title: String {
            switch self {
            case .claude: return "Claude Code"
            case .antigravity: return "Antigravity"
            case .grok: return "Grok"
            case .toolkit: return "Project Toolkit"
            }
        }
        var reads: String {
            switch self {
            case .claude: return "Session files in .claude/projects, saved results in temporary folders, and claude auth status."
            case .antigravity: return "agy result and log files, and agy usage and agy remote-control status."
            case .grok: return "A grok-usage.json file in Agent Monitor's folder."
            case .toolkit: return "Optional: AI-TODO.md in your home folder and AI-TODO.md or TODO.md in projects using Project Toolkit."
            }
        }
        var key: String { "allow." + rawValue }
    }

    /// UserDefaults is safe to read from any queue.
    static func allows(_ s: Source, in defaults: UserDefaults = .standard) -> Bool {
        defaults.integer(forKey: "consentVersion") >= version && defaults.bool(forKey: s.key)
    }

    static var isNeeded: Bool { UserDefaults.standard.integer(forKey: "consentVersion") < version }

    static func save(_ allowed: Set<Source>, in defaults: UserDefaults = .standard) {
        for s in Source.allCases { defaults.set(allowed.contains(s), forKey: s.key) }
        defaults.set(version, forKey: "consentVersion")
    }

    static let privacy = URL(string: "https://kingsandcoffee-dev.github.io/agent-monitor/privacy.html")!

    /// First run. Nothing is ticked for the user; "Not now" reads nothing and asks again next time.
    @MainActor
    static func ask() {
        let boxes = Source.allCases.map { NSButton(checkboxWithTitle: $0.title, target: nil, action: nil) }
        var views: [NSView] = []
        for (source, box) in zip(Source.allCases, boxes) {
            let detail = NSTextField(wrappingLabelWithString: source.reads)
            detail.font = .systemFont(ofSize: 11)
            detail.textColor = .secondaryLabelColor
            detail.preferredMaxLayoutWidth = 300
            views += [box, detail]
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.frame = NSRect(origin: .zero, size: NSSize(width: 300, height: stack.fittingSize.height))

        let alert = NSAlert()
        alert.messageText = "Which AI tools may Agent Monitor read?"
        alert.informativeText = "It reads only what you tick, on this Mac. Nothing is uploaded. You can change this in Settings."
        alert.accessoryView = stack
        alert.addButton(withTitle: "Allow ticked")
        alert.addButton(withTitle: "Not now")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        save(Set(zip(Source.allCases, boxes).filter { $0.1.state == .on }.map { $0.0 }))
    }
}
