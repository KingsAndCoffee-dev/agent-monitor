namespace AgentMonitor;

/// Everything the window shows, as one immutable value.
public sealed record Snapshot
{
    public AgyFiles Agy { get; init; } = new();
    public ClaudeFiles Claude { get; init; } = new();
    public TodoFiles Todos { get; init; } = new();
    public CommandInfo Commands { get; init; } = new();
    public QuotaUsage? AgyQuota { get; init; }
    public DateTimeOffset? AgyQuotaAt { get; init; }
    public string? AgyQuotaWarning { get; init; }
    public bool? AgySignedIn { get; init; }
    public bool AgyAllowed { get; init; } = true;
    public GrokReading? Grok { get; init; }
    public string GrokSource { get; init; } = "No usage data yet";
    public bool GrokStale { get; init; }
    public string? GrokWarning { get; init; }
    public DateTimeOffset At { get; init; } = DateTimeOffset.Now;

    public RunStatus AgyStatus(DateTimeOffset now)
    {
        if (Agy.Running) return RunStatus.Running;
        var line = (Agy.DaemonLine ?? "").ToLowerInvariant();
        string[] signedOut = { "not signed in", "not logged in", "not authenticated", "unauthenticated" };
        if (AgySignedIn != true && signedOut.Any(line.Contains)) return RunStatus.NotSignedIn;
        if (AgySignedIn == false) return RunStatus.NotSignedIn;
        // An old result must not leave the tab in Error all day.
        if (Agy.Run is { IsError: true } run && now - run.Modified < TimeSpan.FromSeconds(120)) return RunStatus.Error;
        return Agy.Run != null || Agy.LogModified != null ? RunStatus.Idle : RunStatus.Unknown;
    }

    public RunStatus ClaudeStatus()
    {
        if (Claude.Running) return RunStatus.Running;
        if (Commands.Auth?.LoggedIn == false) return RunStatus.NotSignedIn;
        if (Claude.Runs.Count > 0) return Claude.Runs[0].IsError ? RunStatus.Error : RunStatus.Idle;
        return Commands.Auth?.LoggedIn == true || Claude.Transcripts.Count > 0 ? RunStatus.Idle : RunStatus.Unknown;
    }

    /// Error, then Not signed in, then Running, then Idle. A hidden tab does not count.
    public RunStatus Overall(AppSettings s, DateTimeOffset now)
    {
        var all = new List<RunStatus>();
        if (s.ShowAntigravity) all.Add(AgyStatus(now));
        if (s.ShowClaude) all.Add(ClaudeStatus());
        foreach (var p in new[] { RunStatus.Error, RunStatus.NotSignedIn, RunStatus.Running, RunStatus.Idle })
            if (all.Contains(p)) return p;
        return RunStatus.Unknown;
    }

    public static Snapshot Empty => new();
}

/// Reads on timers and publishes a new `Snapshot` when anything changed. Never writes.
public sealed class Monitor : IDisposable
{
    public static readonly TimeSpan UsageInterval = TimeSpan.FromSeconds(120);

    public event Action<Snapshot>? Changed;

    readonly AppSettings settings;
    readonly Reader reader = new();
    GrokUsageState grok = new();
    bool grokUsedCache;
    readonly object gate = new();
    readonly List<Timer> timers = new();
    Snapshot current = Snapshot.Empty;
    DateTimeOffset lastUsage = DateTimeOffset.MinValue;
    bool readingUsage;

    public Monitor(AppSettings settings) => this.settings = settings;

    public Snapshot Current { get { lock (gate) return current; } }

    /// Also used to apply a new interval. The status commands run at most every 30 s.
    public void Start()
    {
        foreach (var t in timers) t.Dispose();
        timers.Clear();
        var every = TimeSpan.FromSeconds(settings.RefreshSeconds);
        timers.Add(new Timer(_ => Guard(RefreshFiles), null, TimeSpan.Zero, every));
        timers.Add(new Timer(_ => Guard(RefreshCommands), null, TimeSpan.Zero, TimeSpan.FromSeconds(Math.Max(settings.RefreshSeconds, 30))));
    }

    /// A refresh that throws must never take the app down.
    static void Guard(Action work)
    {
        try { work(); }
        catch (Exception e) when (e is not OutOfMemoryException) { ErrorLog.Shared.Log("refresh", e.GetType().Name); }
    }

    void Update(Func<Snapshot, Snapshot> change)
    {
        Snapshot next;
        lock (gate)
        {
            next = change(current);
            if (next == current) return;
            current = next;
        }
        Changed?.Invoke(next);
    }

