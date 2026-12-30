using System.Text;
using System.Text.Json;
using AgentMonitor;

// The only test suite for the Windows build. `dotnet run --project windows/SelfTest` prints PASS or
// FAIL per check and exits 0 or 1. Nothing here touches the real home folder or the real tools.

var failures = 0;
var total = 0;
void Check(bool ok, string name)
{
    total++;
    if (!ok) failures++;
    Console.WriteLine($"{(ok ? "PASS" : "FAIL")}  {name}");
}
void Eq<T>(T actual, T expected, string name) =>
    Check(EqualityComparer<T>.Default.Equals(actual, expected), ok(actual, expected, name));
string ok<T>(T actual, T expected, string name) => EqualityComparer<T>.Default.Equals(actual, expected) ? name : $"{name} (got {actual}, wanted {expected})";
byte[] B(string s) => Encoding.UTF8.GetBytes(s);

var root = Path.Combine(Path.GetTempPath(), "agent-monitor-selftest-" + Guid.NewGuid().ToString("N")[..8]);
Directory.CreateDirectory(root);
Paths.Home = Path.Combine(root, "home"); Paths.Temp = Path.Combine(root, "tmp");
Paths.Roaming = Path.Combine(root, "roaming"); Paths.Local = Path.Combine(root, "local");
Directory.CreateDirectory(Paths.Home); Directory.CreateDirectory(Paths.Temp);
ErrorLog.Shared = new ErrorLog(Paths.LogFolder);
UsageLog.Shared = new UsageLog(Paths.LogFolder);

var now = new DateTimeOffset(2026, 12, 6, 15, 0, 0, TimeSpan.Zero);

// MARK: Text helpers
Eq(Parse.MaskEmails("mail me@example.com now"), "mail [email hidden] now", "email is masked");
Eq(Parse.OneLine("a\n  b\tc"), "a b c", "one line collapses whitespace");
Check(Parse.OneLine(new string('x', 300), 20).Length == 20 && Parse.OneLine(new string('x', 300), 20).EndsWith('…'), "one line clips with an ellipsis");
Check(!Parse.OneLine("x@" + new string('y', 200) + ".com", 10).Contains('@'), "an email is masked before clipping");
Eq(Parse.ShortId("abcdef1234567"), "abcdef12", "short id keeps 8 characters");

// MARK: Project identity
Eq(Parse.ProjectFromPath(@"C:\Users\me\Developer\crema-clip")?.Name, "crema-clip", "windows path name");
Eq(Parse.ProjectFromPath(@"C:\Users\me\Developer\crema-clip")?.Key, "c--users-me-developer-crema-clip", "windows path key matches Claude's folder name");
Eq(Parse.ProjectFromPath("/Users/me/Developer/crema-clip/")?.Name, "crema-clip", "unix path name, trailing slash");
Eq(Parse.ProjectFromPath("file:///C:/Users/me/My%20App")?.Name, "My App", "file URI is decoded");
Check(Parse.ProjectFromPath("/") is null && Parse.ProjectFromPath("  ") is null, "root and blank are not projects");
Eq(Parse.ProjectFromClaudeFolder("C--Users-me-Developer-crema-clip", @"C:\Users\me")?.Name, "crema-clip", "claude folder drops home and parent prefix");
Eq(Parse.ProjectFromClaudeFolder("-Users-sk-Developer-agent-monitor", "/Users/sk")?.Name, "agent-monitor", "mac claude folder still works");
Eq(Parse.ProjectFromClaudeFolder("C--Users-me", @"C:\Users\me")?.Name, "Home", "the home folder itself is Home");
Eq(Parse.ProjectFromClaudeFolder("C--Users-me-Developer-crema-clip", @"C:\Users\me")?.Key, "c--users-me-developer-crema-clip", "folder key is lowercased encoding");

