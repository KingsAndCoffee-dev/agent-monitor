import Foundation

/// `AgentMonitor --selftest`: runs the parsers on built-in samples, no window.
/// It runs no command and touches neither the Keychain nor the network.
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
        usageTests(check)
        commandTest(check)
        check("agy sign-in script quotes the path", Accounts.agySignInScript("/a b/it's/agy")
              == "#!/bin/sh\ncd \"$HOME\"\nexec '/a b/it'\\''s/agy'\n")
        errorLogTests(check)
        loginItemTest(check)
        simpleViewTest(check)
        recentActivityTests(check)
        return ok
    }

    private static func usageTests(_ check: (String, Bool) -> Void) {
        let success = #"""
        { "status": "SUCCESS", "usage": { "total_tokens": 999 },
          "command": { "name": "usage", "data": { "groups": [
          { "name": "Gemini Models", "buckets": [
            { "id": "gemini-weekly", "name": "Weekly Limit Remaining", "window": "weekly",
              "remaining_fraction": 0.371, "reset_time": "2026-12-10T00:41:11Z" },
            { "id": "gemini-5h", "name": "Five Hour Limit Remaining", "window": "5h",
              "remaining_fraction": 1, "reset_time": "2026-12-04T07:03:15Z" } ] },
          { "name": "Claude and GPT models", "buckets": [
            { "id": "3p-weekly", "name": "Weekly Limit Remaining", "window": "weekly",
              "remaining_fraction": 0.5, "reset_time": "2026-12-10T02:42:24Z" },
            { "id": "3p-5h", "name": "Five Hour Limit Remaining", "window": "5h",
              "remaining_fraction": 1, "reset_time": "1970-01-01T00:00:00Z" } ] }
        ] } } }
        """#
        func parse(_ s: String, errors: String = "", exit: Int32 = 0) -> UsageResult {
            AgyUsage.parse(Data(s.utf8), errors: Data(errors.utf8), exit: exit)
        }
        var limits: [UsageLimit] = []
        if case .usage(let usage) = parse(success) { limits = usage.limits }
        check("agy usage groups and windows",
              limits.map(\.group) == ["Gemini Models", "Gemini Models",
                                      "Claude and GPT models", "Claude and GPT models"]
              && limits.map(\.name) == ["Weekly limit", "5h limit", "Weekly limit", "5h limit"])
        check("agy usage remaining percent", limits.map(\.percentText)
              == ["37.1% remaining", "100% remaining", "50% remaining", "100% remaining"]
              && abs((limits.first?.usedFraction ?? 0) - 0.629) < 0.000_001)
        check("agy usage reset time", limits.first?.reset == ISO8601DateFormatter().date(from: "2026-12-10T00:41:11Z"))
        check("agy usage 1970 means no reset time", limits.count == 4 && limits.last?.reset == nil)

        let expected = parse(success)
        check("agy usage with text around the JSON", limits.count == 4 && [
            "I1203 log: not logged in yet {retrying}\n" + success,
            success + "\ndone }\n",
            "warning: {\"level\":1} and a stray {\n" + success + "\nbye",
        ].allSatisfy { parse($0) == expected })
        check("agy usage not signed in with text in front",
              parse("starting\n" + #"{"status":"ERROR","error":"You are not logged in."}"#, exit: 1) == .notSignedIn)

        check("agy usage not signed in",
              parse(#"{"status":"ERROR","error":"You are not logged in."}"#, exit: 1) == .notSignedIn
              && parse("", errors: "Error: authentication required", exit: 1) == .notSignedIn
              && parse("Please sign in to continue", exit: 1) == .notSignedIn)
        func fails(_ r: UsageResult) -> Bool {
            if case .failed = r { return true }
            return false
        }
        check("agy usage other failure", fails(parse(#"{"status":"ERROR","error":"network unreachable"}"#, exit: 1)))
        func buckets(_ bucket: String) -> String {
            #"{"status":"SUCCESS","command":{"data":{"groups":[{"name":"g","buckets":["# + bucket + "]}]}}}"
        }
        check("agy usage garbage is an error", [
            "", "lorem ipsum", "{", "[]", "{}", #"{"status":"SUCCESS"}"#,
            #"{"status":"SUCCESS","command":{"data":{"groups":[]}}}"#,
            buckets(#"{"window":"5h"}"#),
            buckets(#"{"window":"5h","remaining_fraction":"1"}"#),
            buckets(#"{"window":"5h","remaining_fraction":true}"#),
            buckets(#"{"window":"5h","remaining_fraction":7}"#),
        ].allSatisfy { fails(parse($0)) })
    }

    /// Checks the argument lists only; no command is run.
    private static func commandTest(_ check: (String, Bool) -> Void) {
        check("command arguments", Command.claudeLogin.tool == "claude"
              && Command.claudeLogin.arguments == ["auth", "login"]
              && Command.claudeLogout.arguments == ["auth", "logout"]
              && Command.agyUsage.tool == "agy" && Command.agyUsage.arguments == ["usage", "--json"])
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
        func pick(_ limits: [UsageLimit]) -> UsageLimit? { QuotaUsage(limits: limits).headline }
        check("simple view shows the 5h limit",
              pick([limit("5h limit", 5), limit("Weekly limit", 60)])?.name == "5h limit")
        check("simple view shows a used-up limit",
              pick([limit("5h limit", 5), limit("Weekly limit", 100)])?.name == "Weekly limit")
        check("simple view picks the fullest 5h limit",
              pick([limit("5h limit", 90, remaining: true), limit("5h limit", 20, remaining: true),
                    limit("Weekly limit", 5, remaining: true)])?.percent == 20)
        check("simple view without limits", pick([]) == nil)
    }

    private static func recentActivityTests(_ check: (String, Bool) -> Void) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func before(_ seconds: Double) -> Date { now.addingTimeInterval(-seconds) }
        let ages: [Double] = [-3, 0, 4, 5, 59, 60, 3599, 3600, 86399, 86400, 200_000]
        check("ago", ages.map { Fmt.ago(before($0), now: now) }
              == ["just now", "just now", "just now", "5s ago", "59s ago", "1m ago", "59m ago",
                  "1h ago", "23h ago", "1d ago", "2d ago"])

        func agyRun(_ status: String?, note: String?, isError: Bool = false) -> AgyRun {
            AgyRun(status: status, note: note, isError: isError, modified: before(120))
        }
        func agy(_ files: AgyFiles) -> String? { RecentActivity.line(agy: files, now: now) }
        check("activity agy run with note",
              agy(AgyFiles(run: agyRun("ERROR", note: "quota hit", isError: true))) == "2m ago · Error — quota hit")
        check("activity agy run without note", agy(AgyFiles(run: agyRun("OK", note: nil))) == "2m ago · OK"
              && agy(AgyFiles(run: agyRun(nil, note: nil))) == "2m ago · Last run")
        check("activity agy note is masked",
              agy(AgyFiles(run: agyRun("OK", note: "for me@example.com"))) == "2m ago · OK — for [email hidden]")
        check("activity agy current run wins",
              agy(AgyFiles(run: agyRun("OK", note: "old"), logModified: before(7), running: true))
              == "7s ago · Current run")
        check("activity agy without a saved run",
              agy(AgyFiles(logModified: before(7200), daemonLine: "idle")) == "2h ago · Last run"
              && agy(AgyFiles(daemonLine: "idle")) == "Daemon log — idle")
        check("activity none", agy(AgyFiles()) == nil && RecentActivity.line(claude: ClaudeFiles(), now: now) == nil)

        func claudeRun(_ age: Double, isError: Bool = false) -> ClaudeRun {
            ClaudeRun(status: isError ? "Error" : "OK", isError: isError, models: ["model-a"], denials: 0,
                      modified: before(age))
        }
        func session(_ age: Double, model: String? = "m1") -> Transcript {
            Transcript(modified: before(age), lastActivity: before(age), model: model)
        }
        func claude(_ runs: [ClaudeRun], _ transcripts: [Transcript], running: Bool = false) -> String? {
            RecentActivity.line(claude: ClaudeFiles(runs: runs, transcripts: transcripts, running: running), now: now)
        }
        check("activity claude newer session",
              claude([claudeRun(600)], [session(120)]) == "2m ago · Last session · m1"
              && claude([], [session(120, model: nil)]) == "2m ago · Last session")
        check("activity claude newer run",
              claude([claudeRun(120)], [session(600)]) == "2m ago · OK · model-a"
              && claude([claudeRun(120, isError: true)], []) == "2m ago · Error · model-a")
        check("activity claude live session wins",
              claude([claudeRun(10)], [session(30)], running: true) == "30s ago · Current session · m1")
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
