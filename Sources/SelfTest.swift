import Foundation
import JavaScriptCore
import WebKit

/// `AgentMonitor --selftest`: runs the parsers on built-in samples, no window.
@MainActor
enum SelfTest {
    static func run() -> Bool {
        var ok = true
        func check(_ name: String, _ pass: Bool) {
            print((pass ? "PASS " : "FAIL ") + name)
            if !pass { ok = false }
        }
        let now = Date()

        let agy = Parse.agyRun(Data(#"""
        {"conversation_id":"abcdef1234567","status":"ERROR","response":"","error":"quota hit\nfor me@example.com",
         "duration_seconds":12.5,"num_turns":2,"usage":{"input_tokens":10,"total_tokens":42},"finished_reason":"error"}
        """#.utf8), modified: now)
        check("agy id and reason", agy?.id == "abcdef12" && agy?.finishedReason == "error")
        check("agy tokens and duration", agy?.totalTokens == 42 && agy?.duration == 12.5)
        check("agy error flag", agy?.isError == true)
        check("agy note is one line and masked", agy?.note == "quota hit for [email hidden]")
        check("agy OK", Parse.agyRun(Data(#"{"status":"OK","error":null}"#.utf8), modified: now)?.isError == false)
        check("agy partial file", Parse.agyRun(Data(#"{"status":"O"#.utf8), modified: now) == nil)
        check("note is clipped", Parse.oneLine(String(repeating: "x", count: 500)).count == 120)

        let l1 = "I1203 13:17:15.594491    6114 server.go:5083] using gemini-2.5-pro.\n"
        let l2 = "I1203 13:18:00.000000    6114 server.go:99] Language server shutting down\n"
        let l3 = "I1203 13:19:00.000000    7000 server.go:10] hello\n"
        let open = Parse.agyLog(l1, truncated: false)
        check("log open run", !open.ended && open.model == "gemini-2.5-pro" && open.runStart != nil)
        check("log ended", Parse.agyLog(l1 + l2, truncated: false).ended)
        check("log trailing lines stay ended",
              Parse.agyLog(l1 + l2 + l1, truncated: false).ended)
        let next = Parse.agyLog(l1 + l2 + l3, truncated: false)
        check("log new run", !next.ended && next.model == nil && next.runStart != nil)
        let mon = "I1203 13:16:33.241536    5784 llm_monitor.go:861] LLM Monitor x: Calling LLM (model: gemini-4-hydrogen-sonar)\n"
        check("monitor model ignored", Parse.agyLog(mon, truncated: false).model == nil)
        check("agent model kept", Parse.agyLog(mon + "using gemini-2.5-pro today\n", truncated: false).model == "gemini-2.5-pro")
        check("log truncated start unknown", Parse.agyLog("partial\n" + l1, truncated: true).runStart == nil)
        check("daemon log masked", Parse.lastLine("a\nAuthenticated as x.y+z@mail.example.com\n")
              == "Authenticated as [email hidden]")
        check("encoded email masked", !Parse.maskEmails("u=bob%40example.com").contains("bob"))
        check("daemon state", Parse.daemonState("Logs: /x\nDaemon state = active\nInstance name: secret") == "active")
        check("daemon state last line wins",
              Parse.daemonState("Daemon state = not running\nDaemon state = active\n") == "active")
        check("daemon state missing", Parse.daemonState("Logs: /x") == nil)

        let claude = Parse.claudeRun(Data(#"""
        {"session_id":"1234567890","total_cost_usd":0.25,"duration_ms":3000,"num_turns":1,"stop_reason":"end_turn",
         "is_error":false,"result":"hidden","usage":{"input_tokens":1,"output_tokens":2,"cache_read_input_tokens":3,
         "cache_creation_input_tokens":4},"modelUsage":{"model-b":{},"model-a":{}},"permission_denials":[{}]}
        """#.utf8), modified: now)
        check("claude cost and tokens", claude?.cost == 0.25 && claude?.tokens?.total == 10)
        check("claude duration and status", claude?.duration == 3 && claude?.status == "end_turn")
        check("claude models", claude?.models == ["model-a", "model-b"])
        check("claude denials", claude?.denials == 1)
        let sparse = Parse.claudeRun(Data(#"{"session_id":"s","is_error":true}"#.utf8), modified: now)
        check("claude missing fields", sparse?.isError == true && sparse?.cost == nil && sparse?.tokens == nil)
        check("claude unrelated or bad JSON", Parse.claudeRun(Data(#"{"a":1}"#.utf8), modified: now) == nil
              && Parse.claudeRun(Data("{".utf8), modified: now) == nil)

        let a = #"{"timestamp":"2026-01-02T03:04:05.000Z","type":"assistant","message":{"model":"m1","content":[{"text":"x"}],"usage":{"input_tokens":5,"output_tokens":6}}}"#
        let u = #"{"timestamp":"2026-01-02T03:05:05.000Z","type":"user","message":{"content":"private"}}"#
        let t = Parse.transcript([a, a, "{bad", u].joined(separator: "\n"), truncated: false)
        check("transcript metadata", t.model == "m1" && t.started != nil && t.lastActivity?.timeIntervalSince(t.started!) == 60)
        check("transcript repeated usage counted once", t.tokens?.total == 11)
        check("transcript truncated start unknown", Parse.transcript("x\n" + a, truncated: true).started == nil)

        let auth = Parse.auth(Data(#"{"loggedIn":true,"authMethod":"claude.ai","email":"a@b.c","subscriptionType":"pro"}"#.utf8))
        check("auth text", auth?.text == "Signed in - pro (claude.ai)")
        check("auth signed out", Parse.auth(Data(#"{"loggedIn":false}"#.utf8))?.text == "Not signed in")
        check("formatting", Fmt.duration(3720) == "1h 02m" && Fmt.count(1500) == "1.5K" && Fmt.cost(nil) == notAvailable)
        webTests(check)
        urlTests(check)
        errorLogTests(check)
        loginItemTest(check)
        simpleViewTest(check)
        autofillHostTest(check)
        keychainTest(check)
        oneTapTests(check)
        scriptSyntaxTest(check)
        return ok
    }

    private static func usage(_ r: WebParse) -> WebUsage? {
        if case .usage(let u) = r { return u }
        return nil
    }

    private static func isFailure(_ r: WebParse) -> Bool {
        if case .failed = r { return true }
        return false
    }

    private static func webTests(_ check: (String, Bool) -> Void) {
        let claudePage = """
        Settings
        General
        Billing
        Usage
        Claude Code
        Plan usage limits
        Max (20x)
        Current session
        Resets in 3 hr 12 min
        42% used
        Weekly limits
        Learn more about usage limits
        All models
        Resets Thu 10:00 AM
        18% used
        Sonnet only
        3% used
        Resets Fri 9:00 AM
        Last updated: just now
        Extra usage
        $12.34 spent
        Resets Jan 1
        24% used
        $50
        Monthly spend limit
        """
        let c = usage(WebParsers.claude(claudePage))
        check("web claude plan", c?.plan == "Max (20x)")
        check("web claude session", c?.limits.first == UsageLimit(
            name: "Current session", percent: 42, isRemaining: false, reset: "in 3 hr 12 min"))
        check("web claude weekly rows", c?.limits.map(\.name) == ["Current session", "Weekly, all models", "Weekly, sonnet only"]
              && c?.limits.map(\.percent) == [42, 18, 3])
        check("web claude reset above or below", c?.limits.map(\.reset) == ["in 3 hr 12 min", "Thu 10:00 AM", "Fri 9:00 AM"])
        check("web claude extra usage", c?.spend == "$12.34 spent, limit $50, 24% used")
        check("web claude no plan guess", usage(WebParsers.claude("Current session\n5% used"))?.plan == nil)
        check("web claude reset keeps only date words",
              usage(WebParsers.claude("Current session\nResets in 2 hr for me@example.com\n5% used"))?.limits.first?.reset == "in 2 hr")
        check("web claude login page", WebParsers.claude(
            "Think fast, build faster\nContinue with Google\nOR\nContinue with email") == .notSignedIn)
        check("web claude garbage is an error", isFailure(WebParsers.claude("lorem ipsum 50% off\n%%%\n999% used"))
              && isFailure(WebParsers.claude("")) && isFailure(WebParsers.claude("Current session\nResets soon")))
        check("web claude out of range ignored", isFailure(WebParsers.claude("Current session\n250% used")))
        check("web claude challenge page", isFailure(WebParsers.claude("Just a moment...\nVerify you are human")))

        let agyPage = """
        Models & Usage
        Plan: Google AI Pro
        Gemini models
        Weekly limit
        87% remaining
        Refreshes in 5 days, 3 hours
        5h limit
        40.5% remaining · Resets in 2h 10m
        Claude and GPT models
        Weekly limit
        100%
        5h limit
        0% remaining
        AI credits: 1,200
        """
        let a = usage(WebParsers.antigravity(agyPage))
        check("web agy plan and credits", a?.plan == "Google AI Pro" && a?.credits == "1,200")
        check("web agy groups", a?.limits.map(\.group) == ["Gemini models", "Gemini models",
                                                        "Claude and GPT models", "Claude and GPT models"])
        check("web agy windows and percents", a?.limits.map(\.name) == ["Weekly limit", "5h limit", "Weekly limit", "5h limit"]
              && a?.limits.map(\.percent) == [87, 40.5, 100, 0] && a?.limits.allSatisfy(\.isRemaining) == true)
        check("web agy resets", a?.limits.map(\.reset) == ["in 5 days, 3 hours", "in 2h 10m", nil, nil])
        let older = usage(WebParsers.antigravity(
            "GEMINI MODELS\nWeekly Limit Remaining: 62%\nFive Hour Limit Remaining\n9%\nModel: Gemini 4 Carbon\n$3.20 spent"))
        check("web agy older wording", older?.limits.map(\.name) == ["Weekly limit", "5h limit"]
              && older?.limits.map(\.percent) == [62, 9])
        check("web agy model and cost", older?.model == "Gemini 4 Carbon" && older?.spend == "$3.20 spent")
        check("web agy used is not remaining",
              usage(WebParsers.antigravity("Weekly limit\n30% used"))?.limits.first?.usedFraction == 0.3)
        check("web agy login page", WebParsers.antigravity(
            "Sign in\nUse your Google Account\nEmail or phone\nNext") == .notSignedIn)
        check("web agy garbage is an error", isFailure(WebParsers.antigravity("Save 20% today\nGoogle AI Pro\n1,000 AI credits a month"))
              && isFailure(WebParsers.antigravity("")) && isFailure(WebParsers.antigravity("Weekly limit\nunavailable")))
    }

    private static func urlTests(_ check: (String, Bool) -> Void) {
        func url(_ s: String) -> URL { URL(string: s)! }
        let c = WebProviderConfig.claude, a = WebProviderConfig.antigravity
        check("url claude signed in", c.isSignedInURL(url("https://claude.ai/new"))
              && c.isSignedInURL(url("https://claude.ai/settings/usage")))
        check("url claude not signed in", !c.isSignedInURL(url("https://claude.ai/login"))
              && !c.isSignedInURL(url("https://claude.ai/")) && !c.isSignedInURL(url("https://claude.ai/newsroom"))
              && !c.isSignedInURL(url("https://claude.ai.example.com/new")))
        check("url login pages", c.isLoginURL(url("https://claude.ai/login?returnTo=x"))
              && a.isLoginURL(url("https://accounts.google.com/v3/signin/identifier")))
        check("url google", a.isSignedInURL(url("https://antigravity.google.com/"))
              && !a.isSignedInURL(url("https://accounts.google.com/ServiceLogin?continue=https://antigravity.google.com/")))
    }

    private static func errorLogTests(_ check: (String, Bool) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("am-selftest-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = ErrorLog(directory: dir, maxBytes: 400)
        let start = Date()
        func text() -> String { (try? String(contentsOf: log.file, encoding: .utf8)) ?? "" }

        log.log("test", "boom for me@example.com", now: start)
        log.log("test", "boom for me@example.com", now: start.addingTimeInterval(60))
        log.flush()
        let first = log.lastLine() ?? ""
        check("log line format", first.range(
            of: #"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d \[test\] boom for \[email hidden\]$"#,
            options: .regularExpression) != nil)
        check("log repeat suppressed", text().components(separatedBy: "boom").count == 2)
        log.log("test", "boom for me@example.com", now: start.addingTimeInterval(601))
        log.flush()
        check("log repeat count", log.lastLine()?.hasSuffix("(repeated 1 more times)") == true)
        for i in 0..<12 { log.log("test", "filler number \(i)", now: start) }
        log.flush()
        let size = text().utf8.count
        check("log rotates", size <= 400
              && FileManager.default.fileExists(atPath: dir.appendingPathComponent("errors.log.1").path))
        log.clear()
        check("log cleared", log.lastLine() == nil && text().hasPrefix("#"))
    }

    private static func simpleViewTest(_ check: (String, Bool) -> Void) {
        func limit(_ name: String, _ percent: Double, remaining: Bool = false) -> UsageLimit {
            UsageLimit(name: name, percent: percent, isRemaining: remaining)
        }
        func pick(_ limits: [UsageLimit]) -> UsageLimit? { WebUsage(limits: limits).headline }
        check("simple view shows the session limit",
              pick([limit("Current session", 5), limit("Weekly, all models", 60)])?.name == "Current session")
        check("simple view shows a used-up limit",
              pick([limit("Current session", 5), limit("Weekly, all models", 100)])?.name == "Weekly, all models")
        check("simple view picks the fullest 5h limit",
              pick([limit("5h limit", 90, remaining: true), limit("5h limit", 20, remaining: true),
                    limit("Weekly limit", 5, remaining: true)])?.percent == 20)
        check("simple view without limits", pick([]) == nil)
    }

    private static func autofillHostTest(_ check: (String, Bool) -> Void) {
        func allows(_ host: String, _ scheme: String = "https", _ port: Int = 0) -> Bool {
            LoginAutofill.allows(scheme: scheme, host: host, port: port)
        }
        check("autofill allowed hosts", allows("claude.ai") && allows("accounts.google.com") && allows("google.com"))
        check("autofill refuses other hosts", !allows("claude.ai.example.com") && !allows("evil.google.com")
              && !allows("example.com") && !allows("") && !allows("claude.ai", "http")
              && !allows("claude.ai", "https", 8443))
    }

    /// Touches only a made-up server, and removes the item whatever happens.
    private static func keychainTest(_ check: (String, Bool) -> Void) {
        let server = "agentmonitor.selftest.invalid", account = "selftest@example.com"
        let password = "selftest-password"
        KeychainLogin.delete(server: server, account: account)    // left by an interrupted run
        defer {
            KeychainLogin.delete(server: server, account: account)
            check("keychain test item removed", KeychainLogin.accounts(server: server).isEmpty)
        }
        check("keychain save", KeychainLogin.save(server: server, account: account, password: password) == errSecSuccess)
        check("keychain round-trip", KeychainLogin.load(server: server, account: account) == password)
        check("keychain lists the account", KeychainLogin.accounts(server: server) == [account])
        check("keychain update", KeychainLogin.save(server: server, account: account,
                                                    password: password + "-2") == errSecSuccess
              && KeychainLogin.load(server: server, account: account) == password + "-2")
        check("keychain unknown server", KeychainLogin.load(server: "unknown." + server, account: account) == nil
              && KeychainLogin.accounts(server: "unknown." + server).isEmpty)
        check("keychain delete", KeychainLogin.delete(server: server, account: account) == errSecSuccess
              && KeychainLogin.load(server: server, account: account) == nil)
    }

    private static func oneTapTests(_ check: (String, Bool) -> Void) {
        func blocked(_ s: String) -> Bool { OneTapBlock.blocks(URL(string: s)!) }
        check("one tap prompt frames blocked", [
            "https://accounts.google.com/gsi/iframe/select?client_id=x",
            "https://accounts.google.com/gsi/iframe?client_id=x",
            "https://accounts.google.com/gsi/iframe",
            "https://smartlock.google.com/iframe/select",
        ].allSatisfy(blocked))
        check("google button and sign-in pages allowed", ![
            "https://accounts.google.com/gsi/client",
            "https://accounts.google.com/gsi/button?type=standard",
            "https://accounts.google.com/gsi/select?client_id=x",
            "https://accounts.google.com/o/oauth2/v2/auth?client_id=x",
            "https://accounts.google.com/ServiceLogin?continue=x",
            "https://accounts.google.com/AccountChooser",
            "https://accounts.google.com/v3/signin/identifier",
            "https://claude.ai/login?next=https://accounts.google.com/gsi/iframe/",
        ].contains(where: blocked))
        compileRuleList(check)
    }

    /// Needs no window. Uses a throwaway store.
    private static func compileRuleList(_ check: (String, Bool) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("am-rules-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var result: Bool?
        WKContentRuleListStore(url: dir)?.compileContentRuleList(
            forIdentifier: OneTapBlock.ruleListID,
            encodedContentRuleList: OneTapBlock.ruleListJSON) { list, _ in result = list != nil }
        let deadline = Date().addingTimeInterval(10)
        while result == nil && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        check("one tap rule list compiles", result == true)
    }

    /// A syntax error in an injected script would otherwise fail silently.
    /// `new Function` parses the source without running it.
    private static func scriptSyntaxTest(_ check: (String, Bool) -> Void) {
        for (name, source) in [("login", LoginAutofill.script), ("one tap", OneTapBlock.script)] {
            let context = JSContext()!
            context.setObject(source, forKeyedSubscript: "source" as NSString)
            context.evaluateScript("new Function(source)")
            check("\(name) page script parses", context.exception == nil)
        }
    }

    private static func loginItemTest(_ check: (String, Bool) -> Void) {
        // The expected text is the heredoc in install.sh.
        let expected = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
            + "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
            + "<plist version=\"1.0\">\n<dict>\n  <key>Label</key><string>local.agentmonitor</string>\n"
            + "  <key>ProgramArguments</key><array><string>/x/AgentMonitor</string></array>\n"
            + "  <key>RunAtLoad</key><true/>\n</dict>\n</plist>\n"
        check("login item matches install.sh", LaunchAgent.plist(executable: "/x/AgentMonitor") == expected)
    }
}