// MARK: Commands
Eq(Parse.ClassifyCommand("npm install left-pad").InstallTool, "npm", "npm install is an install");
Eq(Parse.ClassifyCommand("cd x && pip install requests").InstallTool, "pip", "install after && is found");
Eq(Parse.ClassifyCommand("C:\\Python\\python.exe -m pip install foo").InstallTool, "pip", "python -m pip install");
Eq(Parse.ClassifyCommand("winget install Foo.Bar").InstallTool, "winget", "winget install");
Eq(Parse.ClassifyCommand("git status --short").Label, "Running git status", "git label");
Eq(Parse.ClassifyCommand("FOO=bar pytest -q").Label, "Running tests", "env assignment is skipped");
Eq(Parse.ClassifyCommand("curl https://x.example/?token=SECRET").Label, "Running curl", "label never holds arguments");
Eq(Parse.ClassifyCommand("sudo   ls  -la").Signature, Parse.ClassifyCommand("sudo ls -la").Signature, "hash ignores whitespace");
var same = Enumerable.Repeat((1UL, "x"), 4).ToList();
Eq(Parse.DetectRepeatingAction(same), "x", "four of the same in a row is a loop");
Check(Parse.DetectRepeatingAction(same.Take(3).ToList()) is null, "three is not a loop");

// MARK: Antigravity
var agy = Parse.AgyRunFrom(B("""{"conversation_id":"abcdef123456","status":"SUCCESS","duration_seconds":12.5,"num_turns":3,"usage":{"total_tokens":900},"cwd":"C:\\w\\proj","response":"done"}"""), now);
Eq(agy?.Id, "abcdef12", "agy run id");
Check(agy is { IsError: false, TotalTokens: 900, Turns: 3 }, "agy run fields");
Check(agy?.Note is null, "an agy reply is never kept");
Eq(agy?.ProjectName, "proj", "agy run project from cwd");
Check(Parse.AgyRunFrom(B("""{"conversation_id":"x","status":"ERROR"}"""), now)?.IsError == true, "agy ERROR status is an error");
Check(Parse.AgyRunFrom(B("""{"conversation_id":"x","status":"ok","error":"boom"}"""), now)?.IsError == true, "agy error field is an error");
Check(Parse.AgyRunFrom(B("not json"), now) is null && Parse.AgyRunFrom(B("{}"), now) is null, "agy rejects non-results");

var glog = "I1206 14:59:00.000000   111 server.go:1] Starting workspace_uri=file:///C:/w/proj\n"
         + "I1206 14:59:30.000000   111 x.go:2] model gemini-3-pro request\n"
         + "I1206 14:59:40.000000   111 x.go:3] heartbeat ok\n"
         + "I1206 14:59:50.000000   111 x.go:4] running command npm install left-pad\n";
var log = Parse.AgyLogFrom(glog, false, now);
Eq(log.ProjectName, "proj", "agy log project from workspace_uri");
Eq(log.Model, "gemini-3-pro", "agy log model");
Eq(log.InstallTool, "npm", "agy log install");
Check(log.LastProgress is { } lp && lp.ToLocalTime().Second == 50, "heartbeat does not count as progress");
Check(!log.Ended && Parse.AgyLogFrom(glog + "I1206 14:59:59.000000   111 x.go:5] Language server shutting down\n", false, now).Ended, "shutdown line ends the run");
var twoRuns = glog + "I1206 15:00:00.000000   222 x.go:1] new process\n";
Check(Parse.AgyLogFrom(twoRuns, false, now).InstallTool is null, "a new process id starts a fresh run");
Eq(Parse.DaemonState("Daemon state = not running\nDaemon state = active\n"), "active", "last daemon state wins");

// MARK: Claude results
var run = Parse.ClaudeRunFrom(B("""{"type":"result","subtype":"success","is_error":false,"session_id":"sess12345","total_cost_usd":0.1234,"duration_ms":4000,"num_turns":2,"usage":{"input_tokens":10,"output_tokens":20,"cache_read_input_tokens":30,"cache_creation_input_tokens":40},"modelUsage":{"claude-b":{}, "claude-a":{}},"permission_denials":[1,2]}"""), now);
Check(run is { IsError: false, Denials: 2, Turns: 2 }, "claude run fields");
Eq(run?.Tokens?.Total, 100L, "claude run tokens");
Eq(string.Join(",", run?.Models ?? Array.Empty<string>()), "claude-a,claude-b", "models sorted");
Eq(run?.Duration, 4.0, "duration is seconds");
Check(Parse.ClaudeRunFrom(B("""[{"type":"system"},{"type":"result","subtype":"error_max_turns","session_id":"s"}]"""), now)?.IsError == true, "verbose array uses the last result; error subtype is an error");
Check(Parse.ClaudeRunFrom(B("""{"hello":1}"""), now) is null, "claude rejects non-results");
Check(Parse.LooksLikeClaudeResult(B("{ \"type\": \"result\", \"x\":1")) && !Parse.LooksLikeClaudeResult(B("{\"type\":\"other\"}")) && !Parse.LooksLikeClaudeResult(B("[{\"type\":\"result\"}]")), "result sniffing");
Check(Parse.Auth(B("""{"loggedIn":true,"authMethod":"oauth","subscriptionType":"max"}""")) is { LoggedIn: true } a && a.Text == "Signed in - max (oauth)", "auth status text");
Eq(Parse.Auth(B("""{"loggedIn":false}"""))?.Text, "Not signed in", "signed out text");

