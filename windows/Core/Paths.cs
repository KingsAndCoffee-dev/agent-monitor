namespace AgentMonitor;

/// Where this app looks and writes. Tests can point `Home`, `Temp` and the data folders elsewhere.
public static class Paths
{
    public static string Home { get; set; } = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
    public static string Temp { get; set; } = Path.GetTempPath().TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
    /// Roaming data: settings and the Grok usage file the user (or another tool) drops in.
    public static string Roaming { get; set; } = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
    /// Local data: the error log.
    public static string Local { get; set; } = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);

    public static string ClaudeProjects => Path.Combine(Home, ".claude", "projects");
    public static string AgyLog => Path.Combine(Temp, "agy.log");
    public static string AppData => Path.Combine(Roaming, "AgentMonitor");
    public static string GrokUsageFile => Path.Combine(AppData, "grok-usage.json");
    public static string GrokCacheFolder => Path.Combine(Roaming, "Grok Bot", "sand-client-persistence");
    public static string LogFolder => Path.Combine(Local, "AgentMonitor");
}
