namespace AgentMonitor;

public enum RunStatus { Running, Idle, Error, NotSignedIn, Unknown }

public static class RunStatusText
{
    public static string Text(this RunStatus s) => s switch
    {
        RunStatus.Running => "Running", RunStatus.Idle => "Idle", RunStatus.Error => "Error",
        RunStatus.NotSignedIn => "Not signed in", _ => "Unknown",
    };
}

public enum Provider { Claude, Antigravity }

public static class ProviderText
{
    public static string Title(this Provider p) => p == Provider.Claude ? "Claude" : "Antigravity";
    public static string Key(this Provider p) => p == Provider.Claude ? "claude" : "antigravity";
}

public readonly record struct Tokens(long Input = 0, long Output = 0, long CacheRead = 0, long CacheWrite = 0)
{
    public long Total => Input + Output + CacheRead + CacheWrite;
    public static Tokens operator +(Tokens a, Tokens b) =>
        new(a.Input + b.Input, a.Output + b.Output, a.CacheRead + b.CacheRead, a.CacheWrite + b.CacheWrite);
}

public sealed record AgyRun
{
    public string? Id { get; init; }
    public string? Status { get; init; }
    public string? FinishedReason { get; init; }
    public double? Duration { get; init; }
    public int? Turns { get; init; }
    public long? TotalTokens { get; init; }
    public string? Note { get; init; }
    public bool IsError { get; init; }
    public DateTimeOffset Modified { get; init; }
    public string? ProjectKey { get; init; }
    public string? ProjectName { get; init; }
}

public sealed record AgyLog
{
    public DateTimeOffset? RunStart { get; init; }
    public DateTimeOffset? LastActivity { get; init; }
    public DateTimeOffset? LastProgress { get; init; }
    public bool Ended { get; init; }
    public string? Model { get; init; }
    public string? ProjectKey { get; init; }
    public string? ProjectName { get; init; }
    public string? CurrentAction { get; init; }
    public string? RepeatingAction { get; init; }
    public string? InstallTool { get; init; }
    public DateTimeOffset? InstallAt { get; init; }
    public bool Installing { get; init; }
}

public sealed record ClaudeRun
{
    public string? Id { get; init; }
    public double? Cost { get; init; }
    public double? Duration { get; init; }
    public int? Turns { get; init; }
    public string Status { get; init; } = "";
    public bool IsError { get; init; }
    public Tokens? Tokens { get; init; }
    public IReadOnlyList<string> Models { get; init; } = Array.Empty<string>();
    public int Denials { get; init; }
    public DateTimeOffset Modified { get; init; }
    public string? ProjectKey { get; init; }
    public string? ProjectName { get; init; }
}

public sealed record Transcript
{
    public string Id { get; init; } = "";
    public DateTimeOffset Modified { get; init; } = DateTimeOffset.MinValue;
    public DateTimeOffset? Started { get; init; }
    public DateTimeOffset? LastActivity { get; init; }
    public DateTimeOffset? LastProgress { get; init; }
    public string? Model { get; init; }
    public Tokens? Tokens { get; init; }
    public Tokens? TodayTokens { get; init; }
    public string? ProjectKey { get; init; }
    public string? ProjectName { get; init; }
    public bool PendingToolUse { get; init; }
    public string? CurrentAction { get; init; }
    public string? RepeatingAction { get; init; }
    public string? InstallTool { get; init; }
    public DateTimeOffset? InstallAt { get; init; }
    public bool Installing { get; init; }
    public bool TurnEnded { get; init; }
}

public sealed record AuthStatus(bool? LoggedIn, string? AuthMethod, string? SubscriptionType)
{
    public string Text
    {
        get
        {
            if (LoggedIn is null) return Parse.NotAvailable;
            if (LoggedIn == false) return "Not signed in";
            var s = "Signed in";
            if (!string.IsNullOrEmpty(SubscriptionType)) s += " - " + Parse.OneLine(SubscriptionType, 20);
            if (!string.IsNullOrEmpty(AuthMethod)) s += " (" + Parse.OneLine(AuthMethod, 24) + ")";
            return s;
        }
    }
}

public sealed record AgyFiles
{
    public AgyRun? Run { get; init; }
    public AgyLog Log { get; init; } = new();
    public DateTimeOffset? LogModified { get; init; }
    public string? DaemonLine { get; init; }
    public bool Running { get; init; }
    public double? RunningFor { get; init; }
}

public sealed record ClaudeFiles
{
    public IReadOnlyList<ClaudeRun> Runs { get; init; } = Array.Empty<ClaudeRun>();
    public double? TodayCost { get; init; }
    public IReadOnlyList<Transcript> Transcripts { get; init; } = Array.Empty<Transcript>();
    public Tokens? TodayTokens { get; init; }
    public int TodaySessions { get; init; }
    public bool Running { get; init; }

    /// Show whichever source is newer; a live session always wins.
    public bool UseSession
    {
        get
        {
            if (Transcripts.Count == 0) return false;
            if (Running || Runs.Count == 0) return true;
            return Transcripts[0].Modified > Runs[0].Modified;
        }
    }
}

public enum TodoStatus { Claimed, Open, Done }

public sealed record TodoItem(string Id, string Section, TodoStatus Status, string Title, string? Owner);

public sealed record TodoList(string Id, string Name, string? ProjectKey, DateTimeOffset Modified, IReadOnlyList<TodoItem> Items, int DoneCount)
{
    public int ClaimedCount => Items.Count(i => i.Status == TodoStatus.Claimed);
    public int OpenCount => Items.Count(i => i.Status == TodoStatus.Open);
}

public sealed record TodoFiles
{
    public IReadOnlyList<TodoList> Lists { get; init; } = Array.Empty<TodoList>();
    public int ClaimedCount => Lists.Sum(l => l.ClaimedCount);
    public int OpenCount => Lists.Sum(l => l.OpenCount);
    public int ActiveCount => ClaimedCount + OpenCount;
    public bool IsEmpty => Lists.Count == 0;
}

public sealed record CommandInfo
{
    public string DaemonState { get; init; } = "Checking…";
    public AuthStatus? Auth { get; init; }
    public string AuthText { get; init; } = "Checking…";
}