// MARK: Transcripts
string Line(string type, string ts, string extra = "", string msg = "") =>
    $$"""{"type":"{{type}}","timestamp":"{{ts}}","cwd":"C:\\Users\\me\\proj"{{extra}}{{(msg == "" ? "" : ",\"message\":" + msg)}}}""";
var tr = string.Join("\n", new[]
{
    Line("user", "2026-12-06T14:00:00.000Z"),
    Line("assistant", "2026-12-06T14:00:05.000Z", msg: """{"id":"m1","model":"claude-x","usage":{"input_tokens":5,"output_tokens":7},"content":[{"type":"tool_use","name":"Bash","input":{"command":"npm install a"}}]}"""),
    Line("assistant", "2026-12-06T14:00:05.500Z", msg: """{"id":"m1","model":"claude-x","usage":{"input_tokens":5,"output_tokens":7},"content":[{"type":"text","text":"SECRET PROMPT TEXT"}]}"""),
}) + "\n";
var t = Parse.TranscriptFrom(tr, false);
Eq(t.Tokens?.Total, 12L, "repeated usage for one reply counts once");
Check(t.PendingToolUse && t.CurrentAction == "Installing npm packages", "a tool call with no result yet is pending, with a safe label");
Eq(t.InstallTool, "npm", "install seen in transcript");
Eq(t.ProjectName, "proj", "transcript project from cwd");
Eq(t.Model, "claude-x", "transcript model");
Check(!JsonSerializer.Serialize(t).Contains("SECRET"), "reply text is never kept");
var ended = Parse.TranscriptFrom(Line("assistant", "2026-12-06T14:01:00.000Z", msg: """{"stop_reason":"end_turn","content":[{"type":"text","text":"hi"}]}""") + "\n", false);
Check(ended.TurnEnded && !ended.PendingToolUse, "end_turn finishes the turn");
var looping = Parse.TranscriptFrom(string.Join("\n", Enumerable.Range(0, 5).Select(i =>
    Line("assistant", $"2026-12-06T14:00:0{i}.000Z", msg: """{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"a"}}]}"""))) + "\n", false);
Eq(looping.RepeatingAction, "Reading files", "five identical tool calls are a loop");

// MARK: Token ledger
var projDir = Path.Combine(Paths.ClaudeProjects, "C--Users-me-proj");
Directory.CreateDirectory(projDir);
var sessionFile = Path.Combine(projDir, "abcd1234-0000.jsonl");
string Reply(string id, string ts, int input, int output) =>
    Line("assistant", ts, msg: $$"""{"id":"{{id}}","usage":{"input_tokens":{{input}},"output_tokens":{{output}}},"content":[]}""") + "\n";
var todayStamp = DateTimeOffset.Now.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'");
var yesterdayStamp = DateTimeOffset.Now.AddDays(-1).ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'");
File.WriteAllText(sessionFile, Reply("a", yesterdayStamp, 1000, 1000) + Reply("b", todayStamp, 10, 20) + Reply("b", todayStamp, 10, 25) + "{\"partial\":");
var ledger = new TokenLedger();
FileRecord Rec(string p) => Files.Info(p)!;
var got = ledger.Update(new[] { Rec(sessionFile) }, DateTimeOffset.Now);
Eq(got.GetValueOrDefault(sessionFile).Total, 35L, "ledger counts today's last reply per id, not yesterday's, and not a half-written line");
File.AppendAllText(sessionFile, "}\n" + Reply("c", todayStamp, 1, 1));
got = ledger.Update(new[] { Rec(sessionFile) }, DateTimeOffset.Now);
Eq(got.GetValueOrDefault(sessionFile).Total, 35L + 2, "ledger reads only what the file gained once the partial line is finished");
File.WriteAllText(sessionFile, Reply("z", todayStamp, 3, 4));
got = ledger.Update(new[] { Rec(sessionFile) }, DateTimeOffset.Now);
Eq(got.GetValueOrDefault(sessionFile).Total, 7L, "ledger starts over when a file shrinks");
Check(ledger.Update(Array.Empty<FileRecord>(), DateTimeOffset.Now).Count == 0, "ledger forgets files that are gone");
got = ledger.Update(new[] { Rec(sessionFile) }, DateTimeOffset.Now.AddDays(1));
Check(got.Count == 0, "ledger resets at midnight");

