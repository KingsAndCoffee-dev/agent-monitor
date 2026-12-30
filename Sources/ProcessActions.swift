import AppKit
import Darwin
import Foundation

enum ProcessActionResult {
    case ok(String)
    case failed(String)
}

@MainActor
enum ProcessActions {
    /// Terminates an app group gracefully, falling back to SIGTERM for non-bundle processes.
    static func quit(_ group: AppGroup, force: Bool = false) -> ProcessActionResult {
        guard group.canQuit else { return .failed("Protected system process") }

        var handled = false
        let running = NSWorkspace.shared.runningApplications
        let pidSet = Set(group.pids)

        for app in running where pidSet.contains(app.processIdentifier) {
            let ok = force ? app.forceTerminate() : app.terminate()
            if ok { handled = true }
        }

        if !handled {
            let sig: Int32 = force ? SIGKILL : SIGTERM
            for pid in group.pids where pid > 1 {
                if kill(pid, sig) == 0 { handled = true }
            }
        }

        return handled
            ? .ok("\(force ? "Force quit" : "Quit") sent to \(group.displayName)")
            : .failed("Could not quit \(group.displayName)")
    }

    /// Gracefully quits an app bundle and relaunches it once it exits.
    static func restart(_ group: AppGroup, completion: @escaping (ProcessActionResult) -> Void) {
        guard group.canRestart, let bundlePath = group.bundlePath else {
            completion(.failed("Cannot restart \(group.displayName)"))
            return
        }
        let url = URL(fileURLWithPath: bundlePath)
        let pids = group.pids
        let quitResult = quit(group, force: false)
        if case .failed = quitResult {
            completion(quitResult)
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            // Wait up to 4 seconds for the old processes to exit cleanly.
            for _ in 0..<16 {
                let anyAlive = pids.contains { kill($0, 0) == 0 }
                if !anyAlive { break }
                Thread.sleep(forTimeInterval: 0.25)
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
                DispatchQueue.main.async {
                    if let error {
                        completion(.failed("Relaunch failed: \(error.localizedDescription)"))
                    } else {
                        completion(.ok("Restarted \(group.displayName)"))
                    }
                }
            }
        }
    }
}
