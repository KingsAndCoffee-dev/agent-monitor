namespace AgentMonitor.Web;

// The one JSON shape the page reads. Only display text: no paths, project keys, prompts or replies.
public sealed record Row(string Label, string Value, string? Tone = null);
public sealed record Bar(string Label, string Value, double Used, string? Note, bool Stale);
public sealed record Note(string Text, string? Tone = null);
public sealed record Card(string Title, string? Status = null, string Tone = "muted")
{
    public List<Row> Rows { get; init; } = new();
    public List<Bar> Bars { get; init; } = new();
    public List<Note> Notes { get; init; } = new();
    /// A command for the user to copy and run. The server never runs it.
    public string? Command { get; init; }
    public string? Link { get; init; }
    public string? LinkText { get; init; }
}
public sealed record Tab(string Id, string Title, string Tone, List<Card> Cards);
public sealed record PageData(List<Tab> Tabs, List<Card> Simple, string Daemon, string Updated);

/// Mirrors the desktop views (windows/App/Views.cs). Pure functions of a snapshot.
public static class PageBuilder
{
    public static PageData Build(Snapshot s, DateTimeOffset now)
    {
        var projects = ProjectMonitor.Analyze(s.Agy, s.Claude, now, true, true);
        var projectTone = projects.Warnings.Any(w => w.Severity == WarningSeverity.Danger) ? "danger"
            : projects.Warnings.Count > 0 ? "warning" : "muted";
        var tabs = new List<Tab>
        {
            new("antigravity", "Antigravity", Tone(s.AgyStatus(now)), new() { Agy(s, projects, now), AgyUsage(s) }),
            new("claude", "Claude Code", Tone(s.ClaudeStatus()), Claude(s, projects, now)),
            new("grok", "Grok", GrokTone(s), new() { Grok(s) }),
            new("projects", "Projects", projectTone, Projects(projects, now)),
        };
        return new PageData(tabs, Simple(s, projects, now), "Daemon: " + s.Commands.DaemonState, "Updated " + Fmt.Time(s.At));
    }

    static string Tone(RunStatus s) => s switch
    {
        RunStatus.Running => "accent", RunStatus.Idle => "success", RunStatus.Error => "danger",
        RunStatus.NotSignedIn => "warning", _ => "muted",
    };

    static string GrokTone(Snapshot s) => s.GrokWarning != null || s.GrokStale ? "warning" : s.Grok == null ? "muted" : "success";

    static Note Warn(ProjectWarning w) => new(w.Message, w.Severity == WarningSeverity.Danger ? "danger" : "warning");

    static Bar ToBar(UsageLimit l, bool stale) =>
        new((l.Group == null ? "" : l.Group + " · ") + l.Name, l.PercentText, l.UsedFraction,
            l.Reset is { } r ? "Resets " + Fmt.Reset(r) : null, stale);

    static Card Agy(Snapshot s, ProjectsSnapshot projects, DateTimeOffset now)
    {
        var a = s.Agy;
        var status = s.AgyStatus(now);
        var card = new Card("Antigravity", status.Text(), Tone(status));
        if (a.Running)
        {
            card.Rows.Add(new("Current run", a.RunningFor is { } f ? Fmt.Duration(f) : "now"));
            if (a.Log.Model is { } m) card.Rows.Add(new("Model", m));
            if (a.Log.CurrentAction is { } act) card.Rows.Add(new("Doing", act));
        }
        if (a.Log.ProjectName is { } project) card.Rows.Add(new("Project", project));
        if (a.Run is { } run)
        {
            card.Rows.Add(new("Last result", run.IsError ? "Error" : run.Status ?? "Saved", run.IsError ? "danger" : null));
            if (run.Turns is { } turns) card.Rows.Add(new("Turns", turns.ToString()));
            if (run.Duration != null) card.Rows.Add(new("Duration", Fmt.Duration(run.Duration)));
            if (run.TotalTokens is { } tk) card.Rows.Add(new("Tokens", Fmt.Count(tk)));
            card.Rows.Add(new("Saved", Fmt.Time(run.Modified)));
        }
        else if (!a.Running) card.Notes.Add(new(s.AgyAllowed ? "No saved Antigravity run yet." : "Permission not given"));
        card.Notes.AddRange(projects.WarningsFor(Provider.Antigravity).Select(Warn));
        return card;
    }

    static Card AgyUsage(Snapshot s)
    {
        var card = new Card("Usage") { Command = s.AgySignedIn == false ? "agy" : null };
        if (!s.AgyAllowed) card.Notes.Add(new("Permission not given"));
        else if (s.AgySignedIn == false) card.Notes.Add(new("Not signed in. Run this in a terminal to sign in:", "warning"));
        else if (s.AgyQuota is { } q) card.Bars.AddRange(q.Limits.Select(l => ToBar(l, s.AgyQuotaWarning != null)));
        else card.Notes.Add(new(s.AgyQuotaWarning == null ? "Reading usage…" : "No usage data"));
        if (s.AgyQuotaWarning is { } w) card.Notes.Add(new("Usage read failed: " + w, "warning"));
        return card;
    }