// MARK: Agy usage
var usageJson = """{"status":"SUCCESS","command":{"data":{"groups":[{"name":"Gemini","buckets":[{"window":"5h","remaining_fraction":0.25,"reset_time":"2026-12-06T18:00:00Z"},{"window":"weekly","remaining_fraction":0.9,"reset_time":"1970-01-01T00:00:00Z"},{"name":"Flash Remaining","remaining_fraction":1.5}]}]}}}""";
var u = AgyUsage.Parse(B(usageJson));
Check(u is UsageResult.Usage { Quota.Limits.Count: 2 }, "usage keeps two valid buckets and drops the out-of-range one");
var quota = ((UsageResult.Usage)u).Quota;
Eq(quota.Limits[0].PercentText, "25% remaining", "percent text");
Eq(quota.Limits[0].UsedFraction, 0.75, "bars fill the used part");
Check(quota.Limits[1].Reset is null, "epoch reset means none");
Eq(quota.Headline?.Name, "5h limit", "headline is the fullest 5h limit");
Check(AgyUsage.Parse(B("noise before " + usageJson + " noise after")) is UsageResult.Usage, "JSON inside other text is found");
Check(AgyUsage.Parse(B("""{"status":"ERROR","error":"Please sign in"}""")) is UsageResult.NotSignedIn, "signed-out error is recognised");
Check(AgyUsage.Parse(B("Please log in first"), exit: 1) is UsageResult.NotSignedIn, "signed-out plain text is recognised");
Check(AgyUsage.Parse(B("garbage"), exit: 2) is UsageResult.Failed { Reason: "output could not be parsed (exit 2)" }, "garbage is a parse failure");
Check(AgyUsage.Parse(B("""{"status":"SUCCESS","command":{"data":{"groups":[]}}}""")) is UsageResult.Failed, "no buckets is a failure");

// MARK: Grok
var grokJson = """{"fetchedAt":"2026-12-06T14:00:00Z","percentUsed":42.5,"plan":"SuperGrok","resetAt":"2026-12-10T00:00:00Z","creditsLeftUsd":3.2,"sharedWithOtherApps":true,"bots":[{"name":"A","sharePercent":60},{"name":"B","sharePercent":400}]}""";
var gf = GrokUsage.ParseFile(B(grokJson));
Check(gf is { PercentUsed: 42.5, SharedWithOtherApps: true }, "grok file fields");
Eq(gf?.Bots.Count, 1, "a bot with a share above 100 is dropped");
Eq(gf?.Weekly.PercentText, "42.5% used", "grok weekly text");
Check(GrokUsage.ParseFile(B("""{"percentUsed":1}""")) is null && GrokUsage.ParseFile(B("""{"fetchedAt":"2026-12-06T14:00:00Z"}""")) is null, "grok file needs both fetchedAt and percentUsed");
string Base32(string s)
{
    const string alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
    var sb = new StringBuilder(); int buffer = 0, bits = 0;
    foreach (var by in Encoding.UTF8.GetBytes(s)) { buffer = (buffer << 8) | by; bits += 8; while (bits >= 5) { sb.Append(alphabet[(buffer >> (bits - 5)) & 31]); bits -= 5; } buffer &= (1 << bits) - 1; }
    if (bits > 0) sb.Append(alphabet[(buffer << (5 - bits)) & 31]);
    return sb.ToString();
}
Eq(Encoding.UTF8.GetString(GrokUsage.Base32(Base32("hello.weekly-usage.cache"))!), "hello.weekly-usage.cache", "base32 round trip");
Check(GrokUsage.IsCacheBlob(Base32("x.weekly-usage.cache") + ".blob"), "usage blob is recognised");
Check(!GrokUsage.IsCacheBlob(Base32("x.secret.cache") + ".blob") && !GrokUsage.IsCacheBlob("plain.blob") && !GrokUsage.IsCacheBlob(Base32("x.weekly-usage.cache") + ".txt"), "other blobs are ignored");
var cacheJson = """{"data":{"percentUsed":10,"nextResetMs":1796000000000,"prepaidBalanceCents":250,"readAtMs":1796500000000,"expiresAtMs":1796600000000}}""";
var gc = GrokUsage.ParseCache(B(cacheJson), null, DateTimeOffset.FromUnixTimeMilliseconds(1796550000000));
Check(gc is { PercentUsed: 10, CreditsUsd: 2.5 }, "grok cache fields");
Check(GrokUsage.ParseCache(B(cacheJson), null, DateTimeOffset.FromUnixTimeMilliseconds(1796700000000)) is null, "expired cache is ignored");
var state = new GrokUsageState();
state.Apply(new GrokFileResult.Reading(gf!), null, now);
Eq(state.SourceText(now), "Usage file", "grok source text");
Check(state.IsStale(now.AddHours(13)), "grok goes stale after 12 hours");
state.Apply(new GrokFileResult.Failed("it could not be read"), null, now);
Check(state.Reading is not null && state.IsStale(now) && state.Warning != null, "a failed read keeps the last values, marked stale");
var newer = gc! with { Updated = gf!.Updated.AddHours(1), StaleAfter = now.AddDays(1) };
Check(GrokUsageState.Choose(gf, newer, false, now) is { Source: GrokSource.Cache, SharedWithOtherApps: true }, "fresher cache wins but borrows bots and sharing from a current file");

