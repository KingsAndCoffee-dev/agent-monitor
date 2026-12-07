namespace AgentMonitor;

public enum IconState { Idle, Running, Done }

/// Follows which jobs are active from one refresh to the next.
public sealed class JobActivity
{
    /// How long "done" shows after the last active job finishes.
    public static readonly TimeSpan DoneDuration = TimeSpan.FromSeconds(10);

    HashSet<string> active = new();
    readonly HashSet<string> batch = new();     // every job seen active since the app was last not busy
    DateTimeOffset? doneUntil;

    /// Ids of running or stuck tasks, keyed on the session. Antigravity has one job at a time.
    public static HashSet<string> ActiveIds(ProjectsSnapshot s) =>
        s.Projects.SelectMany(p => p.Tasks).Where(t => t.IsRunning || t.IsStuck)
            .Select(t => t.Agent == Provider.Antigravity ? "agy" : "claude-" + (t.SessionId ?? t.Id)).ToHashSet();

    /// True when this update is the one where the last active job finished.
    public bool Update(HashSet<string> next, DateTimeOffset now)
    {
        var wasBusy = active.Count > 0;
        active = next;
        if (next.Count == 0)
        {
            if (wasBusy) doneUntil = now + DoneDuration;
            return wasBusy;
        }
        if (!wasBusy) batch.Clear();
        batch.UnionWith(next);
        doneUntil = null;
        return false;
    }

    public IconState State(DateTimeOffset now)
    {
        if (active.Count > 0) return IconState.Running;
        return doneUntil is { } d && now < d ? IconState.Done : IconState.Idle;
    }
}

/// A saved result of one headless job.
public sealed record JobOutcome(string Id, Provider Agent, bool Failed, DateTimeOffset Finished);

/// Reports each job's change to failed once, however often the files are re-read.
public sealed class FailureTracker
{
    readonly DateTimeOffset since;
    readonly Dictionary<string, JobOutcome> latest = new();

    /// Results saved before `since` (usually the app's launch) are old news.
    public FailureTracker(DateTimeOffset since) => this.since = since;

    public static List<JobOutcome> Outcomes(AgyFiles agy, ClaudeFiles claude)
    {
        static JobOutcome Make(Provider p, string? id, bool failed, DateTimeOffset at) =>
            new($"{p.Key()}-{id ?? at.ToUnixTimeSeconds().ToString()}", p, failed, at);
        var list = new List<JobOutcome>();
        if (agy.Run is { } r) list.Add(Make(Provider.Antigravity, r.Id, r.IsError, r.Modified));
        list.AddRange(claude.Runs.Select(c => Make(Provider.Claude, c.Id, c.IsError, c.Modified)));
        return list;
    }

    public List<JobOutcome> NewFailures(IEnumerable<JobOutcome> outcomes)
    {
        var found = new List<JobOutcome>();
        // Oldest first, and never going back: one session can have several result files.
        foreach (var next in outcomes.OrderBy(o => o.Finished))
        {
            latest.TryGetValue(next.Id, out var previous);
            if (previous != null && next.Finished <= previous.Finished) continue;
            latest[next.Id] = next;
            if (next.Failed && previous?.Failed != true && next.Finished > since) found.Add(next);
        }
        return found;
    }
}

/// The one-line "latest activity" of each agent in Simple view.
public static class RecentActivity
{
    public const string None = "No recent activity";

    public static string? Line(AgyFiles a, DateTimeOffset now)
    {
        string At(DateTimeOffset? d, string text) => d is { } v ? $"{Fmt.Ago(v, now)} · {text}" : text;
        if (a.Running) return At(a.LogModified, "Current run");
        if (a.Run is { } run)
        {
            var text = run.IsError ? "Error" : (run.Status ?? "Last run");
            if (!string.IsNullOrEmpty(run.Note)) text += " — " + Parse.MaskEmails(run.Note);
            return At(run.Modified, text);
        }
        if (a.LogModified is { } lm) return At(lm, "Last run");
        return a.DaemonLine is { } d ? "Daemon log — " + Parse.MaskEmails(d) : null;
    }

    public static string? Line(ClaudeFiles c, DateTimeOffset now)
    {
        static string Join(string a, string b, string? m) => string.Join(" · ", new[] { a, b, m }.Where(x => x != null));
        if (c.UseSession && c.Transcripts.Count > 0)
        {
            var s = c.Transcripts[0];
            return Join(Fmt.Ago(s.LastActivity ?? s.Modified, now), c.Running ? "Current session" : "Last session", s.Model);
        }
        if (c.Runs.Count == 0) return null;
        var run = c.Runs[0];
        return Join(Fmt.Ago(run.Modified, now), run.IsError ? "Error" : run.Status, run.Models.Count == 0 ? null : string.Join(", ", run.Models));
    }
}
