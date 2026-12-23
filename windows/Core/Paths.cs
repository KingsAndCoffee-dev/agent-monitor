namespace AgentMonitor;

/// Where this app looks and writes. Tests can point `Home`, `Temp` and the data folders elsewhere.
public static class Paths
{
    public static string Home { get; set; } = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
    /// On a Mac the agents write to /tmp, not the per-user temporary folder.
    public static string Temp { get; set; } = OperatingSystem.IsMacOS() ? "/tmp"
        : Path.GetTempPath().TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
    /// Roaming data: settings and the Grok usage file the user (or another tool) drops in.
    public static string Roaming { get; set; } = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
    /// Local data: the error log.
    public static string Local { get; set; } = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);

    public static string ClaudeProjects => Path.Combine(Home, ".claude", "projects");
    public static string HomeTodoFile => Path.Combine(Home, "AI-TODO.md");
    public static string AgyLog => Path.Combine(Temp, "agy.log");
    public static string AppData => Path.Combine(Roaming, "AgentMonitor");
    public static string GrokUsageFile => Path.Combine(AppData, "grok-usage.json");
    public static string GrokCacheFolder => Path.Combine(Roaming, "Grok Bot", "sand-client-persistence");
    public static string LogFolder => OperatingSystem.IsMacOS()
        ? Path.Combine(Home, "Library", "Logs", "AgentMonitor") : Path.Combine(Local, "AgentMonitor");
    /// Only a Mac has a known Antigravity daemon log.
    public static string? AgyDaemonLog => OperatingSystem.IsMacOS()
        ? Path.Combine(Home, "Library", "Logs", "antigravity-cli-daemon.log") : null;

    /// Folders besides `Temp` where sandboxed jobs save Claude results: (folder, name prefix).
    public static IEnumerable<(string Folder, string Prefix)> SandboxResultFolders()
    {
        yield return (Path.Combine(Temp, "claude"), "");
        if (!OperatingSystem.IsMacOS()) yield break;
        yield return (Path.Combine(Temp, "claude-" + getuid()), "");
        yield return (Path.GetTempPath().TrimEnd('/'), "claude-");
    }

    [System.Runtime.InteropServices.DllImport("libc")]
    static extern uint getuid();
}