// MARK: Projects and warnings
AgyFiles NoAgy() => new();
Transcript Tx(string id, string proj, double idleSeconds, bool turnEnded = false, bool pending = false, string? install = null) => new()
{
    Id = id, ProjectKey = proj, ProjectName = proj, Modified = now.AddSeconds(-idleSeconds),
    LastActivity = now.AddSeconds(-idleSeconds), LastProgress = now.AddSeconds(-idleSeconds),
    TurnEnded = turnEnded, PendingToolUse = pending, InstallTool = install, Installing = install != null,
};
ClaudeFiles Cl(bool running, params Transcript[] ts) => new() { Transcripts = ts, Running = running };

var s5 = ProjectMonitor.Analyze(NoAgy(), Cl(true, Tx("a", "p", 6 * 60)), now);
Check(s5.Warnings.Count == 1 && s5.Warnings[0].Kind == WarningKind.StuckNoProgress && s5.Warnings[0].Severity == WarningSeverity.Warning, "running with no progress for 6 min is a stuck warning");
var s15 = ProjectMonitor.Analyze(NoAgy(), Cl(true, Tx("a", "p", 16 * 60)), now);
Check(s15.Warnings[0].Severity == WarningSeverity.Danger, "16 min is danger");
Check(ProjectMonitor.Analyze(NoAgy(), Cl(true, Tx("a", "p", 6 * 60, turnEnded: true)), now).Warnings.Count == 0, "a finished turn is never stuck");
Check(ProjectMonitor.Analyze(NoAgy(), Cl(false, Tx("a", "p", 40 * 60, pending: true)), now).Warnings.Count == 0, "an unended job expires after 30 min");
var two = ProjectMonitor.Analyze(NoAgy(), Cl(true, Tx("a", "p", 10), Tx("b", "p", 20)), now);
Check(two.Warnings.Any(w => w.Kind == WarningKind.DuplicateRepo && w.Message == "2 Claude sessions running in p"), "two active sessions in one project warn");
var inst = ProjectMonitor.Analyze(NoAgy(), Cl(true, Tx("a", "p", 10, install: "npm"), Tx("b", "p", 20, install: "npm")), now);
Check(inst.Warnings.Count == 1 && inst.Warnings[0].Kind == WarningKind.DuplicateInstall && inst.Warnings[0].Message == "Duplicate npm install in p", "duplicate install explains the same-repo warning");
var diff = ProjectMonitor.Analyze(NoAgy(), Cl(true, Tx("a", "p", 10), Tx("b", "q", 20)), now);
Check(diff.Warnings.Count == 0 && diff.Projects.Count == 2, "different projects do not warn");
var hidden = ProjectMonitor.Analyze(NoAgy(), Cl(true, Tx("a", "p", 10), Tx("b", "p", 20)), now, showClaude: false);
Check(hidden.Projects.Count == 0, "a hidden agent is skipped");
var both = ProjectMonitor.Analyze(
    new AgyFiles { Running = true, LogModified = now, Log = new AgyLog { ProjectKey = "p", ProjectName = "p", LastProgress = now, LastActivity = now } },
    Cl(true, Tx("a", "p", 10)), now);
