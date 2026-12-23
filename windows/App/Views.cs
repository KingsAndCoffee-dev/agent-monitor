using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace AgentMonitor.App;

enum MonitorTab { Antigravity, Claude, Grok, Projects }

/// What each tab and Simple view show. Pure functions of a snapshot: no timers, no reads.
sealed class Views
{
    readonly AppSettings settings;
    readonly Action<Provider> signIn;

    public Views(AppSettings settings, Action<Provider> signIn)
    {
        this.settings = settings;
        this.signIn = signIn;
    }

    public static string Title(MonitorTab t) => t switch
    {
        MonitorTab.Antigravity => "Antigravity", MonitorTab.Claude => "Claude Code", MonitorTab.Grok => "Grok", _ => "Projects",
    };

    /// Always in the same order. Projects is always shown; the rest follow Settings.
    public IEnumerable<MonitorTab> Visible()
    {
        if (settings.ShowAntigravity) yield return MonitorTab.Antigravity;
        if (settings.ShowClaude) yield return MonitorTab.Claude;
        if (settings.ShowGrok) yield return MonitorTab.Grok;
        yield return MonitorTab.Projects;
    }

    public Brush Dot(MonitorTab t, Snapshot s, DateTimeOffset now) => t switch
    {
        MonitorTab.Antigravity => Theme.For(s.AgyStatus(now)),
        MonitorTab.Claude => Theme.For(s.ClaudeStatus()),
        MonitorTab.Grok => GrokColor(s),
        _ => ProjectsOf(s, now).Warnings.Any(w => w.Severity == WarningSeverity.Danger) ? Theme.Danger
            : ProjectsOf(s, now).Warnings.Count > 0 ? Theme.Warning : Theme.Muted,
    };

    public ProjectsSnapshot ProjectsOf(Snapshot s, DateTimeOffset now) =>
        ProjectMonitor.Analyze(s.Agy, s.Claude, now, settings.ShowAntigravity, settings.ShowClaude);

    /// Warning when there is a warning or the data is stale, muted with no data, otherwise success.
    public static Brush GrokColor(Snapshot s) =>
        s.GrokWarning != null || s.GrokStale ? Theme.Warning : s.Grok == null ? Theme.Muted : Theme.Success;

    public IEnumerable<UIElement> Body(MonitorTab tab, Snapshot s, DateTimeOffset now) => tab switch
    {
        MonitorTab.Antigravity => Antigravity(s, now),
        MonitorTab.Claude => Claude(s, now),
        MonitorTab.Grok => Grok(s, now),
        _ => Projects(s, now),
    };

    // MARK: Antigravity

    IEnumerable<UIElement> Antigravity(Snapshot s, DateTimeOffset now)
    {
        var a = s.Agy;
        var status = s.AgyStatus(now);
        var rows = new List<UIElement> { Ui.Header("Antigravity", status.Text(), Theme.For(status)) };
        if (a.Running)
        {
            rows.Add(Ui.Row("Current run", a.RunningFor is { } f ? Fmt.Duration(f) : "now"));
            if (a.Log.Model is { } m) rows.Add(Ui.Row("Model", m));
            if (a.Log.CurrentAction is { } act) rows.Add(Ui.Row("Doing", act));
        }
        if (a.Log.ProjectName is { } project) rows.Add(Ui.Row("Project", project));
        if (a.Run is { } run)
        {
            if (a.Running) rows.Add(Ui.Text("Last result", Theme.Muted, 12));
            rows.Add(Ui.Row("Result", run.IsError ? "Error" : run.Status ?? "Saved", run.IsError ? Theme.Danger : null));
            if (run.Id != null) rows.Add(Ui.Row("Conversation", run.Id));
            if (run.Turns is { } turns) rows.Add(Ui.Row("Turns", turns.ToString()));
            if (run.Duration != null) rows.Add(Ui.Row("Duration", Fmt.Duration(run.Duration)));
            if (run.TotalTokens is { } tk) rows.Add(Ui.Row("Tokens", Fmt.Count(tk)));
            if (run.Note is { Length: > 0 } note) rows.Add(Ui.Text(note, Theme.Muted, 12));
            rows.Add(Ui.Row("Saved", Fmt.Time(run.Modified)));
        }
        else if (!a.Running) rows.Add(Ui.Text("No saved Antigravity run yet. Headless runs saved as agy*.json in the temporary folder show here.", Theme.Muted, 12));
        if (a.LogModified != null) rows.Add(Ui.Row("Log updated", Fmt.Time(a.LogModified)));
        foreach (var w in ProjectsOf(s, now).WarningsFor(Provider.Antigravity)) rows.Add(Ui.Warning(w));
        yield return Ui.Card(rows.ToArray());
        yield return AntigravityUsage(s);
    }

