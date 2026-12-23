using System.Text.Json;
using System.Text.Json.Serialization;

namespace AgentMonitor;

/// General settings, kept in %APPDATA%\AgentMonitor\settings.json and applied live.
public sealed class AppSettings
{
    public static readonly int[] Intervals = { 5, 10, 30, 60 };

    public event Action? Changed;

    int refreshSeconds = 5;
    bool showAntigravity = true, showClaude = true, showGrok = true, pinned = true, simpleView, readGrokBotCache;
    bool allowClaude, allowAntigravity, allowGrok, allowToolkit;
    int consentVersion;

    public int RefreshSeconds { get => refreshSeconds; set => Set(ref refreshSeconds, Intervals.Contains(value) ? value : 5); }
    public bool ShowAntigravity { get => showAntigravity; set => Set(ref showAntigravity, value || !showClaude); }
    public bool ShowClaude { get => showClaude; set => Set(ref showClaude, value || !showAntigravity); }
    /// Grok is not an agent, so it can be hidden even when it is the last usage tab.
    public bool ShowGrok { get => showGrok; set => Set(ref showGrok, value); }
    /// Grok Bot's cache is an unofficial source, so reading it is opt-in.
    public bool ReadGrokBotCache { get => readGrokBotCache; set => Set(ref readGrokBotCache, value); }
    /// Turns it on without saving, for a single run of the web server.
    public void UseGrokBotCacheForThisRun() => readGrokBotCache = true;
    /// Nothing of a tool is read or run until it is allowed.
    public bool AllowClaude => allowClaude && !NeedsConsent;
    public bool AllowAntigravity => allowAntigravity && !NeedsConsent;
    public bool AllowGrok => allowGrok && !NeedsConsent;
    public bool AllowToolkit => allowToolkit && !NeedsConsent;
    public bool NeedsConsent => consentVersion < Consent.Version;

    /// Records the user's answer.
    public void Allow(bool claude, bool antigravity, bool grok, bool toolkit = false)
    {
        allowClaude = claude; allowAntigravity = antigravity; allowGrok = grok; allowToolkit = toolkit;
        consentVersion = Consent.Version;
        Save();
        Changed?.Invoke();
    }

    /// Always on top.
    public bool Pinned { get => pinned; set => Set(ref pinned, value); }
    /// Compact panel: status, usage bar and reset time only.
    public bool SimpleView { get => simpleView; set => Set(ref simpleView, value); }

    /// Panel position and detailed size, so the window comes back where it was.
    public double? Left { get; set; }
    public double? Top { get; set; }
    public double? Width { get; set; }
    public double? Height { get; set; }

    void Set<T>(ref T field, T value)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        Save();
        Changed?.Invoke();
    }

    sealed record Stored(int RefreshSeconds = 5, bool ShowAntigravity = true, bool ShowClaude = true, bool ShowGrok = true,
        bool Pinned = true, bool SimpleView = false, double? Left = null, double? Top = null, double? Width = null, double? Height = null,
        bool ReadGrokBotCache = false,
        bool AllowClaude = false, bool AllowAntigravity = false, bool AllowGrok = false, int ConsentVersion = 0, bool AllowToolkit = false);

    static string FilePath => Path.Combine(Paths.AppData, "settings.json");

    public static AppSettings Load()
    {
        var s = new AppSettings();
        try
        {
            if (JsonSerializer.Deserialize<Stored>(File.ReadAllText(FilePath)) is { } v)
            {
                s.refreshSeconds = Intervals.Contains(v.RefreshSeconds) ? v.RefreshSeconds : 5;
                s.showAntigravity = v.ShowAntigravity || !v.ShowClaude;
                s.showClaude = v.ShowClaude || !v.ShowAntigravity;
                s.showGrok = v.ShowGrok; s.readGrokBotCache = v.ReadGrokBotCache;
                s.allowClaude = v.AllowClaude; s.allowAntigravity = v.AllowAntigravity; s.allowGrok = v.AllowGrok; s.allowToolkit = v.AllowToolkit; s.consentVersion = v.ConsentVersion; s.pinned = v.Pinned; s.simpleView = v.SimpleView;
                s.Left = v.Left; s.Top = v.Top; s.Width = v.Width; s.Height = v.Height;
            }
        }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { }
        return s;
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Paths.AppData);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(new Stored(refreshSeconds, showAntigravity, showClaude, showGrok,
                pinned, simpleView, Left, Top, Width, Height, readGrokBotCache,
                allowClaude, allowAntigravity, allowGrok, consentVersion, allowToolkit)));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            ErrorLog.Shared.Log("settings", "could not save settings.json");
        }
    }
}