Check(both.Warnings.Any(w => w.Message == "Antigravity & Claude both running in p"), "both agents in one project");

// MARK: Icon state and failures
var activity = new JobActivity();
Check(activity.State(now) == IconState.Idle, "starts idle");
activity.Update(new HashSet<string> { "agy" }, now);
Check(activity.State(now) == IconState.Running, "running while a job is active");
Check(activity.Update(new HashSet<string>(), now), "reports the update where the last job finished");
Check(activity.State(now.AddSeconds(5)) == IconState.Done && activity.State(now.AddSeconds(11)) == IconState.Idle, "done shows for 10 seconds");
var tracker = new FailureTracker(now);
var failed = new JobOutcome("claude-x", Provider.Claude, true, now.AddMinutes(1));
Eq(tracker.NewFailures(new[] { failed }).Count, 1, "a new failure is reported once");
Eq(tracker.NewFailures(new[] { failed }).Count, 0, "the same failure is not reported again");
Eq(new FailureTracker(now).NewFailures(new[] { failed with { Finished = now.AddMinutes(-5) } }).Count, 0, "results older than launch never alert");

// MARK: Reader end to end
File.WriteAllText(Path.Combine(Paths.Temp, "claude-stdout1.json"), """{"type":"result","session_id":"abcdef123","total_cost_usd":0.5,"is_error":false,"usage":{"input_tokens":1}}""");
Directory.CreateDirectory(Path.Combine(Paths.Temp, "claude"));
File.WriteAllText(Path.Combine(Paths.Temp, "claude", "out.json"), """{"type":"result","session_id":"sandbox01","total_cost_usd":0.25,"is_error":true}""");
File.WriteAllText(Path.Combine(Paths.Temp, "claude", "unrelated.json"), """{"hello":"world"}""");
File.WriteAllText(Path.Combine(Paths.Temp, "agy-run1.json"), """{"conversation_id":"conv123456","status":"SUCCESS"}""");
File.WriteAllText(Paths.AgyLog, glog);
var reader = new Reader();
var cf = reader.ReadClaude(DateTimeOffset.Now);
Eq(cf.Runs.Count, 2, "reader finds /tmp-style and sandbox result files, and skips unrelated JSON");
Eq(cf.TodayCost, 0.75, "cost today sums today's results");
Eq(cf.Transcripts.Count, 1, "reader finds the transcript");
Eq(cf.Transcripts[0].ProjectName, "proj", "transcript project name");
Eq(cf.TodayTokens?.Total, 7L, "tokens today come from the ledger");
Eq(cf.TodaySessions, 1, "one session today");
Check(cf.Running, "a transcript written just now is running");
var af = reader.ReadAgy(DateTimeOffset.Now);
Eq(af.Run?.Id, "conv1234", "reader finds the agy result");
Check(af.LogModified is not null && af.Log.ProjectName == "proj", "reader parses agy.log");
var snap = new Snapshot { Agy = af, Claude = cf, Commands = new CommandInfo { Auth = new AuthStatus(true, null, null) } };
Check(snap.ClaudeStatus() == RunStatus.Running, "claude status is Running with a live transcript");
Check(snap.Overall(new AppSettings(), DateTimeOffset.Now) == RunStatus.Running, "overall follows the busiest visible tab");
Check(new Snapshot { Commands = new CommandInfo { Auth = new AuthStatus(false, null, null) } }.ClaudeStatus() == RunStatus.NotSignedIn, "signed-out claude is Not signed in");

// MARK: Commands
Check(Command.AgyDaemon.Tool() == "agy" && Command.ClaudeLogout.Tool() == "claude", "each command maps to its tool");
Check(Command.AgyUsage.Arguments().SequenceEqual(new[] { "usage", "--json" }), "agy usage arguments are fixed");
Check(Commands.Find("definitely-not-a-real-tool-xyz") is null, "a missing tool is not found");