    void RefreshFiles()
    {
        var now = DateTimeOffset.Now;
        var agy = settings.AllowAntigravity ? reader.ReadAgy(now) : new AgyFiles();
        var claude = settings.AllowClaude ? reader.ReadClaude(now) : new ClaudeFiles();
        var todos = settings.AllowToolkit ? reader.ReadTodos() : new TodoFiles();
        Update(s => s with { Agy = agy, Claude = claude, Todos = todos, At = now });
        if (!settings.AllowGrok) ForgetGrok(); else if (settings.ShowGrok) ReadGrok(now);
        Update(s => s with { AgyAllowed = settings.AllowAntigravity });
        if (!settings.AllowAntigravity) Update(s => s with { AgyQuota = null, AgyQuotaAt = null, AgyQuotaWarning = null, AgySignedIn = null });
        else if (settings.ShowAntigravity) ReadUsageIfDue(now);
    }

    void RefreshCommands()
    {
        var info = reader.ReadCommands(settings.AllowAntigravity, settings.AllowClaude);
        Update(s => s with { Commands = info });
    }

    /// Settings opening reads Grok and usage even when their tabs are hidden.
    public void RefreshNow() => Task.Run(() => Guard(() =>
    {
        var now = DateTimeOffset.Now;
        if (settings.AllowGrok) ReadGrok(now);
        if (settings.AllowAntigravity) ReadUsageIfDue(now, force: true);
        RefreshCommands();
    }));

    void ReadGrok(DateTimeOffset now)
    {
        var file = ReadGrokFile();
        // Switching the cache off also removes the figures it gave.
        if (grokUsedCache && !settings.ReadGrokBotCache) grok = new GrokUsageState();
        grokUsedCache = settings.ReadGrokBotCache;
        var cache = settings.ReadGrokBotCache ? ReadGrokCache(now) : null;
        grok.Apply(file, cache, now);
        if (grok.Reading is { } r && !grok.IsStale(now)) UsageLog.Shared.Record("grok", [r.Weekly], r.Updated);
        Update(s => s with
        {
            Grok = grok.Reading, GrokSource = grok.SourceText(now), GrokStale = grok.IsStale(now), GrokWarning = grok.Warning,
        });
    }

    void ForgetGrok()
    {
        grok = new GrokUsageState();
        Update(s => s with { Grok = null, GrokSource = "Permission not given", GrokStale = false, GrokWarning = null });
    }

    static GrokFileResult ReadGrokFile()
    {
        try
        {
            var data = File.ReadAllBytes(Paths.GrokUsageFile);
            return GrokUsage.ParseFile(data) is { } r ? new GrokFileResult.Reading(r) : new GrokFileResult.Failed("it could not be parsed");
        }
        catch (Exception e) when (e is FileNotFoundException or DirectoryNotFoundException) { return new GrokFileResult.Missing(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return new GrokFileResult.Failed("it could not be read"); }
    }

    /// The most recently read usable blob. Every failure is silent: this source is a bonus.
    static GrokReading? ReadGrokCache(DateTimeOffset now)
    {
        GrokReading? best = null;
        foreach (var name in Files.Names(Paths.GrokCacheFolder))
        {
            if (!GrokUsage.IsCacheBlob(name) || Files.Info(Path.Combine(Paths.GrokCacheFolder, name)) is not { } f) continue;
            if (Files.Whole(f) is not { } data || GrokUsage.ParseCache(data, f.Modified, now) is not { } r) continue;
            if (best == null || r.Updated > best.Updated) best = r;
        }
        return best;
    }

    void ReadUsageIfDue(DateTimeOffset now, bool force = false)
    {
        lock (gate)
        {
            if (readingUsage || (!force && now - lastUsage < UsageInterval)) return;
            readingUsage = true;
        }
        try
        {
            lastUsage = now;
            var result = Command.AgyUsage.Run() switch
            {
                Outcome.Output o => AgyUsage.Parse(o.Data, o.Errors, o.Exit),
                Outcome.NotFound => new UsageResult.Failed("agy was not found"),
                Outcome.TimedOut => new UsageResult.Failed("the command timed out"),
                _ => new UsageResult.Failed("the command could not be started"),
            };
            Update(s => result switch
            {
                UsageResult.Usage u => s with { AgyQuota = u.Quota, AgyQuotaAt = now, AgyQuotaWarning = null, AgySignedIn = true },
                UsageResult.NotSignedIn => s with { AgyQuotaWarning = null, AgySignedIn = false, AgyQuota = null },
                UsageResult.Failed f => s with { AgyQuotaWarning = f.Reason },   // keeps the last values, now stale
                _ => s,
            });
            if (result is UsageResult.Usage read) UsageLog.Shared.Record("antigravity", read.Quota.Limits, now);
            if (result is UsageResult.Failed failed) ErrorLog.Shared.Log("usage", "agy usage: " + failed.Reason);
        }
        finally { lock (gate) readingUsage = false; }
    }

    public void Dispose()
    {
        foreach (var t in timers) t.Dispose();
        timers.Clear();
    }
}
