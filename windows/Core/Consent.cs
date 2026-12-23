namespace AgentMonitor;

/// One AI this app may read, only after the user allows it. The list is curated from
/// providers/CONTEXT.md; nothing else is opened.
public sealed record AiSource(string Id, string Name, string Reads, string Folder);

public static class Consent
{
    /// Raise this when what is read changes, so the user is asked again.
    public const int Version = 2;

    public static readonly AiSource[] Sources =
    {
        new("claude", "Claude Code", "Session files in .claude/projects, saved results in the temporary folder, and `claude auth status`.", ".claude"),
        new("antigravity", "Antigravity", "agy result and log files, and `agy usage` and `agy remote-control status`.", ".gemini"),
        new("grok", "Grok", "A grok-usage.json file in Agent Monitor's data folder.", ""),
        new("toolkit", "Project Toolkit", "Optional: AI-TODO.md in your home folder and AI-TODO.md or TODO.md in projects using Project Toolkit.", ""),
    };

    /// Whether the tool seems to be installed. Looks only for the folder or command; opens nothing.
    public static bool Found(AiSource s) => s.Id switch
    {
        "claude" => Directory.Exists(Path.Combine(Paths.Home, s.Folder)) || Commands.Find("claude") != null,
        "antigravity" => Commands.Find("agy") != null,
        "toolkit" => File.Exists(Paths.HomeTodoFile),
        _ => File.Exists(Paths.GrokUsageFile) || Directory.Exists(Paths.GrokCacheFolder),
    };
}