    UIElement AntigravityUsage(Snapshot s)
    {
        var rows = new List<UIElement> { Ui.Text("Usage", size: 14, weight: FontWeights.SemiBold) };
        if (!s.AgyAllowed) rows.Add(Ui.Text("Permission not given. Allow it in Settings.", Theme.Muted));
        else if (s.AgySignedIn == false)
        {
            rows.Add(Ui.Text("Not signed in", Theme.Warning));
            rows.Add(Ui.TextButton("Sign in", () => signIn(Provider.Antigravity)));
        }
        else if (s.AgyQuota is { } quota)
        {
            foreach (var l in quota.Limits) rows.Add(Ui.UsageBar(l, s.AgyQuotaWarning != null));
            if (s.AgyQuotaAt is { } at) rows.Add(Ui.Text("Read " + Fmt.Time(at), Theme.Muted, 11, wrap: false));
        }
        else rows.Add(Ui.Text(s.AgyQuotaWarning == null ? "Reading usage…" : "No usage data", Theme.Muted));
        if (s.AgyQuotaWarning is { } warn) rows.Add(Ui.WarningRow("Usage read failed: " + warn + (s.AgyQuota != null ? " (showing last values)" : ""), false));
        return Ui.Card(rows.ToArray());
    }

    // MARK: Claude

    IEnumerable<UIElement> Claude(Snapshot s, DateTimeOffset now)
    {
        var c = s.Claude;
        var status = s.ClaudeStatus();
        var rows = new List<UIElement> { Ui.Header("Claude Code", status.Text(), Theme.For(status)) };
        rows.Add(Ui.Row("Account", s.Commands.AuthText, s.Commands.Auth?.LoggedIn == false ? Theme.Warning : null));
        if (c.TodayTokens is { } t)
        {
            rows.Add(Ui.Row("Tokens today", $"{Fmt.Count(t.Total)} · {c.TodaySessions} session{(c.TodaySessions == 1 ? "" : "s")}"));
            rows.Add(Ui.Text($"{Fmt.Count(t.Input)} in · {Fmt.Count(t.Output)} out · {Fmt.Count(t.CacheRead + t.CacheWrite)} cache", Theme.Muted, 12, wrap: false));
        }
        else rows.Add(Ui.Row("Tokens today", "none yet"));
        if (c.TodayCost is { } cost) rows.Add(Ui.Row("Cost today", Fmt.Cost(cost)));
        if (RecentActivity.Line(c, now) is { } line) rows.Add(Ui.Text(line, Theme.Muted, 12));
        foreach (var w in ProjectsOf(s, now).WarningsFor(Provider.Claude)) rows.Add(Ui.Warning(w));
        if (s.Commands.Auth?.LoggedIn == false) rows.Add(Ui.TextButton("Copy sign-in command", () => signIn(Provider.Claude)));
        rows.Add(Ui.TextButton("Plan usage on claude.ai", () => Ui.Open(Links.ClaudeUsage)));
        yield return Ui.Card(rows.ToArray());

        if (c.Transcripts.Count > 0)
        {
            var list = new List<UIElement> { Ui.Text("Recent sessions (tokens today)", Theme.Muted, 12) };
            foreach (var tr in c.Transcripts.Take(5))
            {
                var name = tr.ProjectName ?? "Unknown project";
                var value = (tr.TodayTokens is { } tk ? Fmt.Count(tk.Total) + " · " : "") + Fmt.Ago(tr.LastActivity ?? tr.Modified, now);
                list.Add(Ui.Row(name, value));
            }
            yield return Ui.Card(list.ToArray());
        }
        if (c.Runs.Count > 0)
        {
            var list = new List<UIElement> { Ui.Text("Recent saved runs", Theme.Muted, 12) };
            foreach (var r in c.Runs.Take(3))
                list.Add(Ui.Row($"{r.Status} · {Fmt.Ago(r.Modified, now)}", Fmt.Cost(r.Cost), r.IsError ? Theme.Danger : null));
            yield return Ui.Card(list.ToArray());
        }
    }

