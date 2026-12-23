namespace AgentMonitor;

/// Reads the agents' files and runs the two status commands. Read-only; one thread at a time.
public sealed class Reader
{
    readonly ParseCache<AgyRun> agyRuns = new();
    readonly ParseCache<AgyLogEntry> agyLogs = new();
    readonly ParseCache<ClaudeRun> claudeRuns = new();
    readonly ParseCache<TranscriptEntry> transcripts = new();
    readonly ParseCache<TodoList> todoLists = new();
    readonly TokenLedger ledger = new();

    sealed record AgyLogEntry(AgyLog Log, string? Dir);
    sealed record TranscriptEntry(Transcript Transcript, string? Dir);

    string? lastAgyDir;
    readonly List<string> lastClaudeDirs = new();

    public IReadOnlyList<string> KnownProjectDirs
    {
        get
        {
            var dirs = new List<string>();
            if (lastAgyDir != null) dirs.Add(lastAgyDir);
            dirs.AddRange(lastClaudeDirs);
            return dirs;
        }
    }

    public AgyFiles ReadAgy(DateTimeOffset now)
    {
        var results = Files.List(Paths.Temp, n => n.StartsWith("agy", StringComparison.Ordinal) && n.EndsWith(".json", StringComparison.Ordinal));
        agyRuns.Keep(results);
        AgyRun? run = null;
        foreach (var f in results)
        {
            run = agyRuns.Get(f, f => Files.Whole(f) is { } data ? Checked(data, f, d => Parse.AgyRunFrom(d, f.Modified)) : null);
            if (run != null) break;
        }
        var files = new AgyFiles { Run = run };
        lastAgyDir = null;
        if (Files.Info(Paths.AgyLog) is { } log)
        {
            var entry = agyLogs.Get(log, f => Files.TailText(f, 200_000) is { } t
                ? new AgyLogEntry(Parse.AgyLogFrom(t.Text, t.Truncated, now), Parse.LastWorkspacePath(t.Text, t.Truncated)) : null);
            var parsed = entry?.Log ?? new AgyLog();
            lastAgyDir = entry?.Dir;
            var running = now - log.Modified <= TimeSpan.FromSeconds(60) && !parsed.Ended;
            files = files with
            {
                LogModified = log.Modified, Log = parsed, Running = running,
                RunningFor = running && parsed.RunStart is { } s ? Math.Max(0, (now - s).TotalSeconds) : null,
            };
        }
        if (Paths.AgyDaemonLog is { } daemonPath && Files.Info(daemonPath) is { } daemon && Files.TailText(daemon, 8_000) is { } tail)
        {
            var last = tail.Text.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).LastOrDefault();
            if (last != null) files = files with { DaemonLine = Parse.MaskEmails(Parse.OneLine(last)) };
        }
        return files;
    }

    static T? Checked<T>(byte[] data, FileRecord f, Func<byte[], T?> parse) where T : class
    {
        Files.CheckJson(data, f);
        return parse(data);
    }

    /// Headless `claude -p --output-format json` results, newest first: `claude-*.json` in the temporary
    /// folder, plus results saved by sandboxed jobs in `<temp>\claude`. Files there count only if they start like a result.
    public static List<FileRecord> ClaudeResultFiles()
    {
        var files = Files.List(Paths.Temp, n => n.StartsWith("claude-", StringComparison.Ordinal) && n.EndsWith(".json", StringComparison.Ordinal));
        foreach (var (folder, prefix) in Paths.SandboxResultFolders())
            files.AddRange(Files.List(folder, n => n.StartsWith(prefix, StringComparison.Ordinal) && n.EndsWith(".json", StringComparison.Ordinal))
                .Where(f => f.Size <= 4_000_000 && Files.Read(f, 0, 256) is { } head && Parse.LooksLikeClaudeResult(head)));
        return files.DistinctBy(f => f.Path).OrderByDescending(f => f.Modified).ToList();
    }

    public ClaudeFiles ReadClaude(DateTimeOffset now)
    {
        var results = ClaudeResultFiles();
        claudeRuns.Keep(results);
        var all = results.Select(f => claudeRuns.Get(f, f => Files.Whole(f) is { } d ? Checked(d, f, x => Parse.ClaudeRunFrom(x, f.Modified)) : null))
            .OfType<ClaudeRun>().ToList();
        var costs = all.Where(r => r.Modified.ToLocalTime().Date == now.ToLocalTime().Date && r.Cost != null).Select(r => r.Cost!.Value).ToList();

        var home = Paths.Home;
        var root = Paths.ClaudeProjects;
        var candidates = new List<(string Dir, FileRecord File)>();
        var todayFiles = new List<FileRecord>();
        var today = now.ToLocalTime().Date;
        foreach (var d in Files.Names(root))
        {
            var sessions = Files.List(Path.Combine(root, d), n => n.EndsWith(".jsonl", StringComparison.Ordinal));
            // Keep up to 2 newest sessions per project so concurrent same-repo sessions are visible.
            foreach (var f in sessions.Take(2)) candidates.Add((d, f));
            foreach (var f in sessions.Where(f => f.Modified.ToLocalTime().Date == today))
            {
                todayFiles.Add(f);
                // Subagents keep their own transcripts beside the session's.
                var stem = Path.GetFileNameWithoutExtension(f.Path);
                todayFiles.AddRange(Files.List(Path.Combine(root, d, stem, "subagents"), n => n.EndsWith(".jsonl", StringComparison.Ordinal))
                    .Where(s => s.Modified.ToLocalTime().Date == today));
            }
        }
        var tokens = ledger.Update(todayFiles, now);
        var selected = candidates.OrderByDescending(c => c.File.Modified).Take(10).ToList();
        transcripts.Keep(selected.Select(c => c.File));
        lastClaudeDirs.Clear();
        var list = new List<Transcript>();
        foreach (var (dir, file) in selected)
        {
            var entry = transcripts.Get(file, f =>
            {
                if (Files.TailText(f, 262_144) is not { } t) return null;
                var p = Parse.TranscriptFrom(t.Text, t.Truncated) with { Id = Path.GetFileName(f.Path)[..Math.Min(8, Path.GetFileName(f.Path).Length)], Modified = f.Modified };
                if (p.ProjectKey == null && Parse.ProjectFromClaudeFolder(dir, home) is { } proj)
                    p = p with { ProjectKey = proj.Key, ProjectName = proj.Name };
                return new TranscriptEntry(p, Parse.LastCwdPath(t.Text, t.Truncated));
            });
            if (entry != null)
            {
                if (entry.Dir != null) lastClaudeDirs.Add(entry.Dir);
                list.Add(tokens.TryGetValue(file.Path, out var tk) ? entry.Transcript with { TodayTokens = tk } : entry.Transcript);
            }
        }
        return new ClaudeFiles
        {
            Runs = all.Take(5).ToList(),
            TodayCost = costs.Count == 0 ? null : costs.Sum(),
            Transcripts = list,
            TodayTokens = tokens.Count == 0 ? null : tokens.Values.Aggregate(new Tokens(), (a, b) => a + b),
            TodaySessions = tokens.Count,
            Running = selected.Count > 0 && now - selected[0].File.Modified <= ProjectMonitor.ClaudeActiveWindow,
        };
    }

    /// True when a project folder looks like it uses Project Toolkit (`toolkit/` folder or `gate.json`).
    public static bool HasProjectToolkit(string dir)
        => Directory.Exists(Path.Combine(dir, "toolkit")) || Files.Info(Path.Combine(dir, "gate.json")) != null;

    /// Optional Project Toolkit to-do file inside a project folder: `AI-TODO.md`, or `TODO.md` when Project Toolkit is present.
    public static FileRecord? ProjectTodoFile(string dir)
    {
        if (Files.Info(Path.Combine(dir, "AI-TODO.md")) is { Size: <= 262_144 } ai) return ai;
        if (HasProjectToolkit(dir) && Files.Info(Path.Combine(dir, "TODO.md")) is { Size: <= 262_144 } td) return td;
        return null;
    }

    /// Reads optional Project Toolkit AI to-do lists (`~/AI-TODO.md` and project-local lists).
    /// Returns empty when Project Toolkit is not in use.
    public TodoFiles ReadTodos(IEnumerable<string>? projectDirs = null, string? home = null)
    {
        var root = home ?? Paths.Home;
        var lists = new List<TodoList>();
        var kept = new List<FileRecord>();
        var seenPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        void Load(FileRecord f, string id, string name, string? projectKey)
        {
            if (f.Size > 262_144 || !seenPaths.Add(f.Path)) return;
            kept.Add(f);
            var parsed = todoLists.Get(f, file =>
                Files.Tail(file, 262_144) is { } tail
                    ? Parse.TodoListFrom(System.Text.Encoding.UTF8.GetString(tail.Data), id, name, projectKey, file.Modified)
                    : null);
            if (parsed != null) lists.Add(parsed);
        }

        if (Files.Info(Path.Combine(root, "AI-TODO.md")) is { } homeTodo)
            Load(homeTodo, "home", "AI-TODO", null);

        var seenDirs = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { root };
        foreach (var dir in projectDirs ?? KnownProjectDirs)
        {
            if (!seenDirs.Add(dir)) continue;
            if (ProjectTodoFile(dir) is { } f && Parse.ProjectFromPath(dir) is { } proj)
                Load(f, proj.Key, proj.Name, proj.Key);
        }
        todoLists.Keep(kept);
        return new TodoFiles { Lists = lists };
    }

    /// Command output is never logged, only what went wrong.
    static void Report(string command, string problem) => ErrorLog.Shared.Log("status", $"`{command}` {problem}");

    public CommandInfo ReadCommands(bool antigravity, bool claude)
    {
        var daemon = Parse.NotAvailable;
        const string agyName = "agy remote-control status";
        switch (antigravity ? Command.AgyDaemon.Run() : null)
        {
            case null: daemon = "Not allowed"; break;
            case Outcome.Output o:
                var state = Parse.DaemonState(System.Text.Encoding.UTF8.GetString(o.Data));
                daemon = state ?? Parse.NotAvailable;
                if (state == null) Report(agyName, $"gave no daemon state (exit {o.Exit})");
                break;
            case Outcome.NotFound: daemon = "agy not found"; Report(agyName, "failed: agy not found"); break;
            case Outcome.TimedOut: daemon = "Timed out"; Report(agyName, "timed out"); break;
            default: Report(agyName, "could not be started"); break;
        }
        var (auth, text) = claude ? ReadAuth() : (null, "Permission not given");
        return new CommandInfo { DaemonState = daemon, Auth = auth, AuthText = text };
    }

    public static (AuthStatus?, string) ReadAuth()
    {
        const string name = "claude auth status";
        switch (Command.ClaudeAuth.Run())
        {
            case Outcome.Output o:
                // Signed out exits non-zero but still prints readable JSON.
                var auth = Parse.Auth(o.Data);
                if (auth?.LoggedIn == null) Report(name, $"output could not be parsed (exit {o.Exit})");
                return (auth, auth?.Text ?? Parse.NotAvailable);
            case Outcome.NotFound: Report(name, "failed: claude not found"); return (null, "claude not found");
            case Outcome.TimedOut: Report(name, "timed out"); return (null, "Timed out");
            default: Report(name, "could not be started"); return (null, Parse.NotAvailable);
        }
    }
}
