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
        check("an agy reply is never kept",
              Parse.agyRun(Data(#"{"conversation_id":"x","status":"SUCCESS","response":"secret reply"}"#.utf8), modified: Date())?.note == nil)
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
        grokTests(check)
        commandTest(check)
        check("agy sign-in script quotes the path", Accounts.agySignInScript("/a b/it's/agy")
              == "#!/bin/sh\ncd \"$HOME\"\nexec '/a b/it'\\''s/agy'\n")
        errorLogTests(check)
        loginItemTest(check)
        simpleViewTest(check)
        recentActivityTests(check)
        projectTests(check)
        tokenTests(check)
        grokStatusTests(check)
        streamDeckTests(check)
        todoTests(check)
        systemMonitorTests(check)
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

    /// Fixtures only, written to a temporary folder: the real files are never read.
    private static func grokTests(_ check: (String, Bool) -> Void) {
        let now = Date(timeIntervalSince1970: 1_796_366_000)    // 2026-12-04T06:33:20Z
        func iso(_ s: String) -> Date? { ISO8601DateFormatter().date(from: s) }
        func json(fetched: String) -> Data {
            Data((#"{"fetchedAt":""# + fetched + #"","plan":"Premium","percentUsed":42.5,"#
                + #""sharedWithOtherApps":true,"resetAt":"2026-12-10T12:00:00.250+02:00","creditsLeftUsd":2.5,"#
                + #""bots":[{"name":"Helper","sharePercent":60},{"name":"Scout","sharePercent":40}]}"#).utf8)
        }
        func blob(expires: Int) -> Data {
            Data((#"{"schemaVersion":3,"value":{"kind":"present","selectedTeamId":null,"reading":{"usage":"#
                + #"{"percentUsed":31.85,"nextResetMs":1796918181458,"prepaidBalanceCents":255,"#
                + #""grokPlanLabel":"Grok Bot Plan","unifiedPlanName":"Premium"},"readAtMs":1796362666975},"#
                + #""expiresAtMs":"# + String(expires) + "}}").utf8)
        }
        let live = 1_796_449_067_311

        let file = GrokUsage.parseFile(json(fetched: "2026-12-04T05:00:00Z"))
        check("grok file plan, percent and shared flag",
              file?.plan == "Premium" && file?.percentUsed == 42.5 && file?.sharedWithOtherApps == true)
        check("grok file reset, credits and bots",
              file?.reset == iso("2026-12-10T10:00:00Z")?.addingTimeInterval(0.25) && file?.creditsUsd == 2.5
              && file?.bots == [GrokBot(name: "Helper", sharePercent: 60), GrokBot(name: "Scout", sharePercent: 40)])
        check("grok file fetchedAt forms", [
            "2026-12-04T05:00:00.123Z", "2026-12-04T00:00:00-05:00", "2026-12-04T07:00:00.5+02:00",
        ].allSatisfy { GrokUsage.parseFile(json(fetched: $0)) != nil })

        func state(_ result: GrokFileResult, cache: GrokReading? = nil) -> GrokUsageState {
            var s = GrokUsageState()
            s.apply(result, cache: cache, now: now)
            return s
        }
        func fileAged(_ hours: Double) -> GrokReading? {
            let fetched = ISO8601DateFormatter().string(from: now.addingTimeInterval(-hours * 3600))
            return GrokUsage.parseFile(json(fetched: fetched))
        }
        let old = fileAged(13), fresh = fileAged(11)
        check("grok file older than 12h is stale", old.map { state(.reading($0)).isStale(now: now) } == true)
        check("grok fresh file is not stale", fresh.map { state(.reading($0)).isStale(now: now) } == false)

        let cache = GrokUsage.parseCache(blob(expires: live), modified: nil, now: now)
        check("grok cache fields", cache?.plan == "Premium" && cache?.percentUsed == 31.85
              && cache?.weekly.percentText == "31.9% used" && cache?.creditsUsd == 2.55
              && cache?.reset == Date(timeIntervalSince1970: 1_796_918_181_458 / 1000)
              && cache?.updated == Date(timeIntervalSince1970: 1_796_362_666_975 / 1000))
        check("grok cache with text in front",
              GrokUsage.parseCache(Data("xx\n".utf8) + blob(expires: live), modified: nil, now: now) == cache)
        check("grok expired cache is ignored",
              GrokUsage.parseCache(blob(expires: 1_796_362_700_000), modified: now, now: now) == nil)
        check("grok unusable cache is ignored", [
            Data([0, 255, 123, 7]), Data("{".utf8), Data(#"{"schemaVersion":9,"value":{}}"#.utf8),
        ].allSatisfy { GrokUsage.parseCache($0, modified: now, now: now) == nil })

        // The cache was read at 05:37:46Z on 2026-12-04.
        let older = GrokUsage.parseFile(json(fetched: "2026-12-04T05:00:00Z"))
        let newer = GrokUsage.parseFile(json(fetched: "2026-12-04T06:00:00Z"))
        let mixed = GrokUsageState.choose(file: older, cache: cache, now: now)
        check("grok fresher cache wins and keeps the file's bots",
              mixed?.source == .cache && mixed?.percentUsed == 31.85 && mixed?.bots == older?.bots
              && mixed?.sharedWithOtherApps == true)
        check("grok fresher file wins", GrokUsageState.choose(file: newer, cache: cache, now: now) == newer)
        let unmixed = GrokUsageState.choose(file: old, cache: cache, now: now)
        check("grok stale file adds nothing to the cache",
              unmixed?.source == .cache && unmixed?.bots.isEmpty == true && unmixed?.sharedWithOtherApps == false)

        check("grok base32 matches the RFC 4648 sample",
              GrokUsage.base32("MZXW6YTBOI======") == Data("foobar".utf8))
        // Base32 of "sand.client.slice.account.grok%7Ctest.weekly-usage.cache".
        let stem = "onqw4zbomnwgszlooqxhg3djmnss4yldmnxxk3tufztxe33leu3ug5dfon2c453fmvvwy6jnovzwcz3ffzrwcy3imu"
        let key = Data("sand.client.slice.account.grok%7Ctest.weekly-usage.cache".utf8)
        check("grok blob name decodes padded and unpadded",
              GrokUsage.base32(stem) == key && GrokUsage.base32(stem + "======") == key
              && GrokUsage.isCacheBlob(stem + ".blob") && GrokUsage.isCacheBlob(stem.uppercased() + "======.blob")
              && !GrokUsage.isCacheBlob(stem + ".json") && !GrokUsage.isCacheBlob("mzxw6.blob")
              && !GrokUsage.isCacheBlob("sand-secrets.blob") && GrokUsage.base32("not base32!") == nil)

        let logDir = FileManager.default.temporaryDirectory.appendingPathComponent("am-selftest-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: logDir) }
        let log = UsageLog(directory: logDir)
        let sample = UsageLimit(name: "Weekly limit", percent: 40, isRemaining: true, reset: nil)
        log.record("antigravity", [sample], at: now)
        log.record("antigravity", [sample], at: now.addingTimeInterval(60))
        let logged = (try? String(contentsOf: log.file, encoding: .utf8)) ?? ""
        check("usage log adds a line only when a figure changes",
              logged.split(separator: "\n").count == 1 && logged.contains("60% used"))
        let jsonl = (try? String(contentsOf: log.eventsFile(for: now), encoding: .utf8)) ?? ""
        check("usage log also appends structured daily JSONL",
              jsonl.split(separator: "\n").count == 1 && jsonl.contains("\"used_pct\":60"))

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("am-selftest-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let usage = dir.appendingPathComponent("grok-usage.json")
        let missing = state(GrokFiles.readUsage(usage), cache: GrokFiles.readCache(dir, now: now))
        check("grok missing files are no data, not a failure",
              GrokFiles.readUsage(usage) == .missing && missing.reading == nil && missing.warning == nil)

        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try blob(expires: live).write(to: dir.appendingPathComponent(stem + ".blob"))
            check("grok cache is found in its folder", cache != nil && GrokFiles.readCache(dir, now: now) == cache)

            var kept = GrokUsageState()
            try json(fetched: "2026-12-04T06:00:00Z").write(to: usage)
            kept.apply(GrokFiles.readUsage(usage), cache: nil, now: now)
            try Data("{oops".utf8).write(to: usage)
            kept.apply(GrokFiles.readUsage(usage), cache: nil, now: now)
            check("grok bad read keeps the last values, stale",
                  kept.reading == newer && kept.warning != nil && kept.isStale(now: now))
        } catch {
            check("grok fixtures written", false)
        }
        var gone = state(.missing, cache: cache)
        gone.apply(.missing, cache: nil, now: now)
        check("grok lost cache keeps the last values, stale",
              gone.reading == cache && gone.warning == nil && gone.isStale(now: now))
    }

    /// Checks the argument lists only; no command is run.
    private static func commandTest(_ check: (String, Bool) -> Void) {
        let suite = "am-selftest-consent"
        if let d = UserDefaults(suiteName: suite) {
            d.removePersistentDomain(forName: suite)
            check("nothing is allowed before the user answers", Consent.Source.allCases.allSatisfy { !Consent.allows($0, in: d) })
            Consent.save([.claude], in: d)
            check("only what was ticked is allowed", Consent.allows(.claude, in: d) && !Consent.allows(.grok, in: d))
            d.removePersistentDomain(forName: suite)
        }
        check("command arguments", Command.claudeLogout.tool == "claude"
              && Accounts.claudeSignInCommand == "claude auth login"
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

    private static func projectTests(_ check: (String, Bool) -> Void) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func before(_ seconds: Double) -> Date { now.addingTimeInterval(-seconds) }

        // Window layout tokens and width-threshold state stay intact.
        check("layout tokens preserved",
              Theme.simpleMin == NSSize(width: 280, height: 80)
              && Theme.simpleWidth == Theme.simpleMin.width
              && Theme.panelMin == NSSize(width: 320, height: 260)
              && Theme.panelMaxWidth == 560
              && Theme.daemonLogUpdatedMinWidth == 380)

        let layout = PanelLayoutState(initialWidth: 280)
        var layoutOK = !layout.showLogUpdated
        layout.update(width: 379)
        layoutOK = layoutOK && !layout.showLogUpdated
        layout.update(width: 380)
        layoutOK = layoutOK && layout.showLogUpdated
        layout.update(width: 559)
        layoutOK = layoutOK && layout.showLogUpdated
        layout.update(width: 560)
        layoutOK = layoutOK && layout.showLogUpdated
        layout.update(width: 0) // transient zero width does not reset layout flags
        layoutOK = layoutOK && layout.showLogUpdated
        layout.update(width: 320)
        layoutOK = layoutOK && !layout.showLogUpdated
        check("panel layout width thresholds", layoutOK)

        // Project path & Claude folder normalization match the same repo.
        let pPath = Parse.projectFromPath("/Users/alice/Documents/agent-monitor/")
        let pURI = Parse.projectFromPath("file:///Users/alice/Documents/agent-monitor")
        let pFolder = Parse.projectFromClaudeFolder("-Users-alice-Documents-agent-monitor", home: "/Users/alice")
        let pHome = Parse.projectFromClaudeFolder("-Users-alice", home: "/Users/alice")
        check("project identity path and folder match",
              pPath?.name == "agent-monitor" && pURI?.key == pPath?.key
              && pFolder?.name == "agent-monitor" && pFolder?.key == pPath?.key
              && pHome?.name == "Home")

        // Command classification & secret safety.
        let npmCmd = Parse.classifyCommand("API_KEY=supersecret npm install express")
        let pipCmd = Parse.classifyCommand("python3 -m pip install -r requirements.txt")
        let uvCmd = Parse.classifyCommand("cd /repo && uv sync")
        let curlCmd = Parse.classifyCommand("curl -H 'Authorization: Bearer secret123' https://private.example/x")
        check("dependency install classification",
              npmCmd.installTool == "npm" && !npmCmd.label.contains("supersecret")
              && pipCmd.installTool == "pip" && uvCmd.installTool == "uv")
        check("command label strips secrets",
              curlCmd.installTool == nil && !curlCmd.label.contains("secret123") && !curlCmd.label.contains("example"))

        // Transcript parsing: cwd, tool_use, pendingToolUse, progress lines, and loop detection.
        let toolLine = { (ts: String, cmd: String) in
            #"{"timestamp":""# + ts + #"","type":"assistant","cwd":"/Users/alice/Documents/agent-monitor","message":{"model":"claude-sonnet","content":[{"type":"tool_use","name":"Bash","input":{"command":""# + cmd + #""}}]}}"#
        }
        let progressLine = #"{"timestamp":"2026-01-02T03:10:00.000Z","type":"progress"}"#
        let tLoopText = [
            toolLine("2026-01-02T03:00:00.000Z", "npm test"),
            toolLine("2026-01-02T03:01:00.000Z", "npm test"),
            toolLine("2026-01-02T03:02:00.000Z", "npm test"),
            toolLine("2026-01-02T03:03:00.000Z", "npm test"),
            progressLine
        ].joined(separator: "\n")
        let tLoop = Parse.transcript(tLoopText, truncated: false)
        check("transcript cwd and pending tool",
              tLoop.projectName == "agent-monitor" && tLoop.pendingToolUse
              && tLoop.lastProgress != nil && tLoop.lastActivity != tLoop.lastProgress)
        check("transcript loop detected at 4 repeats", tLoop.repeatingAction == "Running npm test")
        let tNoLoop = Parse.transcript([
            toolLine("2026-01-02T03:00:00.000Z", "npm test"),
            toolLine("2026-01-02T03:01:00.000Z", "npm test"),
            toolLine("2026-01-02T03:02:00.000Z", "npm test")
        ].joined(separator: "\n"), truncated: false)
        check("transcript 3 repeats not a loop", tNoLoop.repeatingAction == nil)
        let tInstall = Parse.transcript(toolLine("2026-01-02T03:00:00.000Z", "npm ci"), truncated: false)
        check("transcript install tool detected", tInstall.installTool == "npm")

        // AgyLog parsing: workspace, install, heartbeat, and retry loop.
        let agyLogSample = [
            "I1203 13:00:00.000000 500 server.go:1] workspace=/Users/alice/Documents/agent-monitor",
            "I1203 13:01:00.000000 500 server.go:2] running command: npm install",
            "I1203 13:02:00.000000 500 server.go:3] retrying tool call attempt 1",
            "I1203 13:02:10.000000 500 server.go:3] retrying tool call attempt 2",
            "I1203 13:02:20.000000 500 server.go:3] retrying tool call attempt 3",
            "I1203 13:02:30.000000 500 server.go:3] retrying tool call attempt 4",
            "I1203 13:08:00.000000 500 server.go:9] heartbeat ok"
        ].joined(separator: "\n")
        let parsedAgyLog = Parse.agyLog(agyLogSample, truncated: false, now: now)
        check("agyLog workspace, install, heartbeat, loop",
              parsedAgyLog.projectName == "agent-monitor"
              && parsedAgyLog.installTool == "npm"
              && parsedAgyLog.repeatingAction == "Retrying step"
              && parsedAgyLog.lastProgress != parsedAgyLog.lastActivity)

        // Stuck detection: under threshold vs warning (5m+) vs danger (15m+).
        let repoKey = pPath?.key
        let freshClaude = ClaudeFiles(transcripts: [
            Transcript(id: "c1", modified: before(10), lastActivity: before(240), lastProgress: before(240),
                       projectKey: repoKey, projectName: "agent-monitor")
        ], running: true)
        check("no stuck warning under 5m",
              ProjectMonitor.analyze(agy: AgyFiles(), claude: freshClaude, now: now).warnings.isEmpty)

        let stuckClaude6m = ClaudeFiles(transcripts: [
            Transcript(id: "c1", modified: before(10), lastActivity: before(10), lastProgress: before(360),
                       projectKey: repoKey, projectName: "agent-monitor")
        ], running: true)
        let snap6m = ProjectMonitor.analyze(agy: AgyFiles(), claude: stuckClaude6m, now: now)
        check("stuck warning at 6m",
              snap6m.warnings.count == 1 && snap6m.warnings[0].kind == .stuckNoProgress
              && snap6m.warnings[0].severity == .warning)

        let stuckClaude16m = ClaudeFiles(transcripts: [
            Transcript(id: "c1", modified: before(10), lastActivity: before(10), lastProgress: before(960),
                       projectKey: repoKey, projectName: "agent-monitor")
        ], running: true)
        let snap16m = ProjectMonitor.analyze(agy: AgyFiles(), claude: stuckClaude16m, now: now)
        check("stuck escalates to danger at 16m",
              snap16m.warnings.first?.severity == .danger)

        // Pending tool stuck between 5m and 30m, expires after 30m.
        let pendingStuck = ClaudeFiles(transcripts: [
            Transcript(id: "c2", modified: before(420), lastActivity: before(420), lastProgress: before(420),
                       projectKey: repoKey, projectName: "agent-monitor", pendingToolUse: true)
        ], running: false)
        let pendingExpired = ClaudeFiles(transcripts: [
            Transcript(id: "c2", modified: before(2100), lastActivity: before(2100), lastProgress: before(2100),
                       projectKey: repoKey, projectName: "agent-monitor", pendingToolUse: true)
        ], running: false)
        check("pending tool stuck window 5m..30m",
              ProjectMonitor.analyze(agy: AgyFiles(), claude: pendingStuck, now: now)
                .warnings.contains(where: { $0.kind == .stuckNoProgress })
              && ProjectMonitor.analyze(agy: AgyFiles(), claude: pendingExpired, now: now).warnings.isEmpty)

        // Antigravity unended log stuck between 5m..30m, cleared by a newer saved run.
        let agyUnended = AgyFiles(
            log: AgyLog(runStart: before(600), lastActivity: before(420), lastProgress: before(420), ended: false),
            logModified: before(420), running: false)
        let agyClearedByRun = AgyFiles(
            run: AgyRun(status: "OK", isError: false, modified: before(60)),
            log: AgyLog(runStart: before(600), lastActivity: before(420), lastProgress: before(420), ended: false),
            logModified: before(420), running: false)
        check("agy unended log stuck until newer run finishes",
              ProjectMonitor.analyze(agy: agyUnended, claude: ClaudeFiles(), now: now)
                .warnings.contains(where: { $0.kind == .stuckNoProgress && $0.agents == [.antigravity] })
              && ProjectMonitor.analyze(agy: agyClearedByRun, claude: ClaudeFiles(), now: now).warnings.isEmpty)

        // Looping warning only when active.
        let loopingActive = ClaudeFiles(transcripts: [
            Transcript(id: "c3", modified: before(10), lastActivity: before(10), lastProgress: before(10),
                       projectKey: repoKey, projectName: "agent-monitor", repeatingAction: "Running npm test")
        ], running: true)
        let loopingIdle = ClaudeFiles(transcripts: [
            Transcript(id: "c3", modified: before(600), lastActivity: before(600), lastProgress: before(600),
                       projectKey: repoKey, projectName: "agent-monitor", repeatingAction: "Running npm test")
        ], running: false)
        check("loop warning active only",
              ProjectMonitor.analyze(agy: AgyFiles(), claude: loopingActive, now: now)
                .warnings.contains(where: { $0.kind == .stuckLooping })
              && ProjectMonitor.analyze(agy: AgyFiles(), claude: loopingIdle, now: now).warnings.isEmpty)

        // Same-repo concurrent work: Antigravity + Claude grouped into one project.
        let agyActiveRepo = AgyFiles(
            log: AgyLog(runStart: before(30), lastActivity: before(5), lastProgress: before(5),
                        ended: false, model: "gemini-2.5-pro",
                        projectKey: repoKey, projectName: "agent-monitor", currentAction: "Running tests"),
            logModified: before(5), running: true)
        let claudeActiveRepo = ClaudeFiles(transcripts: [
            Transcript(id: "c4", modified: before(5), lastActivity: before(5), lastProgress: before(5),
                       projectKey: repoKey, projectName: "agent-monitor", currentAction: "Editing files")
        ], running: true)
        let sameRepoSnap = ProjectMonitor.analyze(agy: agyActiveRepo, claude: claudeActiveRepo, now: now)
        check("same-repo Claude + Antigravity grouped and warned",
              sameRepoSnap.inProgress.count == 1
              && sameRepoSnap.inProgress[0].tasks.count == 2
              && sameRepoSnap.warnings.contains(where: { $0.kind == .duplicateRepo
                  && $0.agents.contains(.antigravity) && $0.agents.contains(.claude) }))

        // Two Claude sessions running in the same repo.
        let twoClaudeSameRepo = ClaudeFiles(transcripts: [
            Transcript(id: "c5", modified: before(10), lastActivity: before(10), lastProgress: before(10),
                       projectKey: repoKey, projectName: "agent-monitor"),
            Transcript(id: "c6", modified: before(20), lastActivity: before(20), lastProgress: before(20),
                       projectKey: repoKey, projectName: "agent-monitor")
        ], running: true)
        let twoClaudeSnap = ProjectMonitor.analyze(agy: AgyFiles(), claude: twoClaudeSameRepo, now: now)
        check("two Claude sessions in same repo warned",
              twoClaudeSnap.warnings.contains(where: { $0.kind == .duplicateRepo && $0.message.contains("2 Claude") }))

        // Duplicate dependency install in the same repo (danger severity).
        let agyInstall = AgyFiles(
            log: AgyLog(runStart: before(30), lastActivity: before(5), lastProgress: before(5),
                        ended: false, projectKey: repoKey, projectName: "agent-monitor",
                        currentAction: "Installing npm packages", installTool: "npm", installAt: before(5)),
            logModified: before(5), running: true)
        let claudeInstall = ClaudeFiles(transcripts: [
            Transcript(id: "c7", modified: before(5), lastActivity: before(5), lastProgress: before(5),
                       projectKey: repoKey, projectName: "agent-monitor",
                       currentAction: "Installing npm packages", installTool: "npm", installAt: before(5))
        ], running: true)
        let dupInstallSnap = ProjectMonitor.analyze(agy: agyInstall, claude: claudeInstall, now: now)
        check("duplicate npm install warned as danger",
              dupInstallSnap.warnings.contains(where: { $0.kind == .duplicateInstall
                  && $0.severity == .danger && $0.message.contains("Duplicate npm install") })
              && !dupInstallSnap.warnings.contains(where: { $0.kind == .duplicateRepo }))

        // Recent finished install within 5m + active install triggers duplicate install; different repos do not.
        let otherKey = Parse.projectFromPath("/Users/alice/Documents/other-app")?.key
        let claudeRecentInstall = ClaudeFiles(transcripts: [
            Transcript(id: "c8", modified: before(120), lastActivity: before(120), lastProgress: before(120),
                       projectKey: repoKey, projectName: "agent-monitor",
                       installTool: "npm", installAt: before(120))
        ], running: false)
        let claudeOtherRepoInstall = ClaudeFiles(transcripts: [
            Transcript(id: "c9", modified: before(5), lastActivity: before(5), lastProgress: before(5),
                       projectKey: otherKey, projectName: "other-app",
                       installTool: "npm", installAt: before(5))
        ], running: true)
        check("recent install within 5m triggers duplicate; other repo does not",
              ProjectMonitor.analyze(agy: agyInstall, claude: claudeRecentInstall, now: now)
                .warnings.contains(where: { $0.kind == .duplicateInstall })
              && ProjectMonitor.analyze(agy: agyInstall, claude: claudeOtherRepoInstall, now: now).warnings.isEmpty)

        // Unknown-project Antigravity still appears in Projects without false same-repo warning,
        // and hiding an agent removes its projects and warnings.
        let agyUnknown = AgyFiles(
            log: AgyLog(runStart: before(20), lastActivity: before(5), lastProgress: before(5), ended: false),
            logModified: before(5), running: true)
        let unknownSnap = ProjectMonitor.analyze(agy: agyUnknown, claude: claudeActiveRepo, now: now)
        let hiddenAgySnap = ProjectMonitor.analyze(agy: agyActiveRepo, claude: claudeActiveRepo, now: now,
                                                   showAntigravity: false, showClaude: true)
        check("unknown project shown cleanly and hidden agent excluded",
              unknownSnap.inProgress.count == 2 && unknownSnap.warnings.isEmpty
              && hiddenAgySnap.inProgress.count == 1
              && hiddenAgySnap.inProgress[0].tasks.count == 1
              && hiddenAgySnap.warnings.isEmpty)

        // COD-18 review regressions.
        let oldInstalls = ClaudeFiles(transcripts: ["i1", "i2"].map {
            Transcript(id: $0, modified: before(5), lastProgress: before(5), projectKey: repoKey,
                       installTool: "npm", installAt: before(3600))
        }, running: true)
        check("old finished installs are not duplicates",
              !ProjectMonitor.analyze(agy: AgyFiles(), claude: oldInstalls, now: now)
                .warnings.contains(where: { $0.kind == .duplicateInstall }))

        let toolUse = { (name: String, input: String) in
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":""# + name
                + #"","input":"# + input + "}]}}"
        }
        let repeats = { (lines: [String]) in
            Parse.transcript(lines.joined(separator: "\n"), truncated: false).repeatingAction
        }
        let edits = (1...4).map { toolUse("Edit", #"{"file_path":"/a","new_string":"\#($0)"}"#) }
        let searches = (1...4).map { toolUse("WebSearch", #"{"query":"q\#($0)"}"#) }
        check("different edits or searches are not a loop; identical ones are",
              repeats(edits) == nil && repeats(searches) == nil
              && repeats(Array(repeating: edits[0], count: 4)) == "Editing files")

        let done = Parse.transcript(
            #"{"type":"assistant","message":{"stop_reason":"end_turn","content":[]}}"#, truncated: false)
        let finishedTouched = ClaudeFiles(transcripts: [
            Transcript(id: "d1", modified: before(10), lastProgress: before(3600), turnEnded: done.turnEnded)
        ], running: true)
        check("finished turn is never stuck",
              done.turnEnded
              && ProjectMonitor.analyze(agy: AgyFiles(), claude: finishedTouched, now: now).warnings.isEmpty)

        let pingLog = Parse.agyLog("I1203 13:00:00.000000 500 s.go:1] start\n"
            + "I1203 13:05:00.000000 500 s.go:2] running command: mapping files", truncated: false, now: now)
        let realPing = Parse.agyLog("I1203 13:00:00.000000 500 s.go:1] start\n"
            + "I1203 13:05:00.000000 500 s.go:2] ping ok", truncated: false, now: now)
        check("only the word ping is a heartbeat",
              pingLog.currentAction != nil && pingLog.lastProgress == pingLog.lastActivity
              && realPing.lastProgress != realPing.lastActivity)

        check("multi-line install detected",
              Parse.classifyCommand("cd /repo\nnpm install").installTool == "npm")
        check("yarn --version is not an install",
              Parse.classifyCommand("yarn --version").installTool == nil
              && Parse.classifyCommand("yarn").installTool == "yarn")

        let staleRunAgy = AgyFiles(
            run: AgyRun(isError: false, modified: before(3600), projectKey: repoKey),
            log: AgyLog(runStart: before(30), lastProgress: before(5)),
            logModified: before(5), running: true)
        check("earlier run's repo is not borrowed",
              !ProjectMonitor.analyze(agy: staleRunAgy, claude: claudeActiveRepo, now: now)
                .warnings.contains(where: { $0.kind == .duplicateRepo }))

        check("underscore and space paths match their Claude folder",
              Parse.projectFromPath("/Users/alice/Code/my_app 2")?.key
              == Parse.projectFromClaudeFolder("-Users-alice-Code-my-app-2", home: "/Users/alice")?.key)

        check("inactive daemon is not shown as active",
              !DaemonStatusBar.isHealthy("inactive") && !DaemonStatusBar.isHealthy("not running")
              && DaemonStatusBar.isHealthy("active") && DaemonStatusBar.isHealthy("running"))

        // Menu-bar cup state, Dock ring fraction and failure alerts.
        let later = { (seconds: TimeInterval) in now.addingTimeInterval(seconds) }
        var activity = JobActivity()
        check("icon idle before any job",
              !activity.update(active: [], now: now) && activity.iconState(now: now) == .idle
              && activity.dockFraction(now: now) == nil)
        _ = activity.update(active: ["a", "b"], now: now)
        check("icon running with an empty ring",
              activity.iconState(now: now) == .running && activity.dockFraction(now: now) == 0)
        _ = activity.update(active: ["b"], now: later(1))
        check("dock fraction is finished jobs over jobs seen", activity.dockFraction(now: later(1)) == 0.5)
        let finished = activity.update(active: [], now: later(2))
        check("icon done, then idle with no ring",
              finished && activity.iconState(now: later(3)) == .done && activity.dockFraction(now: later(3)) == 1
              && !activity.update(active: [], now: later(3))
              && activity.iconState(now: later(2 + JobActivity.doneDuration)) == .idle
              && activity.dockFraction(now: later(2 + JobActivity.doneDuration)) == nil)
        _ = activity.update(active: ["c"], now: later(4))
        check("a new job starts a new ring",
              activity.iconState(now: later(4)) == .running && activity.dockFraction(now: later(4)) == 0)
        check("a running task has the same id after sessions reorder",
              JobActivity.activeIDs(in: twoClaudeSnap) == ["claude-c5", "claude-c6"]
              && JobActivity.activeIDs(in: sameRepoSnap) == ["agy", "claude-c4"])

        let job = { (id: String, failed: Bool, at: TimeInterval) in
            JobOutcome(id: id, agent: .claude, failed: failed, finished: now.addingTimeInterval(at))
        }
        var failures = FailureTracker(since: now)
        check("failures from before launch and successes are silent",
              failures.newFailures(in: [job("old", true, -60), job("ok", false, 1)]).isEmpty)
        check("a new failure fires once",
              failures.newFailures(in: [job("ok", true, 2)]).map(\.id) == ["ok"]
              && failures.newFailures(in: [job("ok", true, 2)]).isEmpty
              && failures.newFailures(in: [job("ok", true, 3)]).isEmpty)
        check("an older result of the same job does not re-fire",
              failures.newFailures(in: [job("r", true, 4), job("r", false, 5)]).count == 1
              && failures.newFailures(in: [job("r", true, 4), job("r", false, 5)]).isEmpty
              && failures.newFailures(in: [job("r", true, 4)]).isEmpty)
        check("failed result files become failed outcomes",
              FailureTracker.outcomes(agy: AgyFiles(run: AgyRun(id: "x", isError: true, modified: now)),
                                      claude: ClaudeFiles())
              == [JobOutcome(id: "\(Provider.antigravity.rawValue)-x", agent: .antigravity,
                             failed: true, finished: now)])
    }

    private static func tokenTests(_ check: (String, Bool) -> Void) {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = Date()
        let stamp = iso.string(from: now), old = iso.string(from: now.addingTimeInterval(-3 * 86_400))
        func reply(_ id: String, _ at: String, out: Int) -> String {
            #"{"type":"assistant","timestamp":"\#(at)","message":{"id":"\#(id)","content":[{"type":"text","text":"secret"}],"#
            + #""usage":{"input_tokens":10,"output_tokens":\#(out),"cache_read_input_tokens":100}}}"#
        }
        let user = #"{"type":"user","timestamp":"\#(stamp)","message":{"content":"hi \"usage\" assistant"}}"#
        let usage = Parse.replyUsage([reply("m1", stamp, out: 5), reply("m1", stamp, out: 7), user].joined(separator: "\n"))
        check("reply usage reads assistant lines only", usage.count == 2 && usage.allSatisfy { $0.id == "m1" })
        check("reply usage keeps token counts", usage.last?.tokens == Tokens(input: 10, output: 7, cacheRead: 100))

        check("result head is recognised",
              Parse.looksLikeClaudeResult(Data(#"{ "type": "result", "subtype": "success""#.utf8))
              && Parse.looksLikeClaudeResult(Data(#"{"type":"result","is_error":false"#.utf8)))
        check("other JSON is not a result",
              !Parse.looksLikeClaudeResult(Data(#"{"lastBreak":1}"#.utf8))
              && !Parse.looksLikeClaudeResult(Data(#"[{"type":"result"}]"#.utf8)))

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agent-monitor-selftest-\(getpid())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("s.jsonl")
        func write(_ text: String) {
            try? text.write(to: file, atomically: false, encoding: .utf8)
        }
        func append(_ text: String) {
            guard let h = try? FileHandle(forWritingTo: file) else { return }
            _ = try? h.seekToEnd()
            h.write(Data(text.utf8))
            try? h.close()
        }
        let ledger = TokenLedger()
        func total() -> Int? {
            guard let f = Files.info(file.path) else { return nil }
            return ledger.update([f], now: now)[f.path]?.total
        }
        write(reply("a", old, out: 50) + "\n" + reply("b", stamp, out: 5) + "\n" + reply("b", stamp, out: 9) + "\n")
        check("ledger counts today's replies once each", total() == 10 + 9 + 100)
        append(reply("c", stamp, out: 1))
        check("ledger waits for a whole line", total() == 119)
        append("\n" + reply("c", stamp, out: 2) + "\n")
        check("ledger reads only what was added", total() == 119 + 112)
        write(reply("d", stamp, out: 3) + "\n")
        check("ledger starts over when a file is replaced", total() == 113)
        let quiet = dir.appendingPathComponent("quiet.jsonl")
        try? (reply("e", old, out: 4) + "\n").write(to: quiet, atomically: false, encoding: .utf8)
        check("ledger drops sessions with no tokens today",
              Files.info(quiet.path).map { ledger.update([$0], now: now).isEmpty } ?? false)
    }

    private static func grokStatusTests(_ check: (String, Bool) -> Void) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func reading(_ source: GrokReading.Source) -> GrokReading {
            GrokReading(source: source, plan: "SuperGrok", percentUsed: 40, reset: nil, creditsUsd: nil,
                        updated: now, staleAfter: now.addingTimeInterval(3_600))
        }
        var state = GrokUsageState()
        check("grok status before any data", state.sourceText(now: now) == "No usage data yet")
        state.apply(.reading(reading(.file)), cache: nil, now: now)
        check("grok status names the file", state.sourceText(now: now) == "Usage file"
              && state.statusColor(now: now) == Theme.success)
        check("grok status says stale once past staleAfter",
              state.sourceText(now: now.addingTimeInterval(7_200)) == "Usage file, stale"
              && state.statusColor(now: now.addingTimeInterval(7_200)) == Theme.warning)
        state.apply(.failed("it could not be parsed"), cache: nil, now: now)
        check("grok status keeps old values, marked stale, after a failed read",
              state.sourceText(now: now) == "Usage file, stale" && state.warning != nil)
        var cacheOnly = GrokUsageState()
        cacheOnly.apply(.missing, cache: reading(.cache), now: now)
        check("grok status names the cache", cacheOnly.sourceText(now: now) == "Grok Bot cache")
        var failedEmpty = GrokUsageState()
        failedEmpty.apply(.failed("it could not be read"), cache: nil, now: now)
        check("grok status with only a failure", failedEmpty.sourceText(now: now) == "No usage data"
              && failedEmpty.statusColor(now: now) == Theme.warning)
    }

    /// The Stream Deck pack: bundled by build.sh, saved by Settings. Writes only to a temporary folder.
    private static func streamDeckTests(_ check: (String, Bool) -> Void) {
        guard let source = StreamDeckPack.bundled else { return check("stream deck pack is in the app", false) }
        let fm = FileManager.default
        check("stream deck pack is in the app",
              StreamDeckPack.files.allSatisfy { fm.fileExists(atPath: source.appendingPathComponent($0).path) })
        let parent = fm.temporaryDirectory.appendingPathComponent("agentmonitor-deck-" + UUID().uuidString)
        defer { try? fm.removeItem(at: parent) }
        try? fm.createDirectory(at: parent, withIntermediateDirectories: true)
        for round in 1...2 {     // the second save replaces the first without failing
            let folder = try? StreamDeckPack.export(from: source, to: parent)
            check("stream deck pack saves (\(round))", folder?.lastPathComponent == StreamDeckPack.folderName
                  && StreamDeckPack.files.allSatisfy { name in
                      folder.map { fm.fileExists(atPath: $0.appendingPathComponent(name).path) } ?? false })
        }
        let script = parent.appendingPathComponent(StreamDeckPack.folderName + "/mac/claude-code.command").path
        check("stream deck Mac scripts are executable", fm.isExecutableFile(atPath: script))
    }

    private static func todoTests(_ check: (String, Bool) -> Void) {
        let sample = """
        # AI-TODO: shared list
        ## Now
        - [~] Polish models (Antigravity, 2026-12-15)
        - [ ] Send invite to user@example.com
        - [x] Finished item
        ## Deadlines
        - Dec 31: not a checkbox
        """
        let list = Parse.todoList(sample, id: "home", name: "AI-TODO")
        check("todo parser counts claimed, open, and done",
              list.claimedCount == 1 && list.openCount == 1 && list.doneCount == 1 && list.items.count == 2)
        check("todo parser extracts claimed owner and section",
              list.items[0].status == .claimed && list.items[0].title == "Polish models"
              && list.items[0].owner == "Antigravity, 2026-12-15" && list.items[0].section == "Now")
        check("todo parser masks emails",
              list.items[1].status == .open && list.items[1].title == "Send invite to [email hidden]")

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("agentmonitor-todo-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let emptyHome = root.appendingPathComponent("empty-home").path
        let plainProj = root.appendingPathComponent("plain-proj").path
        let toolkitProj = root.appendingPathComponent("toolkit-proj").path
        try? fm.createDirectory(atPath: emptyHome, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: plainProj, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: toolkitProj + "/toolkit", withIntermediateDirectories: true)
        try? "- [ ] Plain todo\n".write(toFile: plainProj + "/TODO.md", atomically: true, encoding: .utf8)
        try? "- [ ] Toolkit todo\n".write(toFile: toolkitProj + "/TODO.md", atomically: true, encoding: .utf8)

        let none = Store.readTodos(home: emptyHome, projectDirs: [plainProj])
        check("todos stay empty when Project Toolkit is not used", none.isEmpty && none.activeCount == 0)
        let withToolkit = Store.readTodos(home: emptyHome, projectDirs: [plainProj, toolkitProj])
        check("project TODO.md is read only when Project Toolkit is present",
              withToolkit.lists.count == 1 && withToolkit.lists[0].name == "toolkit-proj" && withToolkit.openCount == 1)
        try? sample.write(toFile: emptyHome + "/AI-TODO.md", atomically: true, encoding: .utf8)
        let withHome = Store.readTodos(home: emptyHome, projectDirs: [toolkitProj])
        check("home AI-TODO.md and toolkit project list both load",
              withHome.lists.count == 2 && withHome.claimedCount == 1 && withHome.openCount == 2)
    }

    private static func systemMonitorTests(_ check: (String, Bool) -> Void) {
        let collector = MetricsCollector()
        _ = collector.sample(frontmostBundleID: nil)
        Thread.sleep(forTimeInterval: 0.25)
        let snap = collector.sample(frontmostBundleID: nil)

        check("system memory metrics populated",
              snap.memory.totalBytes > 0 && snap.memory.usedBytes > 0 && snap.memory.usedBytes <= snap.memory.totalBytes)
        check("system cpu metrics populated",
              snap.cpu.coreCount > 0 && snap.cpu.totalPercent >= 0 && snap.cpu.totalPercent <= 100.1)
        check("system process groups populated",
              snap.trackedProcessCount > 0 && !snap.groupsByMemory.isEmpty)

        let helperPath = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"
        check("bundle path collapses nested helper app",
              collector.extractTopAppBundlePath(from: helperPath) == "/Applications/Google Chrome.app"
              && collector.extractTopAppBundlePath(from: "/usr/bin/python3") == nil)

        let leakSeries: [UInt64] = [300, 340, 390, 450, 520].map { $0 * 1_048_576 }
        let leakAlerts = MetricsCollector.evaluateAlerts(
            footprints: leakSeries, totalMem: leakSeries.last!, totalCPU: 15, highCPUStreak: 0,
            isBackground: true, isProtected: false, totalRAM: 32 * 1_073_741_824, memoryPressure: .normal)
        check("system monitor detects runaway leak", leakAlerts.contains(.runawayLeak))

        let cpuAlerts = MetricsCollector.evaluateAlerts(
            footprints: [100 * 1_048_576], totalMem: 100 * 1_048_576, totalCPU: 165.0, highCPUStreak: 2,
            isBackground: false, isProtected: false, totalRAM: 32 * 1_073_741_824, memoryPressure: .normal)
        check("system monitor detects cpu hog", cpuAlerts.contains(.cpuHog))

        let protectedAlerts = MetricsCollector.evaluateAlerts(
            footprints: leakSeries, totalMem: 12 * 1_073_741_824, totalCPU: 250.0, highCPUStreak: 5,
            isBackground: true, isProtected: true, totalRAM: 32 * 1_073_741_824, memoryPressure: .critical)
        check("protected system process never alerts", protectedAlerts.isEmpty)
        check("system byte formatting", Fmt.bytes(2 * 1_073_741_824) == "2.00 GB" && Fmt.bytes(512 * 1_048_576) == "512 MB")
    }
}