// MARK: Usage log
var ulog = new UsageLog(Path.Combine(root, "ulog"));
var sample = new[] { new UsageLimit(null, "Weekly limit", 40, true, null) };
ulog.Record("antigravity", sample, now); ulog.Record("antigravity", sample, now.AddMinutes(1));
var logged = File.ReadAllLines(ulog.File);
Check(logged.Length == 1 && logged[0].EndsWith("60% used"), "usage log adds a line only when a figure changes");
var ujsonl = File.ReadAllLines(ulog.EventsFile(now));
Check(ujsonl.Length == 1 && ujsonl[0].Contains("\"used_pct\":60"), "usage log also appends structured daily JSONL");

// MARK: Error log
var elog = new ErrorLog(Path.Combine(root, "elog"), maxBytes: 400, repeatWindow: TimeSpan.FromMinutes(10));
elog.Log("t", "same", now); elog.Log("t", "same", now.AddSeconds(5)); elog.Log("t", "same", now.AddMinutes(11));
var text = File.ReadAllText(elog.File);
Eq(text.Split('\n').Count(l => l.Contains("[t] same")), 2, "a repeated error is written once per 10 minutes");
Check(text.Contains("repeated 1 more times"), "the repeat count is noted");
for (var i = 0; i < 20; i++) elog.Log("t", "different " + i, now);
Check(File.Exists(Path.Combine(root, "elog", "errors.log.1")), "the log rotates at its size limit");
Check(elog.LastLine()?.Contains("different 19") == true, "last line is the newest entry");
elog.Log("t", "mail me@example.com", now);
Check(!File.ReadAllText(elog.File).Contains("me@example.com"), "emails are masked in the log");
Files.Info(Path.Combine(Paths.Temp, "nope.json"));
Check(!File.Exists(Path.Combine(Paths.LogFolder, "errors.log")) || !File.ReadAllText(Path.Combine(Paths.LogFolder, "errors.log")).Contains("nope.json"), "a missing file is not an error");

// MARK: Settings
var settings = new AppSettings();
settings.ShowClaude = false;
Check(settings.ShowAntigravity, "the last visible agent tab cannot be turned off");
settings.ShowAntigravity = false;
Check(settings.ShowClaude == false && settings.ShowAntigravity, "turning the other off keeps one visible");
settings.RefreshSeconds = 7;
Eq(settings.RefreshSeconds, 5, "an unknown interval falls back to 5");
settings.RefreshSeconds = 30; settings.SimpleView = true; settings.ShowGrok = false; settings.Width = 321;
settings.Save();
var loaded = AppSettings.Load();
Check(loaded is { RefreshSeconds: 30, SimpleView: true, ShowGrok: false, Width: 321 }, "settings survive a restart");

// MARK: Formatting
Eq(Fmt.Count(999), "999", "count under 1000");
Eq(Fmt.Count(12_345), "12.3K", "count in thousands");
Eq(Fmt.Count(2_500_000), "2.50M", "count in millions");
Eq(Fmt.Cost(0.1234), "$0.1234", "small cost keeps 4 places");
Eq(Fmt.Cost(2), "$2.00", "large cost keeps cents");
Eq(Fmt.Duration(125), "2m 05s", "duration minutes");
Eq(Fmt.ShortMinutes(3720), "1h 2m", "short minutes with hours");
Eq(Fmt.Ago(now.AddSeconds(-90), now), "1m ago", "ago in minutes");
Eq(Fmt.Ago(now.AddSeconds(3), now), "just now", "a time slightly ahead counts as now");

// MARK: Web server rules
var guard = new AgentMonitor.Web.Guard(8737, "secret");
const string host = "127.0.0.1:8737", data = AgentMonitor.Web.Guard.DataPath;
Eq(guard.Check("GET", "/", host, null, null), 200, "the page needs no token");
Eq(guard.Check("GET", data, host, null, "secret"), 200, "data with the token");
Eq(guard.Check("GET", data, host, null, null), 401, "data without a token is refused");
Eq(guard.Check("GET", data, host, null, "wrong"), 401, "a wrong token is refused");
Eq(guard.Check("GET", data, "evil.example:8737", null, "secret"), 403, "a foreign Host is refused");
Eq(guard.Check("GET", data, host, "https://evil.example", "secret"), 403, "a foreign Origin is refused");
Eq(guard.Check("POST", data, host, null, "secret"), 405, "nothing can be changed");
Eq(guard.Check("OPTIONS", data, host, null, null), 405, "no preflight is granted");
Eq(guard.Check("GET", "/../etc/hosts", host, null, null), 404, "only the listed files are served");
Check(!new AppSettings().ReadGrokBotCache, "the Grok Bot cache is off until chosen");