    static List<Card> Claude(Snapshot s, ProjectsSnapshot projects, DateTimeOffset now)
    {
        var c = s.Claude;
        var status = s.ClaudeStatus();
        var signedOut = s.Commands.Auth?.LoggedIn == false;
        var card = new Card("Claude Code", status.Text(), Tone(status))
        {
            Command = signedOut ? Commands.ClaudeSignIn : null,
            Link = "https://claude.ai/settings/usage", LinkText = "Plan usage on claude.ai",
        };
        card.Rows.Add(new("Account", s.Commands.AuthText, signedOut ? "warning" : null));
        if (c.TodayTokens is { } t)
        {
            card.Rows.Add(new("Tokens today", $"{Fmt.Count(t.Total)} · {c.TodaySessions} session{(c.TodaySessions == 1 ? "" : "s")}"));
            card.Notes.Add(new($"{Fmt.Count(t.Input)} in · {Fmt.Count(t.Output)} out · {Fmt.Count(t.CacheRead + t.CacheWrite)} cache"));
        }
        else card.Rows.Add(new("Tokens today", "none yet"));
        if (c.TodayCost is { } cost) card.Rows.Add(new("Cost today", Fmt.Cost(cost)));
        if (RecentActivity.Line(c, now) is { } line) card.Notes.Add(new(line));
        card.Notes.AddRange(projects.WarningsFor(Provider.Claude).Select(Warn));
        var cards = new List<Card> { card };
        if (c.Transcripts.Count > 0)
        {
            var list = new Card("Recent sessions (tokens today)");
            list.Rows.AddRange(c.Transcripts.Take(5).Select(tr => new Row(tr.ProjectName ?? "Unknown project",
                (tr.TodayTokens is { } tk ? Fmt.Count(tk.Total) + " · " : "") + Fmt.Ago(tr.LastActivity ?? tr.Modified, now))));
            cards.Add(list);
        }
        return cards;
    }

    static Card Grok(Snapshot s)
    {
        var card = new Card("Grok", s.GrokSource, GrokTone(s)) { Link = "https://grok.com/dashboard", LinkText = "Grok dashboard" };
        if (s.Grok is { } g)
        {
            card.Bars.Add(ToBar(g.Weekly, s.GrokStale));
            if (g.Plan is { } plan) card.Rows.Add(new("Plan", plan));
            if (g.CreditsUsd is { } credits) card.Rows.Add(new("Credits left", Fmt.Dollars(credits)));
            card.Rows.Add(new("Updated", Fmt.Time(g.Updated)));
            card.Rows.AddRange(g.Bots.Select(b => new Row(b.Name, $"{b.SharePercent:0.#}%")));
        }
        else card.Notes.Add(new("No Grok usage data. Agent Monitor reads grok-usage.json from its data folder."));
        if (s.GrokWarning is { } w) card.Notes.Add(new(w, "warning"));
        return card;
    }

    static List<Card> Projects(ProjectsSnapshot p, DateTimeOffset now)
    {
        var warnings = new Card("Warnings");
        warnings.Notes.AddRange(p.Warnings.Count == 0 ? new[] { new Note("None") } : p.Warnings.Select(Warn).ToArray());
        var cards = new List<Card> { warnings };
        void Add(string title, List<ProjectSummary> list)
        {
            var card = new Card(title);
            if (list.Count == 0) card.Notes.Add(new("None"));
            foreach (var proj in list)
            {
                card.Rows.Add(new(proj.Name, proj.LastActivity is { } la ? Fmt.Ago(la, now) : ""));
                card.Notes.AddRange(proj.Tasks.Select(t => new Note($"{t.Agent.Title()} · {t.TaskLine}", t.IsStuck ? "warning" : null)));
            }
            cards.Add(card);
        }
        Add("In progress", p.InProgress.ToList());
        var recent = p.Projects.Where(x => !x.IsInProgress).ToList();
        if (recent.Count > 0) Add("Recent projects", recent);
        return cards;
    }

    static List<Card> Simple(Snapshot s, ProjectsSnapshot projects, DateTimeOffset now)
    {
        var grok = new Card("Grok", s.GrokSource, GrokTone(s));
        if (s.Grok is { } g) grok.Bars.Add(ToBar(g.Weekly, s.GrokStale));
        var agy = new Card("Antigravity", s.AgyStatus(now).Text(), Tone(s.AgyStatus(now)));
        agy.Notes.Add(new(RecentActivity.Line(s.Agy, now) ?? RecentActivity.None));
        if (s.AgyQuota?.Headline is { } h) agy.Bars.Add(ToBar(h, s.AgyQuotaWarning != null));
        var claude = new Card("Claude Code", s.ClaudeStatus().Text(), Tone(s.ClaudeStatus()));
        claude.Notes.Add(new(RecentActivity.Line(s.Claude, now) ?? RecentActivity.None));
        if (s.Claude.TodayTokens is { } t) claude.Rows.Add(new("Tokens today", Fmt.Count(t.Total)));
        var summary = new Card("Projects");
        var running = projects.InProgress.Count();
        summary.Notes.Add(projects.Warnings.Count > 0 ? Warn(projects.Warnings[0])
            : new(running > 0 ? $"{running} project{(running == 1 ? "" : "s")} in progress" : "No active projects"));
        return new() { grok, agy, claude, summary };
    }
}
