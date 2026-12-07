namespace AgentMonitor;

// Pure project grouping, current-task summaries and stuck / duplicate-work warnings.

public enum WarningSeverity { Warning, Danger }
public enum WarningKind { StuckNoProgress, StuckLooping, DuplicateRepo, DuplicateInstall }

public sealed record ProjectWarning(string Id, WarningKind Kind, WarningSeverity Severity, string Message,
    string? ProjectKey, IReadOnlyList<Provider> Agents);

public sealed record ProjectTask(string Id, Provider Agent, string? SessionId, bool IsRunning, bool IsStuck,
    string TaskLine, DateTimeOffset? LastActivity, string? InstallTool);

public sealed record ProjectSummary(string Id, string? ProjectKey, string Name, bool IsInProgress,
    IReadOnlyList<ProjectTask> Tasks, IReadOnlyList<ProjectWarning> Warnings, DateTimeOffset? LastActivity);

public sealed record ProjectsSnapshot(IReadOnlyList<ProjectSummary> Projects, IReadOnlyList<ProjectWarning> Warnings)
{
    public IEnumerable<ProjectSummary> InProgress => Projects.Where(p => p.IsInProgress);
    public IEnumerable<ProjectWarning> WarningsFor(Provider agent) => Warnings.Where(w => w.Agents.Contains(agent));
}

public static class ProjectMonitor
{
    public static readonly TimeSpan StuckThreshold = TimeSpan.FromMinutes(5);
    public static readonly TimeSpan StuckDangerThreshold = TimeSpan.FromMinutes(15);
    public static readonly TimeSpan UnendedStuckCutoff = TimeSpan.FromMinutes(30);
    /// Matches the reader's 90-second active transcript window.
    public static readonly TimeSpan ClaudeActiveWindow = TimeSpan.FromSeconds(90);
    public static readonly TimeSpan DuplicateInstallWindow = TimeSpan.FromMinutes(5);
    public static readonly TimeSpan RecentProjectWindow = TimeSpan.FromHours(24);

    sealed record Job(string Id, Provider Agent, string? SessionId, string? ProjectKey, string? ProjectName,
        bool IsRunning, bool IsStuckNoProgress, TimeSpan StuckDuration, string? RepeatingAction, string TaskLine,
        DateTimeOffset? LastActivity, string? InstallTool, DateTimeOffset? InstallAt)
    {
        public bool IsActive => IsRunning || IsStuckNoProgress;
    }

    sealed class Group
    {
        public string? Key; public string Name = ""; public List<Job> Jobs = new();
    }