// MARK: Permission
var fresh = new AppSettings();
Check(fresh.NeedsConsent && !fresh.AllowClaude && !fresh.AllowAntigravity && !fresh.AllowGrok && !fresh.AllowToolkit, "nothing is allowed before the user answers");
Check(Consent.Sources.Select(s => s.Id).SequenceEqual(new[] { "claude", "antigravity", "grok", "toolkit" }), "only the curated tools are offered");

// MARK: Project Toolkit to-do lists
var todoSample = "# AI-TODO\n## Now\n- [~] Polish models (Antigravity, 2026-12-15)\n- [ ] Send invite to user@example.com\n- [x] Finished item\n## Deadlines\n- Dec 31: not a checkbox\n";
var parsedTodo = Parse.TodoListFrom(todoSample, "home", "AI-TODO");
Check(parsedTodo.ClaimedCount == 1 && parsedTodo.OpenCount == 1 && parsedTodo.DoneCount == 1 && parsedTodo.Items.Count == 2, "todo parser counts claimed, open, and done");
Check(parsedTodo.Items[0].Status == TodoStatus.Claimed && parsedTodo.Items[0].Title == "Polish models" && parsedTodo.Items[0].Owner == "Antigravity, 2026-12-15" && parsedTodo.Items[0].Section == "Now", "todo parser extracts claimed owner and section");
Check(parsedTodo.Items[1].Status == TodoStatus.Open && parsedTodo.Items[1].Title == "Send invite to [email hidden]", "todo parser masks emails");

var todoHome = Path.Combine(root, "todo-home");
var plainProj = Path.Combine(root, "plain-proj");
var toolkitProj = Path.Combine(root, "toolkit-proj");
Directory.CreateDirectory(todoHome);
Directory.CreateDirectory(plainProj);
Directory.CreateDirectory(Path.Combine(toolkitProj, "toolkit"));
File.WriteAllText(Path.Combine(plainProj, "TODO.md"), "- [ ] Plain todo\n");
File.WriteAllText(Path.Combine(toolkitProj, "TODO.md"), "- [ ] Toolkit todo\n");
var todoReader = new Reader();
var emptyTodos = todoReader.ReadTodos(new[] { plainProj }, todoHome);
Check(emptyTodos.IsEmpty && emptyTodos.ActiveCount == 0, "todos stay empty when Project Toolkit is not used");
var tkTodos = todoReader.ReadTodos(new[] { plainProj, toolkitProj }, todoHome);
Check(tkTodos.Lists.Count == 1 && tkTodos.Lists[0].Name == "toolkit-proj" && tkTodos.OpenCount == 1, "project TODO.md is read only when Project Toolkit is present");
File.WriteAllText(Path.Combine(todoHome, "AI-TODO.md"), todoSample);
var bothTodos = todoReader.ReadTodos(new[] { toolkitProj }, todoHome);
Check(bothTodos.Lists.Count == 2 && bothTodos.ClaimedCount == 1 && bothTodos.OpenCount == 2, "home AI-TODO.md and toolkit project list both load");

// MARK: Stream Deck pack
var deckParent = Path.Combine(root, "deck");
Directory.CreateDirectory(deckParent);
string deckFolder = "";
for (var round = 1; round <= 2; round++)      // the second save replaces the first without failing
{
    deckFolder = StreamDeckPack.Export(deckParent);
    Check(Path.GetFileName(deckFolder) == StreamDeckPack.FolderName
        && StreamDeckPack.Files.All(f => File.Exists(Path.Combine(deckFolder, Path.Combine(f.Split('/'))))), $"the Stream Deck pack saves ({round})");
}
Check(File.ReadAllText(Path.Combine(deckFolder, "windows", "focus.cmd")).Contains("AppActivate"), "the Windows focus script is in the pack");
if (!OperatingSystem.IsWindows())
    Check((File.GetUnixFileMode(Path.Combine(deckFolder, "mac", "claude-code.command")) & UnixFileMode.UserExecute) != 0, "Mac scripts are executable");

try { Directory.Delete(root, true); } catch (IOException) { }
Console.WriteLine($"{total - failures}/{total} passed");
return failures == 0 ? 0 : 1;
