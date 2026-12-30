import AppKit
import Foundation

/// Samples macOS RAM, swap, CPU, thermal state, and per-app footprint natively (zero subprocesses).
@MainActor
final class ResourceStore: ObservableObject {
    @Published private(set) var snapshot: SystemSnapshot = .empty
    @Published var statusNotice: String?

    var onChange: (() -> Void)?

    private nonisolated let collector = MetricsCollector()
    private let queue = DispatchQueue(label: "local.agentmonitor.resources", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var noticeTask: DispatchWorkItem?

    func start(every seconds: Int) {
        timer?.cancel()
        let interval = max(seconds, 1)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .seconds(interval), leeway: .milliseconds(250))
        t.setEventHandler { [weak self] in
            self?.sampleNow()
        }
        timer = t
        t.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func refreshNow() {
        queue.async { [weak self] in
            self?.sampleNow()
        }
    }

    func showNotice(_ text: String) {
        statusNotice = text
        noticeTask?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.statusNotice = nil
        }
        noticeTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    private nonisolated func sampleNow() {
        let frontBundle = DispatchQueue.main.sync {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        }
        let next = collector.sample(frontmostBundleID: frontBundle)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.snapshot = next
            self.onChange?()
        }
    }
}