    // MARK: Grok

    IEnumerable<UIElement> Grok(Snapshot s, DateTimeOffset now)
    {
        var rows = new List<UIElement> { Ui.Header("Grok", s.GrokSource, GrokColor(s)) };
        if (s.Grok is { } g)
        {
            rows.Add(Ui.UsageBar(g.Weekly, s.GrokStale));
            if (g.Plan is { } plan) rows.Add(Ui.Row("Plan", plan));
            if (g.CreditsUsd is { } credits) rows.Add(Ui.Row("Credits left", Fmt.Dollars(credits)));
            rows.Add(Ui.Row("Updated", Fmt.Time(g.Updated)));
            if (g.SharedWithOtherApps) rows.Add(Ui.Text("This usage is shared with other apps.", Theme.Muted, 12));
            if (g.Bots.Count > 0)
            {
                rows.Add(Ui.Text("Grok Bot usage", Theme.Muted, 12));
                foreach (var b in g.Bots) rows.Add(Ui.Row(b.Name, $"{b.SharePercent:0.#}%"));
            }
        }
        else rows.Add(Ui.Text("No Grok usage data yet. Agent Monitor reads grok-usage.json in its data folder, or the Grok Bot cache if it is installed.", Theme.Muted, 12));
        if (s.GrokWarning is { } warn) rows.Add(Ui.WarningRow(warn + (s.Grok != null ? " (showing last values)" : ""), false));
        rows.Add(Ui.TextButton("Grok dashboard", () => Ui.Open(Links.GrokUsage)));
        yield return Ui.Card(rows.ToArray());
    }

    // MARK: Projects

    IEnumerable<UIElement> Projects(Snapshot s, DateTimeOffset now)
    {
        var p = ProjectsOf(s, now);
        var top = new List<UIElement> { Ui.Text("Warnings", size: 14, weight: FontWeights.SemiBold) };
        if (p.Warnings.Count == 0) top.Add(Ui.Text("None", Theme.Muted));
        foreach (var w in p.Warnings) top.Add(Ui.Warning(w));
        yield return Ui.Card(top.ToArray());

        var active = p.InProgress.ToList();
        var progress = new List<UIElement> { Ui.Text("In progress", size: 14, weight: FontWeights.SemiBold) };
        if (active.Count == 0) { progress.Add(Ui.Text("None", Theme.Muted)); progress.Add(Ui.Text("Active projects and current tasks appear here.", Theme.Muted, 12)); }
        foreach (var proj in active) progress.Add(ProjectBlock(proj, now));
        yield return Ui.Card(progress.ToArray());

        if (!s.Todos.IsEmpty) yield return TodoCard(s.Todos);

        var recent = p.Projects.Where(x => !x.IsInProgress).ToList();
        if (recent.Count > 0)
        {
            var list = new List<UIElement> { Ui.Text("Recent projects", Theme.Muted, 12) };
            foreach (var proj in recent) list.Add(ProjectBlock(proj, now));
            yield return Ui.Card(list.ToArray());
        }
    }