    public static ProjectsSnapshot Analyze(AgyFiles agy, ClaudeFiles claude, DateTimeOffset now,
        bool showAntigravity = true, bool showClaude = true)
    {
        var jobs = new List<Job>();
        if (showAntigravity && AgyJob(agy, now) is { } aj) jobs.Add(aj);
        if (showClaude) jobs.AddRange(ClaudeJobs(claude, now));

        var warnings = new List<ProjectWarning>();
        foreach (var job in jobs)
        {
            var scope = job.ProjectKey != null ? $" in {job.ProjectName ?? "project"}" : "";
            if (job.IsStuckNoProgress)
            {
                var severity = job.StuckDuration >= StuckDangerThreshold ? WarningSeverity.Danger : WarningSeverity.Warning;
                warnings.Add(new ProjectWarning($"stuck-{job.Id}", WarningKind.StuckNoProgress, severity,
                    $"{job.Agent.Title()} stuck ({Fmt.ShortMinutes(job.StuckDuration.TotalSeconds)} no progress){scope}",
                    job.ProjectKey, new[] { job.Agent }));
            }
            if (job.RepeatingAction is { } action)
                warnings.Add(new ProjectWarning($"loop-{job.Id}", WarningKind.StuckLooping, WarningSeverity.Warning,
                    $"{job.Agent.Title()} looping: {action}{scope}", job.ProjectKey, new[] { job.Agent }));
        }

        // Jobs with a known project key group together; unknown-project jobs stay per agent.
        var grouped = new Dictionary<string, Group>();
        var order = new List<string>();
        foreach (var job in jobs)
        {
            var id = job.ProjectKey ?? $"unknown-{job.Agent.Key()}";
            var fallback = job.ProjectKey == null ? $"{job.Agent.Title()} (project unknown)" : "Project";
            if (grouped.TryGetValue(id, out var existing))
            {
                if (existing.Name == fallback && job.ProjectName != null) existing.Name = job.ProjectName;
                existing.Jobs.Add(job);
            }
            else
            {
                grouped[id] = new Group { Key = job.ProjectKey, Name = job.ProjectName ?? fallback, Jobs = { job } };
                order.Add(id);
            }
        }

        // Same-repo concurrent jobs and duplicate dependency installs.
        foreach (var id in order)
        {
            var g = grouped[id];
            if (g.Key is not { } projectKey) continue;
            var active = g.Jobs.Where(j => j.IsActive).ToList();
            var installing = g.Jobs.Where(j =>
            {
                if (j.InstallTool == null) return false;
                if (j.IsActive) return true;
                return (j.InstallAt ?? j.LastActivity) is { } at && now - at <= DuplicateInstallWindow;
            }).ToList();

            var dupInstall = false;
            if (installing.Count >= 2 && installing.Any(j => j.IsActive))
            {
                dupInstall = true;
                var tools = installing.Select(j => j.InstallTool!).Distinct().ToList();
                var msg = tools.Count == 1 ? $"Duplicate {tools[0]} install in {g.Name}" : $"Duplicate dependency install in {g.Name}";
                warnings.Add(new ProjectWarning($"dup-install-{projectKey}", WarningKind.DuplicateInstall,
                    WarningSeverity.Danger, msg, projectKey, OrderedAgents(installing)));
            }
            if (active.Count >= 2 && !(dupInstall && active.Count == installing.Count(j => j.IsActive)))
            {
                var agents = OrderedAgents(active);
                var msg = agents.Contains(Provider.Antigravity) && agents.Contains(Provider.Claude)
                    ? $"Antigravity & Claude both running in {g.Name}"
                    : agents.SequenceEqual(new[] { Provider.Claude }) ? $"{active.Count} Claude sessions running in {g.Name}"
                    : $"{active.Count} jobs running in {g.Name}";
                warnings.Add(new ProjectWarning($"dup-repo-{projectKey}", WarningKind.DuplicateRepo,
                    WarningSeverity.Warning, msg, projectKey, agents));
            }
        }

        var sorted = warnings.OrderBy(w => w.Severity == WarningSeverity.Danger ? 0 : 1).ThenBy(w => Rank(w.Kind)).ToList();

        var summaries = new List<ProjectSummary>();
        foreach (var id in order)
        {
            var g = grouped[id];
            var projectWarnings = sorted.Where(w => g.Key != null
                ? w.ProjectKey == g.Key
                : w.ProjectKey == null && g.Jobs.Any(j => w.Agents.Contains(j.Agent))).ToList();
            var tasks = SelectVisible(g.Jobs).Select(j => new ProjectTask(j.Id, j.Agent, j.SessionId, j.IsRunning,
                j.IsStuckNoProgress || j.RepeatingAction != null, j.TaskLine, j.LastActivity, j.InstallTool)).ToList();
            var newest = g.Jobs.Where(j => j.LastActivity != null).Select(j => j.LastActivity!.Value).DefaultIfEmpty().Max();
            summaries.Add(new ProjectSummary(id, g.Key, g.Name, g.Jobs.Any(j => j.IsActive), tasks, projectWarnings,
                g.Jobs.Any(j => j.LastActivity != null) ? newest : null));
        }

        summaries = summaries
            .OrderByDescending(s => s.IsInProgress)
            .ThenByDescending(s => s.Warnings.Count > 0)
            .ThenByDescending(s => s.LastActivity ?? DateTimeOffset.MinValue)
            .ToList();

        var activeOrRecent = summaries.Where(s => s.IsInProgress || s.Warnings.Count > 0
            || (s.LastActivity is { } la && now - la <= RecentProjectWindow)).ToList();
        return new ProjectsSnapshot(activeOrRecent.Count == 0 ? summaries.Take(3).ToList() : activeOrRecent, sorted);
    }

    static Job? AgyJob(AgyFiles a, DateTimeOffset now)
    {
        if (!a.Running && a.Run == null && a.LogModified == null) return null;
        var logDate = a.Log.LastActivity ?? a.LogModified;
        var progressDate = a.Log.LastProgress ?? logDate;
        var logTime = a.LogModified ?? logDate;
        var runNewerThanLog = a.Run is { } run0 && (logTime is not { } lt || run0.Modified > lt);

        string? key, name;
        if (a.Running || !runNewerThanLog)
        {
            // A result saved before this run began belongs to an earlier one, maybe in another repo.
            var sameRun = a.Run != null && a.Log.RunStart is { } rs && a.Run.Modified >= rs;
            key = a.Log.ProjectKey ?? (sameRun ? a.Run?.ProjectKey : null);
            name = a.Log.ProjectName ?? (sameRun ? a.Run?.ProjectName : null);
        }
        else
        {
            key = a.Run?.ProjectKey ?? a.Log.ProjectKey;
            name = a.Run?.ProjectName ?? a.Log.ProjectName;
        }

        var stuck = false; var stuckFor = TimeSpan.Zero;
        if (progressDate is { } p)
        {
            var gap = now - p;
            if (a.Running && gap >= StuckThreshold) { stuck = true; stuckFor = gap; }
            else if (!a.Log.Ended && !runNewerThanLog && gap >= StuckThreshold && gap <= UnendedStuckCutoff) { stuck = true; stuckFor = gap; }
        }

        var isActive = a.Running || stuck;
        var repeating = isActive ? a.Log.RepeatingAction : null;
        var lastActivity = isActive ? logDate : (a.Run?.Modified ?? a.LogModified);
        var installAt = a.Log.InstallAt ?? logDate;
        var recentInstall = a.Log.InstallTool != null
            && ((isActive && a.Log.Installing) || (installAt is { } ia && now - ia <= DuplicateInstallWindow));

        string line;
        if (stuck)
            line = a.Log.CurrentAction is { } act ? $"{act} · no progress {Fmt.ShortMinutes(stuckFor.TotalSeconds)}"
                : $"No progress for {Fmt.ShortMinutes(stuckFor.TotalSeconds)}";
        else if (a.Running)
            line = a.Log.CurrentAction is { } act2 ? $"Running · {act2}" : a.Log.Model is { } m ? $"Current run · {m}" : "Current run";
        else line = RecentActivity.Line(a, now) ?? "Idle";

        return new Job($"agy-{a.Run?.Id ?? "current"}", Provider.Antigravity, a.Run?.Id, key, name, a.Running, stuck,
            stuckFor, repeating, line, lastActivity, recentInstall ? a.Log.InstallTool : null, recentInstall ? installAt : null);
    }

