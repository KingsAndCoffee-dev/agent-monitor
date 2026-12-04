import Foundation

/// Every claude.ai address the app uses. Change them here.
struct ClaudeURLs {
    static let signIn = URL(string: "https://claude.ai/login")!
    static let usage = [URL(string: "https://claude.ai/settings/usage")!]
    static let host = "claude.ai"
    /// Reaching one of these in the sign-in window means the sign-in worked.
    static let signedInPaths = ["/new", "/chat", "/chats", "/recents", "/projects", "/settings"]
    /// Being sent to one of these means there is no session.
    static let loginPaths = ["/login", "/logout"]
    /// Website data removed on sign out when the store is shared (macOS 13).
    static let dataDomains = ["claude.ai", "claude.com", "anthropic.com"]
}

extension WebProviderConfig {
    static let claude = WebProviderConfig(
        provider: .claude,
        signInURL: ClaudeURLs.signIn,
        usageURLs: ClaudeURLs.usage,
        storeID: UUID(uuidString: "6F0C7A52-1D3B-4C8E-9A41-7B2E5D9C1A01")!,
        dataDomains: ClaudeURLs.dataDomains,
        isSignedInURL: { url in
            url.scheme == "https" && url.host == ClaudeURLs.host
                && ClaudeURLs.signedInPaths.contains { url.path == $0 || url.path.hasPrefix($0 + "/") }
        },
        isLoginURL: { url in
            url.host == ClaudeURLs.host
                && ClaudeURLs.loginPaths.contains { url.path == $0 || url.path.hasPrefix($0 + "/") }
        },
        parse: WebParsers.claude)
}
