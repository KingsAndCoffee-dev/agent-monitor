import AppKit
import WebKit

enum WebProvider: String, CaseIterable {
    case claude, antigravity

    var title: String { self == .claude ? "Claude" : "Antigravity" }
    var config: WebProviderConfig { self == .claude ? .claude : .antigravity }
}

struct WebProviderConfig {
    let provider: WebProvider
    let signInURL: URL
    let usageURLs: [URL]
    let storeID: UUID
    let dataDomains: [String]
    let isSignedInURL: (URL) -> Bool
    let isLoginURL: (URL) -> Bool
    let parse: (String) -> WebParse
}

/// The persistent browser session for each provider. Cookies stay inside WebKit;
/// the app never reads them.
@MainActor
enum WebSession {
    /// Google refuses sign-in from user agents that look like an embedded view.
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private static var stores: [WebProvider: WKWebsiteDataStore] = [:]

    static func store(_ config: WebProviderConfig) -> WKWebsiteDataStore {
        if let s = stores[config.provider] { return s }
        let s: WKWebsiteDataStore
        if #available(macOS 14.0, *) {
            s = WKWebsiteDataStore(forIdentifier: config.storeID)
        } else {
            s = .default()
        }
        stores[config.provider] = s
        return s
    }

    static func configuration(_ config: WebProviderConfig) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = store(config)
        return c
    }

    static func clear(_ config: WebProviderConfig, done: @escaping @MainActor @Sendable () -> Void) {
        let s = store(config)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        if #available(macOS 14.0, *) {
            s.removeData(ofTypes: types, modifiedSince: .distantPast, completionHandler: done)
        } else {
            // The shared store holds both providers, so remove by domain.
            s.fetchDataRecords(ofTypes: types) { records in
                let mine = records.filter { r in
                    config.dataDomains.contains { r.displayName == $0 || r.displayName.hasSuffix("." + $0) }
                }
                s.removeData(ofTypes: types, for: mine, completionHandler: done)
            }
        }
    }

    /// Error domain, code and host only: a full address can carry tokens.
    static func describe(_ error: Error, host: String?) -> String? {
        let e = error as NSError
        // Redirects and replaced loads report these; they are not failures.
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return nil }
        if e.domain == "WebKitErrorDomain" && e.code == 102 { return nil }
        let failing = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host ?? host
        return "navigation failed (\(e.domain) \(e.code))" + (failing.map { " at \($0)" } ?? "")
    }
}

/// Loads the usage page in an invisible web view and polls its text until the
/// parser gets a stable answer.
@MainActor
final class PageScrape: NSObject, WKNavigationDelegate {
    private let config: WebProviderConfig
    private let timeout: TimeInterval = 20
    private var webView: WKWebView?
    private var window: NSWindow?
    private var loadError: String?

    init(config: WebProviderConfig) {
        self.config = config
    }

    func run() async -> WebParse {
        defer { teardown() }
        var failure: WebParse?
        for url in config.usageURLs {
            let result = await attempt(url)
            if Task.isCancelled { break }
            if case .failed = result {
                failure = failure ?? result
            } else {
                return result
            }
        }
        return failure ?? .failed("cancelled")
    }

    private func attempt(_ url: URL) async -> WebParse {
        teardown()
        makeWebView()
        loadError = nil
        webView?.load(URLRequest(url: url, timeoutInterval: timeout))

        let deadline = Date().addingTimeInterval(timeout)
        var last: WebParse?
        var same = 0
        while Date() < deadline {
            do { try await Task.sleep(nanoseconds: 1_500_000_000) } catch { return .failed("cancelled") }
            if let loadError { return .failed(loadError) }
            guard let page = await read() else { continue }
            let result: WebParse = page.url.map(config.isLoginURL) == true ? .notSignedIn : config.parse(page.text)
            same = result == last ? same + 1 : 1
            last = result
            // Pages fill in gradually, so wait for the answer to stop changing.
            switch result {
            case .usage where same >= 2: return result
            case .notSignedIn where same >= 3: return result
            default: break
            }
        }
        return last ?? .failed("timed out waiting for the page")
    }

    private func read() async -> (url: URL?, text: String)? {
        guard let webView else { return nil }
        let script = "[location.href, document.body ? document.body.innerText.slice(0, 60000) : '']"
        return await withCheckedContinuation { done in
            webView.evaluateJavaScript(script) { value, _ in
                guard let pair = value as? [String], pair.count == 2, !pair[1].isEmpty else {
                    done.resume(returning: nil)
                    return
                }
                done.resume(returning: (URL(string: pair[0]), pair[1]))
            }
        }
    }

    private func makeWebView() {
        let frame = NSRect(x: 0, y: 0, width: 1200, height: 1600)
        let configuration = WebSession.configuration(config)
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: frame, configuration: configuration)
        view.customUserAgent = WebSession.userAgent
        view.navigationDelegate = self
        // Pages may not render unless they are in a window, so use an invisible one far off screen.
        let w = NSWindow(contentRect: frame.offsetBy(dx: -20_000, dy: -20_000), styleMask: .borderless,
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.alphaValue = 0
        w.ignoresMouseEvents = true
        w.isExcludedFromWindowsMenu = true
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        w.contentView = view
        w.orderBack(nil)
        webView = view
        window = w
    }

    private func teardown() {
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        window?.orderOut(nil)
        window?.contentView = nil
        webView = nil
        window = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadError = WebSession.describe(error, host: webView.url?.host) ?? loadError
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        loadError = WebSession.describe(error, host: webView.url?.host) ?? loadError
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loadError = "web content process stopped"
    }
}