    static List<Job> ClaudeJobs(ClaudeFiles c, DateTimeOffset now)
    {
        var jobs = new List<Job>();
        for (var idx = 0; idx < c.Transcripts.Count; idx++)
        {
            var s = c.Transcripts[idx];
            var activity = s.LastActivity ?? s.Modified;
            var progress = s.LastProgress ?? s.LastActivity ?? s.Modified;
            var mtimeAge = now - s.Modified;
            var running = (idx == 0 && c.Running) || (mtimeAge >= TimeSpan.FromSeconds(-5) && mtimeAge <= ClaudeActiveWindow);

            var stuck = false; var stuckFor = TimeSpan.Zero;
            var gap = now - progress;
            if (running && !s.TurnEnded && gap >= StuckThreshold) { stuck = true; stuckFor = gap; }
            else if (s.PendingToolUse && gap >= StuckThreshold && gap <= UnendedStuckCutoff) { stuck = true; stuckFor = gap; }

            var isActive = running || stuck;
            var repeating = isActive ? s.RepeatingAction : null;
            var installAt = s.InstallAt ?? activity;
            var recentInstall = s.InstallTool != null && ((isActive && s.Installing) || now - installAt <= DuplicateInstallWindow);

            string line;
            if (stuck)
                line = s.CurrentAction is { } a ? $"{a} · no progress {Fmt.ShortMinutes(stuckFor.TotalSeconds)}"
                    : $"No progress for {Fmt.ShortMinutes(stuckFor.TotalSeconds)}";
            else if (running)
                line = s.CurrentAction is { } a2 ? $"Running · {a2}" : s.Model is { } m ? $"Current session · {m}" : "Current session";
            else line = string.Join(" · ", new[] { Fmt.Ago(activity, now), "Idle", s.Model }.Where(x => x != null));

            var sid = s.Id.Length == 0 ? $"s{idx}" : s.Id;
            jobs.Add(new Job($"claude-{idx}-{sid}", Provider.Claude, s.Id.Length == 0 ? null : s.Id, s.ProjectKey, s.ProjectName,
                running, stuck, stuckFor, repeating, line, activity, recentInstall ? s.InstallTool : null, recentInstall ? installAt : null));
        }

        if (jobs.Count == 0 && c.Runs.Count > 0)
        {
            var run = c.Runs[0];
            jobs.Add(new Job($"claude-run-{run.Id ?? "last"}", Provider.Claude, run.Id, run.ProjectKey, run.ProjectName,
                c.Running, false, TimeSpan.Zero, null, RecentActivity.Line(c, now) ?? "Idle", run.Modified, null, null));
        }
        return jobs;
    }

    /// All active/stuck jobs in a project plus at most one newest idle job per agent.
    static List<Job> SelectVisible(List<Job> jobs)
    {
        var active = jobs.Where(j => j.IsActive).OrderByDescending(j => j.LastActivity ?? DateTimeOffset.MinValue).ToList();
        var activeAgents = active.Select(j => j.Agent).ToHashSet();
        var seen = new HashSet<Provider>();
        var idle = new List<Job>();
        foreach (var j in jobs.Where(j => !j.IsActive).OrderByDescending(j => j.LastActivity ?? DateTimeOffset.MinValue))
        {
            if (activeAgents.Contains(j.Agent) || !seen.Add(j.Agent)) continue;
            idle.Add(j);
        }
        return active.Concat(idle).ToList();
    }

    static IReadOnlyList<Provider> OrderedAgents(List<Job> jobs)
    {
        var l = new List<Provider>();
        if (jobs.Any(j => j.Agent == Provider.Antigravity)) l.Add(Provider.Antigravity);
        if (jobs.Any(j => j.Agent == Provider.Claude)) l.Add(Provider.Claude);
        return l;
    }

    static int Rank(WarningKind k) => k switch
    {
        WarningKind.DuplicateInstall => 0, WarningKind.DuplicateRepo => 1, WarningKind.StuckNoProgress => 2, _ => 3,
    };
}
