namespace AgentMonitor;

/// One AI this app may read, only after the user allows it. The list is curated from
/// providers/CONTEXT.md; nothing else is opened.
public sealed record AiSource(string Id, string Name, string Reads, string Folder);

public static class Consent
{
    /// Raise this when what is read changes, so the user is asked again.
    public const int Version = 1;

    public static readonly AiSource[] Sources =
    {
        new("claude", "Claude Code", "Session files in .claude/projects, saved results in the temporary folder, and `claude auth status`.", ".claude"),
        new("antigravity", "Antigravity", "agy result and log files, and `agy usage` and `agy remote-control status`.", ".gemini"),
        new("grok", "Grok", "A grok-usage.json file in Agent Monitor's data folder.", ""),
    };

    /// Whether the tool seems to be installed. Looks only for the folder or command; opens nothing.
    public static bool Found(AiSource s) => s.Id switch
    {
        "claude" => Directory.Exists(Path.Combine(Paths.Home, s.Folder)) || Commands.Find("claude") != null,
        "antigravity" => Commands.Find("agy") != null,
        _ => File.Exists(Paths.GrokUsageFile) || Directory.Exists(Paths.GrokCacheFolder),
    };
}
