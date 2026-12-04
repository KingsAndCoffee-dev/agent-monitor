import Foundation

/// Every Google and Antigravity address the app uses. Change them here.
struct AntigravityURLs {
    /// Google sign-in that continues to the Antigravity web app.
    static let signIn = URL(string:
        "https://accounts.google.com/ServiceLogin?continue=https%3A%2F%2Fantigravity.google.com%2F")!
    /// Tried in order until one shows quota data.
    /// UNVERIFIED: neither page is confirmed to show quota. Antigravity documents
    /// quota only inside the app's Settings page and the CLI's /usage panel.
    static let usage = [
        URL(string: "https://antigravity.google.com/")!,   // Remote Control web app
        URL(string: "https://one.google.com/ai")!,         // Google AI plan page
    ]
    static let loginHost = "accounts.google.com"
    /// Google only sends the browser on to these once sign-in has finished.
    static let signedInHosts = ["antigravity.google.com", "antigravity.google",
                                "one.google.com", "myaccount.google.com"]
    /// Website data removed on sign out when the store is shared (macOS 13).
    static let dataDomains = ["google.com", "antigravity.google", "youtube.com"]
}

extension WebProviderConfig {
    static let antigravity = WebProviderConfig(
        provider: .antigravity,
        signInURL: AntigravityURLs.signIn,
        usageURLs: AntigravityURLs.usage,
        storeID: UUID(uuidString: "6F0C7A52-1D3B-4C8E-9A41-7B2E5D9C1A02")!,
        dataDomains: AntigravityURLs.dataDomains,
        isSignedInURL: { url in
            url.scheme == "https" && AntigravityURLs.signedInHosts.contains(url.host ?? "")
        },
        isLoginURL: { url in url.host == AntigravityURLs.loginHost },
        parse: WebParsers.antigravity)
}
