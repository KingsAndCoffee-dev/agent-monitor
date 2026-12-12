import AppKit

/// The Stream Deck XL pack (`streamdeck/` in the repo, copied into the app by build.sh).
/// Settings saves it to a folder the user picks; nothing is read or run.
enum StreamDeckPack {
    static let folderName = "AgentMonitor Stream Deck"
    /// Files every pack holds; the self-test checks them.
    static let files = ["GUIDE.md", "mac/focus.sh", "mac/claude-code.command", "mac/agy.command",
                        "windows/focus.cmd", "windows/claude-code.cmd", "windows/agy.cmd"]

    static var bundled: URL? { Bundle.main.resourceURL?.appendingPathComponent("StreamDeck") }

    /// Copies the pack into `parent/folderName`, replacing files of the same name.
    /// Returns the new folder. Mac scripts are made executable.
    static func export(from source: URL, to parent: URL) throws -> URL {
        let fm = FileManager.default
        let dest = parent.appendingPathComponent(folderName)
        try copy(source, to: dest, fm)
        return dest
    }

    private static func copy(_ from: URL, to: URL, _ fm: FileManager) throws {
        try fm.createDirectory(at: to, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: from.path) {
            let src = from.appendingPathComponent(name), dst = to.appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            fm.fileExists(atPath: src.path, isDirectory: &isDirectory)
            if isDirectory.boolValue { try copy(src, to: dst, fm); continue }
            if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
            try fm.copyItem(at: src, to: dst)
            if name.hasSuffix(".sh") || name.hasSuffix(".command") {
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path)
            }
        }
    }
}

/// The Settings button: asks for a folder, saves the pack there and shows the result.
@MainActor
final class StreamDeckExport: ObservableObject {
    @Published private(set) var message: String?
    @Published private(set) var failed = false

    func choose() {
        guard let source = StreamDeckPack.bundled else { return fail("The pack is missing from this copy of the app.") }
        let panel = NSOpenPanel()
        panel.title = "Save the Stream Deck pack"
        panel.prompt = "Save here"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        do {
            let folder = try StreamDeckPack.export(from: source, to: parent)
            failed = false
            message = "Saved “\(folder.lastPathComponent)”. Open GUIDE.md first."
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch {
            ErrorLog.shared.log("streamdeck", "could not save the pack")
            fail("Could not save there. Pick another folder.")
        }
    }

    private func fail(_ text: String) { failed = true; message = text }
}
