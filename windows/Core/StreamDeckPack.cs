using System.Reflection;

namespace AgentMonitor;

/// The Stream Deck XL pack (`streamdeck/` in the repo, embedded in this assembly).
/// Settings saves it to a folder the user picks; nothing is read or run.
public static class StreamDeckPack
{
    public const string FolderName = "AgentMonitor Stream Deck";
    const string Prefix = "streamdeck/";

    /// Files every pack holds; the self-test checks them.
    public static readonly string[] Files =
    {
        "GUIDE.md", "mac/focus.sh", "mac/claude-code.command", "mac/agy.command",
        "windows/focus.cmd", "windows/claude-code.cmd", "windows/agy.cmd",
    };

    /// Pack file names (forward slashes, without the prefix) mapped to their embedded resource names.
    static Dictionary<string, string> Resources() => Assembly.GetExecutingAssembly().GetManifestResourceNames()
        .Select(n => (Resource: n, Name: n.Replace('\\', '/')))
        .Where(r => r.Name.StartsWith(Prefix, StringComparison.Ordinal))
        .ToDictionary(r => r.Name[Prefix.Length..], r => r.Resource);

    /// Copies the pack into `parent/FolderName`, replacing files of the same name. Returns that folder.
    /// Mac scripts are made executable when this runs on a Mac or Linux.
    public static string Export(string parent)
    {
        var dest = Path.Combine(parent, FolderName);
        foreach (var (name, resource) in Resources())
        {
            var path = Path.Combine(dest, Path.Combine(name.Split('/')));
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            using (var from = Assembly.GetExecutingAssembly().GetManifestResourceStream(resource)!)
            using (var to = File.Create(path))
                from.CopyTo(to);
            if (!OperatingSystem.IsWindows() && (name.EndsWith(".sh") || name.EndsWith(".command")))
                File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute
                    | UnixFileMode.GroupRead | UnixFileMode.GroupExecute | UnixFileMode.OtherRead | UnixFileMode.OtherExecute);
        }
        return dest;
    }
}
