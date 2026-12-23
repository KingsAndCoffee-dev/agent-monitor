using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace AgentMonitor;

/// Pure parsers. No file, process or UI access here.
public static partial class Parse
{
    public const string NotAvailable = "Not available";

    static readonly Regex EmailRe = new(@"[^\s<>""'(),;:=]+(?:@|%40)[^\s<>""'(),;:]+", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    static readonly Regex GlogRe = new(@"^[IWEF](\d{2})(\d{2}) (\d{2}):(\d{2}):(\d{2})\.\d+\s+(\d+)\s", RegexOptions.Compiled);
    static readonly Regex ModelRe = new(@"gemini-[\w.-]+", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    static readonly Regex WorkspaceRe = new(
        @"(?:workspace_uri|workspace|cwd|working_directory|project_root)\s*[=:]\s*""?(file://[^\s"",}]+|/[^\s"",}]+|[A-Za-z]:[\\/][^\s"",}]+)""?",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);
    static readonly Regex DigitsRe = new(@"\b(?:0x[0-9a-f]+|\d+)\b", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    static readonly Regex PingRe = new(@"\bping\b", RegexOptions.Compiled);
    static readonly string[] CommonParentPrefixes =
    {
        "Documents-", "Projects-", "Code-", "Developer-", "Desktop-", "Repos-", "Workspace-", "Work-",
        "src-", "dev-", "git-", "private-tmp-", "tmp-",
    };

    // MARK: Text helpers

    public static string MaskEmails(string s) => EmailRe.Replace(s, "[email hidden]");

    /// Mask first, then clip, so a clipped address cannot slip past the mask.
    public static string OneLine(string s, int max = 120)
    {
        var head = s.Length > 4000 ? s[..4000] : s;
        var flat = string.Join(' ', MaskEmails(head).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        return flat.Length > max ? flat[..(max - 1)] + "…" : flat;
    }

    public static string? ShortId(string? s) => string.IsNullOrEmpty(s) ? null : OneLine(s.Length > 8 ? s[..8] : s);

    static string LastComponent(string path)
    {
        var parts = path.Split('/', '\\');
        return parts.Length == 0 ? "" : parts[^1];
    }

    /// Claude Code names project folders by turning every other character into "-".
    static string ClaudeEncoded(string s)
    {
        var sb = new StringBuilder(s.Length);
        foreach (var c in s) sb.Append(c < 128 && char.IsLetterOrDigit(c) ? c : '-');
        return sb.ToString();
    }

    /// A file path or file:// URI, as a grouping key and a short display name.
    public static (string Key, string Name)? ProjectFromPath(string raw)
    {
        var clean = raw.Trim();
        if (clean.StartsWith("file://", StringComparison.Ordinal))
        {
            clean = clean["file://".Length..];
            try { clean = Uri.UnescapeDataString(clean); } catch (UriFormatException) { }
            if (clean.Length > 2 && clean[0] == '/' && clean[2] == ':') clean = clean[1..];   // file:///C:/x
        }
        while (clean.Length > 1 && (clean.EndsWith('/') || clean.EndsWith('\\'))) clean = clean[..^1];
        if (clean.Length == 0 || clean == "/") return null;
        var last = LastComponent(clean);
        if (last.Length == 0) return null;
        return (ClaudeEncoded(clean).ToLowerInvariant(), OneLine(last, 40));
    }

    /// A grouping key and short name from a ~/.claude/projects folder name, without
    /// keeping the user's home directory path.
    public static (string Key, string Name)? ProjectFromClaudeFolder(string folder, string? home = null)
    {
        home ??= Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var trimmed = folder.Trim();
        if (trimmed.Length == 0 || trimmed is "." or "..") return null;
        var key = ClaudeEncoded(trimmed).ToLowerInvariant();

        var rest = trimmed;
        var encodedHome = ClaudeEncoded(home);
        var matchedHome = false;
        if (encodedHome.Length > 0 && rest.StartsWith(encodedHome, StringComparison.OrdinalIgnoreCase))
        {
            rest = rest[encodedHome.Length..];
            matchedHome = true;
        }
        else if (rest.StartsWith("-Users-", StringComparison.Ordinal))
        {
            var after = rest["-Users-".Length..];
            var dash = after.IndexOf('-');
            rest = dash >= 0 ? after[dash..] : "";
            matchedHome = true;
        }
        rest = rest.TrimStart('-');
        foreach (var prefix in CommonParentPrefixes)
        {
            if (rest.Length > prefix.Length && rest.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
            {
                rest = rest[prefix.Length..];
                break;
            }
        }
        if (rest.Length == 0) rest = matchedHome ? "Home" : trimmed.Trim('-');
        return rest.Length == 0 ? null : (key, OneLine(rest, 40));
    }

    /// FNV-1a 64-bit, used only in memory to spot repeated actions without keeping raw text.
    public static ulong Fnv1a64(string s)
    {
        var h = 14_695_981_039_346_656_037UL;
        foreach (var b in Encoding.UTF8.GetBytes(s)) { h ^= b; h *= 1_099_511_628_211UL; }
        return h;
    }

    // MARK: Commands

    public readonly record struct Step(string Label, string? InstallTool, ulong Signature);

    /// A shell command as a safe short label, an optional install tool and a loop hash.
    /// Never returns raw arguments or secrets.
    public static Step ClassifyCommand(string raw)
    {
        var collapsed = string.Join(' ', raw.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        var sig = Fnv1a64(collapsed.ToLowerInvariant());
        string? bestLabel = null, bestInstall = null;
        foreach (var seg in raw.Split(';', '&', '|', '\n', '\r'))
        {
            var tokens = StripWrappers(seg.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
            if (tokens.Count == 0) continue;
            var exe = LastComponent(tokens[0]).ToLowerInvariant();
            if (exe.EndsWith(".exe", StringComparison.Ordinal)) exe = exe[..^4];
            var args = tokens.Skip(1).Select(t => t.ToLowerInvariant()).ToList();
            var nonFlag = args.Where(a => !a.StartsWith('-')).ToList();
            var install = MatchInstall(exe, args, nonFlag);
            if (install is { } hit) { bestInstall = hit.Tool; bestLabel = hit.Label; break; }
            bestLabel ??= SafeLabel(exe, nonFlag.FirstOrDefault());
        }
        return new Step(bestLabel ?? "Running command", bestInstall, sig);
    }

    static List<string> StripWrappers(string[] tokens)
    {
        var i = 0;
        while (i < tokens.Length)
        {
            var t = tokens[i];
            var lower = t.ToLowerInvariant();
            if (lower is "sudo" or "env" or "time" or "command" or "nohup") { i++; continue; }
            // Inline KEY=VALUE assignments are never commands.
            if (t.Contains('=') && !t.StartsWith('-') && !t.StartsWith('/')) { i++; continue; }
            break;
        }
        return tokens.Skip(i).ToList();
    }

    static (string Tool, string Label)? MatchInstall(string exe, List<string> args, List<string> nonFlag)
    {
        var sub = nonFlag.Count > 0 ? nonFlag[0] : null;
        var sub2 = nonFlag.Count > 1 ? nonFlag[1] : null;
        static bool In(string? s, params string[] set) => s != null && set.Contains(s);
        switch (exe)
        {
            case "npm": if (In(sub, "install", "i", "ci", "add", "update")) return ("npm", "Installing npm packages"); break;
            case "pnpm": if (In(sub, "install", "i", "add", "update")) return ("pnpm", "Installing pnpm packages"); break;
            case "yarn":
                var bare = sub == null && !args.Any(a => a is "-v" or "--version" or "-h" or "--help");
                if (bare || In(sub, "install", "add", "upgrade")) return ("yarn", "Installing yarn packages");
                break;
            case "bun": if (In(sub, "install", "i", "add")) return ("bun", "Installing bun packages"); break;
            case "pip": case "pip3": if (sub == "install") return ("pip", "Installing pip packages"); break;
            case "python": case "python3": case "py":
                var m = args.IndexOf("-m");
                if (m >= 0 && m + 2 < args.Count && args[m + 1] == "pip" && args[m + 2] == "install")
                    return ("pip", "Installing pip packages");
                break;
            case "uv":
                if (sub == "sync" || sub == "add" || (sub == "pip" && sub2 == "install")) return ("uv", "Installing uv packages");
                break;
            case "poetry": if (In(sub, "install", "add", "update")) return ("poetry", "Installing poetry packages"); break;
            case "bundle": if (In(sub, "install", "update")) return ("bundle", "Installing Ruby gems"); break;
            case "cargo": if (In(sub, "fetch", "install", "update")) return ("cargo", "Installing Cargo crates"); break;
            case "brew": if (In(sub, "install", "upgrade", "bundle")) return ("brew", "Installing Homebrew packages"); break;
            case "winget": case "choco": case "scoop":
                if (In(sub, "install", "upgrade", "update")) return (exe, $"Installing {exe} packages");
                break;
            case "dotnet": if (sub == "restore" || (sub == "add" && sub2 == "package")) return ("dotnet", "Restoring NuGet packages"); break;
            case "pod": if (In(sub, "install", "update")) return ("pod", "Installing CocoaPods"); break;
            case "go":
                if ((sub == "mod" && (sub2 == "download" || sub2 == "tidy")) || sub == "get" || sub == "install")
                    return ("go", "Installing Go modules");
                break;
            case "composer": if (In(sub, "install", "require", "update")) return ("composer", "Installing Composer packages"); break;
            case "swift": if (sub == "package" && In(sub2, "resolve", "update")) return ("swift", "Resolving Swift packages"); break;
        }
        return null;
    }

    static string? SafeLabel(string exe, string? firstArg)
    {
        if (exe.Length == 0 || exe is "cd" or "echo" or "true" or "export") return null;
        static bool Safe(string s) => s.Length is > 0 and <= 20 && s.All(c => char.IsLetterOrDigit(c) || c is '-' or '_');
        switch (exe)
        {
            case "pytest" or "jest" or "vitest" or "rspec" or "phpunit": return "Running tests";
            case "swiftc" or "xcodebuild" or "make" or "cmake" or "msbuild": return "Building project";
            case "git": return firstArg != null && Safe(firstArg) ? $"Running git {firstArg}" : "Running git";
            case "npm" or "pnpm" or "yarn" or "bun" or "cargo" or "swift" or "go" or "dotnet":
                return In(firstArg, "test", "build", "lint", "check", "run", "dev") ? $"Running {exe} {firstArg}" : $"Running {exe}";
            default: return Safe(exe) ? $"Running {exe}" : "Running command";
        }
        static bool In(string? s, params string[] set) => s != null && set.Contains(s);
    }

    /// The label if the latest action repeats at least 4 times in the last 5 recorded actions.
    public static string? DetectRepeatingAction(IReadOnlyList<(ulong Hash, string Label)> recent)
    {
        if (recent.Count < 4) return null;
        var last = recent[^1];
        var matches = recent.Skip(Math.Max(0, recent.Count - 5)).Count(r => r.Hash == last.Hash);
        return matches >= 4 ? last.Label : null;
    }

    // MARK: JSON helpers

    static string? Str(JsonElement o, string name) =>
        o.ValueKind == JsonValueKind.Object && o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String
        && v.GetString() is { Length: > 0 } s ? s : null;

    public static double? Num(JsonElement o, string name) =>
        o.ValueKind == JsonValueKind.Object && o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number
        && v.TryGetDouble(out var d) && double.IsFinite(d) ? d : null;

    static JsonElement? Obj(JsonElement o, string name) =>
        o.ValueKind == JsonValueKind.Object && o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Object ? v : null;

    static bool Has(JsonElement o, string name) => o.ValueKind == JsonValueKind.Object && o.TryGetProperty(name, out _);

    static JsonDocument? TryParse(ReadOnlySpan<byte> data)
    {
        try { return JsonDocument.Parse(data.ToArray()); } catch (JsonException) { return null; }
    }

    public static DateTimeOffset? IsoDate(string? s) =>
        s != null && DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var d) ? d : null;

    /// A single JSON object; or, for verbose headless output (an array), its last "result" item.
    static JsonElement? ResultObject(JsonDocument doc)
    {
        var root = doc.RootElement;
        if (root.ValueKind == JsonValueKind.Object) return root;
        if (root.ValueKind != JsonValueKind.Array) return null;
        JsonElement? found = null;
        foreach (var item in root.EnumerateArray())
            if (item.ValueKind == JsonValueKind.Object && Str(item, "type") == "result") found = item;
        return found;
    }

    // MARK: Antigravity

    public static AgyRun? AgyRunFrom(byte[] data, DateTimeOffset modified)
    {
        using var doc = TryParse(data);
        if (doc is null || ResultObject(doc) is not { } o) return null;
        if (!Has(o, "conversation_id") && !Has(o, "status")) return null;
        var status = Str(o, "status");
        var upper = (status ?? "").ToUpperInvariant();
        var error = Str(o, "error") ?? (Has(o, "error") && o.GetProperty("error").ValueKind is not (JsonValueKind.Null or JsonValueKind.String) ? "error" : null);
        var usage = Obj(o, "usage");
        var rawProject = Str(o, "cwd") ?? Str(o, "workspace") ?? Str(o, "working_directory") ?? Str(o, "project");
        var project = rawProject is null ? null : ProjectFromPath(rawProject);
        return new AgyRun
        {
            Id = ShortId(Str(o, "conversation_id")),
            Status = status is null ? null : OneLine(status, 24),
            FinishedReason = Str(o, "finished_reason") is { } fr ? OneLine(fr, 40) : null,
            Duration = Num(o, "duration_seconds"),
            Turns = Num(o, "num_turns") is { } t ? (int)t : null,
            TotalTokens = usage is { } u && Num(u, "total_tokens") is { } tt ? (long)tt : null,
            Note = error is { } n ? OneLine(n) : null,     // errors only: the reply is never kept
            IsError = error != null || upper.Contains("ERROR") || upper.Contains("FAIL"),
            Modified = modified,
            ProjectKey = project?.Key,
            ProjectName = project?.Name,
        };
    }

    static IEnumerable<string> Lines(string text, bool dropFirst)
    {
        var all = text.Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(l => l.TrimEnd('\r'));
        return dropFirst ? all.Skip(1) : all;
    }

    /// The number after the timestamp is the process id, so a change marks a new run.
    public static AgyLog AgyLogFrom(string text, bool truncated, DateTimeOffset? nowIn = null)
    {
        var now = nowIn ?? DateTimeOffset.Now;
        var log = new AgyLog();
        string? pid = null;
        var recent = new List<(ulong Hash, string Label)>();

        foreach (var line in Lines(text, truncated))
        {
            DateTimeOffset? lineDate = null;
            if (GlogRe.Match(line) is { Success: true } m)
            {
                var g = Enumerable.Range(1, 6).Select(i => m.Groups[i].Value).ToArray();
                lineDate = GlogDate(g, now);
                if (g[5] != pid)
                {
                    var knownStart = pid != null || !truncated;
                    log = new AgyLog { RunStart = knownStart ? lineDate : null, LastActivity = lineDate, LastProgress = lineDate };
                    pid = g[5];
                    recent.Clear();
                }
                else if (lineDate != null) log = log with { LastActivity = lineDate };
            }
            if (line.Contains("Language server shutting down")) { log = log with { Ended = true }; continue; }
            if (line.Contains("LLM Monitor")) continue;

            if (ModelRe.Match(line) is { Success: true } mm) log = log with { Model = mm.Value.Trim('.', '-', '_') };
            if (WorkspaceRe.Match(line) is { Success: true } wm && ProjectFromPath(wm.Groups[1].Value) is { } proj)
                log = log with { ProjectKey = proj.Key, ProjectName = proj.Name };

            if (log.Ended) continue;
            var body = GlogBody(line);
            var lower = body.ToLowerInvariant();
            var heartbeat = lower.Contains("heartbeat") || lower.Contains("keepalive") || lower.Contains("healthcheck")
                            || PingRe.IsMatch(lower);
            if (heartbeat) continue;
            if (lineDate != null) log = log with { LastProgress = lineDate };
            if (ClassifyAgyStep(body, lower) is { } step)
            {
                log = log with { CurrentAction = step.Label, Installing = step.InstallTool != null };
                if (step.InstallTool != null)
                    log = log with { InstallTool = step.InstallTool, InstallAt = lineDate ?? log.LastActivity };
                recent.Add((step.Signature, step.Label));
                if (recent.Count > 12) recent.RemoveRange(0, recent.Count - 12);
            }
        }
        return log with { RepeatingAction = DetectRepeatingAction(recent) };
    }

    static string GlogBody(string line)
    {
        var i = line.IndexOf(']');
        return (i >= 0 ? line[(i + 1)..] : line).Trim();
    }

    static readonly string[] InstallKeywords =
    {
        "npm install", "npm ci", "npm i ", "pnpm install", "pnpm add", "yarn install", "yarn add",
        "bun install", "pip install", "pip3 install", "uv sync", "uv pip install", "poetry install",
        "bundle install", "cargo fetch", "cargo install", "brew install", "pod install",
        "go mod download", "composer install", "swift package resolve", "dotnet restore", "winget install",
    };
    static readonly string[] StepMarkers =
        { "running command", "run_command", "tool_call", "tool call", "executing", "retrying", "retry ", "failed:", "error:" };

    static Step? ClassifyAgyStep(string body, string lower)
    {
        foreach (var kw in InstallKeywords)
        {
            var at = lower.IndexOf(kw, StringComparison.Ordinal);
            if (at < 0 || at >= body.Length) continue;
            var classified = ClassifyCommand(body[at..]);
            if (classified.InstallTool != null) return classified;
        }
        if (!StepMarkers.Any(lower.Contains)) return null;
        var normalized = DigitsRe.Replace(lower, "#");
        var label = lower.Contains("retry") ? "Retrying step"
            : lower.Contains("error:") || lower.Contains("failed:") ? "Repeating error"
            : lower.Contains("command") || lower.Contains("executing") ? "Running command"
            : "Running tool";
        return new Step(label, null, Fnv1a64(normalized));
    }

    /// glog lines have no year: assume this year, or last year if that would be in the future.
    static DateTimeOffset? GlogDate(string[] g, DateTimeOffset now)
    {
        try
        {
            var local = now.ToLocalTime();
            var d = new DateTime(local.Year, int.Parse(g[0]), int.Parse(g[1]), int.Parse(g[2]), int.Parse(g[3]), int.Parse(g[4]),
                DateTimeKind.Local);
            var result = new DateTimeOffset(d);
            return result > now.AddDays(1) ? result.AddYears(-1) : result;
        }
        catch (ArgumentOutOfRangeException) { return null; }
    }

    public static string? LastLine(string text) => Lines(text, false).LastOrDefault() is { } l ? OneLine(l) : null;

    /// `agy remote-control status` can print several "Daemon state" lines; the last one counts.
    public static string? DaemonState(string output)
    {
        string? found = null;
        foreach (var line in Lines(output, false))
        {
            var t = line.Trim();
            if (!t.StartsWith("daemon state", StringComparison.OrdinalIgnoreCase)) continue;
            var sep = t.IndexOfAny(new[] { '=', ':' });
            if (sep < 0) continue;
            var value = OneLine(t[(sep + 1)..], 40);
            if (value.Length > 0) found = value;
        }
        return found;
    }

    // MARK: Claude

    /// The "result" text is never read.
    public static ClaudeRun? ClaudeRunFrom(byte[] data, DateTimeOffset modified)
    {
        using var doc = TryParse(data);
        if (doc is null || ResultObject(doc) is not { } o) return null;
        if (!Has(o, "session_id") && !Has(o, "total_cost_usd")) return null;
        var isErrorField = o.TryGetProperty("is_error", out var ie) && ie.ValueKind is JsonValueKind.True or JsonValueKind.False;
        var isError = (isErrorField && o.GetProperty("is_error").GetBoolean()) || (Str(o, "subtype")?.StartsWith("error", StringComparison.Ordinal) ?? false);
        var stop = Str(o, "stop_reason") is { } sr ? OneLine(sr, 16) : null;
        Tokens? tokens = null;
        if (Obj(o, "usage") is { } u)
            tokens = new Tokens(L(u, "input_tokens"), L(u, "output_tokens"), L(u, "cache_read_input_tokens"), L(u, "cache_creation_input_tokens"));
        var models = Obj(o, "modelUsage") is { } mu
            ? mu.EnumerateObject().Select(p => p.Name).OrderBy(n => n, StringComparer.Ordinal).Select(n => OneLine(n, 40)).ToList()
            : new List<string>();
        var project = Str(o, "cwd") is { } cwd ? ProjectFromPath(cwd) : null;
        var denials = o.TryGetProperty("permission_denials", out var pd) && pd.ValueKind == JsonValueKind.Array ? pd.GetArrayLength() : 0;
        return new ClaudeRun
        {
            Id = ShortId(Str(o, "session_id")),
            Cost = Num(o, "total_cost_usd"),
            Duration = Num(o, "duration_ms") / 1000,
            Turns = Num(o, "num_turns") is { } t ? (int)t : null,
            Status = isError ? "Error" : (stop ?? (isErrorField ? "OK" : "Unknown")),
            IsError = isError,
            Tokens = tokens,
            Models = models,
            Denials = denials,
            Modified = modified,
            ProjectKey = project?.Key,
            ProjectName = project?.Name,
        };
    }

    static long L(JsonElement o, string name) => Num(o, name) is { } d ? (long)d : 0;

    static Tokens? UsageOf(JsonElement message)
    {
        if (Obj(message, "usage") is not { } u) return null;
        return new Tokens(L(u, "input_tokens"), L(u, "output_tokens"), L(u, "cache_read_input_tokens"), L(u, "cache_creation_input_tokens"));
    }

    /// Any tool input, as stable text, so only identical calls hash alike. Never stored.
    static string Canonical(JsonElement v) => v.ValueKind switch
    {
        JsonValueKind.String => $"s{Encoding.UTF8.GetByteCount(v.GetString()!)}:{v.GetString()}",
        JsonValueKind.Number => "n" + v.GetRawText(),
        JsonValueKind.True => "btrue",
        JsonValueKind.False => "bfalse",
        JsonValueKind.Array => "[" + string.Join(",", v.EnumerateArray().Select(Canonical)) + "]",
        JsonValueKind.Object => "{" + string.Join(",", v.EnumerateObject().OrderBy(p => p.Name, StringComparer.Ordinal)
            .Select(p => p.Name + "=" + Canonical(p.Value))) + "}",
        _ => "z",
    };

    /// Metadata only: prompt and reply text is never read into the result.
    public static Transcript TranscriptFrom(string text, bool truncated)
    {
        var t = new Transcript();
        Tokens? lastUsage = null;
        var recent = new List<(ulong Hash, string Label)>();

        foreach (var line in Lines(text, truncated))
        {
            using var doc = TryParse(Encoding.UTF8.GetBytes(line));
            if (doc is null || doc.RootElement.ValueKind != JsonValueKind.Object) continue;
            var l = doc.RootElement;
            var lineDate = IsoDate(Str(l, "timestamp"));
            if (lineDate is { } d)
            {
                if (t.Started == null && !truncated) t = t with { Started = d };
                t = t with { LastActivity = d };
            }
            if (Str(l, "cwd") is { } cwd && ProjectFromPath(cwd) is { } proj)
                t = t with { ProjectKey = proj.Key, ProjectName = proj.Name };

            var type = Str(l, "type");
            if (type == "user")
            {
                t = t with { PendingToolUse = false, Installing = false, TurnEnded = false };
                if (lineDate != null) t = t with { LastProgress = lineDate };
                continue;
            }
            if (type != "assistant" || Obj(l, "message") is not { } m) continue;
            if (lineDate != null) t = t with { LastProgress = lineDate };
            if (Str(m, "model") is { } model && !model.StartsWith('<')) t = t with { Model = OneLine(model, 40) };
            // One reply can span several lines that repeat the same usage; count it once.
            if (UsageOf(m) is { } u && u != lastUsage)
            {
                lastUsage = u;
                t = t with { Tokens = (t.Tokens ?? new Tokens()) + u };
            }

            var sawToolUse = false;
            if (m.TryGetProperty("content", out var content) && content.ValueKind == JsonValueKind.Array)
            {
                foreach (var b in content.EnumerateArray())
                {
                    if (Str(b, "type") != "tool_use") continue;
                    sawToolUse = true;
                    var step = ClassifyToolUse(Str(b, "name") ?? "", b.TryGetProperty("input", out var inp) ? inp : null);
                    t = t with { CurrentAction = step.Label };
                    if (step.InstallTool != null)
                        t = t with { InstallTool = step.InstallTool, InstallAt = lineDate ?? t.LastActivity, Installing = true };
                    recent.Add((step.Signature, step.Label));
                    if (recent.Count > 12) recent.RemoveRange(0, recent.Count - 12);
                }
            }
            var endTurn = Str(m, "stop_reason") == "end_turn";
            if (sawToolUse) t = t with { PendingToolUse = true };
            else if (endTurn) t = t with { PendingToolUse = false, CurrentAction = null };
            t = t with { TurnEnded = !sawToolUse && endTurn };
        }
        return t with { RepeatingAction = DetectRepeatingAction(recent) };
    }

    static Step ClassifyToolUse(string name, JsonElement? input)
    {
        var lower = name.ToLowerInvariant();
        if (lower is "bash" or "powershell" && input is { ValueKind: JsonValueKind.Object } obj
            && Str(obj, "command") is { } cmd)
            return ClassifyCommand(cmd);
        var sig = Fnv1a64(lower + ":" + (input is { } i ? Canonical(i) : ""));
        var label = lower switch
        {
            "read" => "Reading files",
            "edit" or "multiedit" or "notebookedit" => "Editing files",
            "write" => "Writing files",
            "grep" or "glob" => "Searching codebase",
            "websearch" or "webfetch" => "Checking docs",
            "agent" or "task" => "Running subagent",
            "bash" or "powershell" => "Running command",
            _ => name.Length == 0 ? "Working" : $"Using {OneLine(name, 24)}",
        };
        return new Step(label, null, sig);
    }

    // MARK: Token use today

    /// Replies with usage in whole transcript lines: when, which reply, its usage. No text is read.
    /// One reply spans several lines with the same id, so callers keep the last per id.
    public static List<(string Id, DateTimeOffset Date, Tokens Tokens)> ReplyUsage(string text)
    {
        var outList = new List<(string, DateTimeOffset, Tokens)>();
        foreach (var line in text.Split('\n', StringSplitOptions.RemoveEmptyEntries))
        {
            if (!line.Contains("\"usage\"") || !line.Contains("\"assistant\"")) continue;
            using var doc = TryParse(Encoding.UTF8.GetBytes(line));
            if (doc is null) continue;
            var l = doc.RootElement;
            if (Str(l, "type") != "assistant" || Obj(l, "message") is not { } m || UsageOf(m) is not { } u) continue;
            var stamp = Str(l, "timestamp");
            if (IsoDate(stamp) is not { } date) continue;
            outList.Add((Str(m, "id") ?? stamp!, date, u));
        }
        return outList;
    }

    /// True when the start of a file looks like a `claude -p --output-format json` result.
    public static bool LooksLikeClaudeResult(byte[] head)
    {
        var compact = new string(Encoding.UTF8.GetString(head).Where(c => !char.IsWhiteSpace(c)).ToArray());
        return compact.StartsWith('{') && compact.Contains("\"type\":\"result\"");
    }

    public static AuthStatus? Auth(byte[] data)
    {
        using var doc = TryParse(data);
        if (doc is null || doc.RootElement.ValueKind != JsonValueKind.Object) return null;
        var o = doc.RootElement;
        bool? loggedIn = o.TryGetProperty("loggedIn", out var v) && v.ValueKind is JsonValueKind.True or JsonValueKind.False ? v.GetBoolean() : null;
        return new AuthStatus(loggedIn, Str(o, "authMethod"), Str(o, "subscriptionType"));
    }

    /// Normalises a workspace/cwd path for local file checks (never shown or logged).
    public static string? CleanLocalPath(string raw)
    {
        var clean = raw.Trim();
        if (clean.StartsWith("file://", StringComparison.OrdinalIgnoreCase))
            clean = Uri.UnescapeDataString(clean["file://".Length..]);
        while (clean.Length > 1 && (clean.EndsWith('/') || clean.EndsWith('\\'))) clean = clean[..^1];
        return clean.Length == 0 || clean is "/" or "\\" ? null : clean;
    }

    /// Last workspace path mentioned in an agy log tail, for optional local Project Toolkit checks only.
    public static string? LastWorkspacePath(string text, bool truncated)
    {
        string? found = null;
        foreach (var line in Lines(text, truncated))
        {
            var m = WorkspaceRe.Match(line);
            if (m.Success && CleanLocalPath(m.Groups[1].Value) is { } clean) found = clean;
        }
        return found;
    }

    /// Last cwd mentioned in a Claude transcript tail, for optional local Project Toolkit checks only.
    public static string? LastCwdPath(string text, bool truncated)
    {
        string? found = null;
        foreach (var line in Lines(text, truncated))
        {
            if (!line.Contains("\"cwd\"")) continue;
            using var doc = TryParse(Encoding.UTF8.GetBytes(line));
            if (doc is not null && Str(doc.RootElement, "cwd") is { } cwd && CleanLocalPath(cwd) is { } clean)
                found = clean;
        }
        return found;
    }

    /// Parses a Markdown AI-TODO / TODO file used with Project Toolkit.
    /// Keeps open (`- [ ]`) and claimed (`- [~]`) items (capped at 50), counts done (`- [x]`),
    /// and masks any email addresses.
    public static TodoList TodoListFrom(string text, string id, string name, string? projectKey = null, DateTimeOffset? modified = null)
    {
        var section = "";
        var items = new List<TodoItem>();
        var doneCount = 0;

        foreach (var rawLine in text.Split('\n'))
        {
            var trimmed = rawLine.Trim();
            if (trimmed.StartsWith("## ", StringComparison.Ordinal) && !trimmed.StartsWith("###", StringComparison.Ordinal))
            {
                section = OneLine(MaskEmails(trimmed[3..]), 40);
                continue;
            }
            if (trimmed.Length < 6) continue;
            if ((trimmed[0] != '-' && trimmed[0] != '*') || trimmed[1] != ' ' || trimmed[2] != '[' || trimmed[4] != ']' || trimmed[5] != ' ')
                continue;
            TodoStatus status;
            switch (trimmed[3])
            {
                case ' ': status = TodoStatus.Open; break;
                case '~': status = TodoStatus.Claimed; break;
                case 'x':
                case 'X': status = TodoStatus.Done; break;
                default: continue;
            }
            if (status == TodoStatus.Done) { doneCount++; continue; }
            if (items.Count >= 50) continue;

            var body = trimmed[6..].Trim();
            if (body.Length == 0) continue;

            var rawTitle = body;
            string? owner = null;
            if (status == TodoStatus.Claimed && body.EndsWith(')'))
            {
                var openIdx = body.LastIndexOf(" (", StringComparison.Ordinal);
                if (openIdx >= 0)
                {
                    var inside = body[(openIdx + 2)..^1].Trim();
                    if (inside.Length > 0 && inside.Length <= 40)
                    {
                        owner = OneLine(MaskEmails(inside), 40);
                        rawTitle = body[..openIdx].Trim();
                    }
                }
            }
            var title = OneLine(MaskEmails(rawTitle), 120);
            if (title.Length == 0) continue;
            items.Add(new TodoItem($"{id}-{items.Count}", section, status, title, owner));
        }
        return new TodoList(id, OneLine(name, 40), projectKey, modified ?? DateTimeOffset.Now, items, doneCount);
    }
}