    static UIElement TodoCard(TodoFiles todos)
    {
        var summary = todos.ActiveCount == 0
            ? "All clear"
            : string.Join(" · ", new[] { todos.ClaimedCount > 0 ? $"{todos.ClaimedCount} claimed" : null, todos.OpenCount > 0 ? $"{todos.OpenCount} open" : null }.Where(x => x != null));
        var rows = new List<UIElement> { Ui.Header("AI To-Do", summary, todos.ClaimedCount > 0 ? Theme.Accent : Theme.Muted) };
        var entries = todos.Lists.SelectMany(l => l.Items.Select(i => (ListName: l.Name, Item: i))).ToList();
        var ordered = entries.Where(e => e.Item.Status == TodoStatus.Claimed).Concat(entries.Where(e => e.Item.Status == TodoStatus.Open)).ToList();
        if (ordered.Count == 0)
        {
            rows.Add(Ui.Text("No open items in Project Toolkit to-do lists.", Theme.Muted, 12));
        }
        else
        {
            var multi = todos.Lists.Count > 1;
            foreach (var e in ordered.Take(8))
            {
                var isClaimed = e.Item.Status == TodoStatus.Claimed;
                var prefix = isClaimed ? "[~] " : "[ ] ";
                var meta = string.Join(" · ", new[] { multi ? e.ListName : null, string.IsNullOrEmpty(e.Item.Section) ? null : e.Item.Section, e.Item.Owner }.Where(x => !string.IsNullOrEmpty(x)));
                rows.Add(Ui.Text(prefix + e.Item.Title, isClaimed ? Theme.Text : Theme.Muted, 12, wrap: false));
                if (!string.IsNullOrEmpty(meta)) rows.Add(Ui.Text("    " + meta, Theme.Muted, 11, wrap: false));
            }
            if (ordered.Count > 8) rows.Add(Ui.Text($"+{ordered.Count - 8} more", Theme.Muted, 12));
        }
        return Ui.Card(rows.ToArray());
    }

    static UIElement ProjectBlock(ProjectSummary proj, DateTimeOffset now)
    {
        var stack = new StackPanel { Margin = new Thickness(0, 4, 0, 0) };
        stack.Children.Add(Ui.Row(proj.Name, proj.LastActivity is { } la ? Fmt.Ago(la, now) : ""));
        foreach (var t in proj.Tasks)
            stack.Children.Add(Ui.Text($"{t.Agent.Title()} · {t.TaskLine}", t.IsStuck ? Theme.Warning : Theme.Muted, 12));
        return stack;
    }

    // MARK: Simple view

    public IEnumerable<UIElement> Simple(Snapshot s, DateTimeOffset now)
    {
        if (settings.ShowGrok && s.Grok != null)
            yield return Ui.Card(Ui.Header("Grok", s.GrokSource, GrokColor(s)), Ui.UsageBar(s.Grok.Weekly, s.GrokStale));
        else if (settings.ShowGrok)
            yield return Ui.Card(Ui.Header("Grok", s.GrokSource, GrokColor(s)));

        if (settings.ShowAntigravity)
        {
            var st = s.AgyStatus(now);
            var kids = new List<UIElement> { Ui.Header("Antigravity", st.Text(), Theme.For(st)), Ui.Text(RecentActivity.Line(s.Agy, now) ?? RecentActivity.None, Theme.Muted, 12, wrap: false) };
            if (s.AgyQuota?.Headline is { } h) kids.Add(Ui.UsageBar(h, s.AgyQuotaWarning != null));
            yield return Ui.Card(kids.ToArray());
        }
        if (settings.ShowClaude)
        {
            var st = s.ClaudeStatus();
            var kids = new List<UIElement> { Ui.Header("Claude Code", st.Text(), Theme.For(st)), Ui.Text(RecentActivity.Line(s.Claude, now) ?? RecentActivity.None, Theme.Muted, 12, wrap: false) };
            if (s.Claude.TodayTokens is { } t) kids.Add(Ui.Row("Tokens today", Fmt.Count(t.Total)));
            yield return Ui.Card(kids.ToArray());
        }
        var p = ProjectsOf(s, now);
        var inProgress = p.InProgress.Count();
        var line = p.Warnings.Count > 0 ? p.Warnings[0].Message : inProgress > 0 ? $"{inProgress} project{(inProgress == 1 ? "" : "s")} in progress" : "No active projects";
        var projKids = new List<UIElement>
        {
            Ui.Text(line, p.Warnings.Count > 0 ? (p.Warnings[0].Severity == WarningSeverity.Danger ? Theme.Danger : Theme.Warning) : Theme.Muted, 12, wrap: false),
        };
        if (s.Todos.ActiveCount > 0)
        {
            var todoLine = s.Todos.ClaimedCount > 0
                ? $"To-Do: {s.Todos.ClaimedCount} claimed, {s.Todos.OpenCount} open"
                : $"To-Do: {s.Todos.OpenCount} open";
            projKids.Add(Ui.Text(todoLine, s.Todos.ClaimedCount > 0 ? Theme.Accent : Theme.Muted, 12, wrap: false));
        }
        yield return Ui.Card(projKids.ToArray());
    }
}
