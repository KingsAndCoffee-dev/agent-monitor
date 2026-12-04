import Foundation

/// `AgentMonitor --selftest`: runs the parsers on built-in samples, no window.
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
        return ok
    }
}
