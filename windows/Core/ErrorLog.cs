using System.Globalization;

namespace AgentMonitor;

/// Small rotating error log. Callers pass short reasons only: never page content,
/// credentials, cookies or tokens.
public sealed class ErrorLog
{
    public static ErrorLog Shared { get; set; } = new(Paths.LogFolder);
    public event Action? Changed;

    readonly string file, old;
    readonly int maxBytes;
    readonly TimeSpan repeatWindow;
    readonly object gate = new();
    readonly Dictionary<string, (DateTimeOffset Written, int Skipped)> seen = new();

    public string File => file;

    public ErrorLog(string directory, int maxBytes = 1_000_000, TimeSpan? repeatWindow = null)
    {
        file = Path.Combine(directory, "errors.log");
        old = Path.Combine(directory, "errors.log.1");
        this.maxBytes = maxBytes;
        this.repeatWindow = repeatWindow ?? TimeSpan.FromMinutes(10);
    }

    public void Log(string source, string message, DateTimeOffset? at = null)
    {
        var now = at ?? DateTimeOffset.Now;
        var text = Parse.OneLine(message, 200);
        var key = source + "\0" + text;
        var suffix = "";
        lock (gate)
        {
            if (seen.TryGetValue(key, out var hit))
            {
                if (now - hit.Written < repeatWindow) { seen[key] = (hit.Written, hit.Skipped + 1); return; }
                if (hit.Skipped > 0) suffix = $" (repeated {hit.Skipped} more times)";
            }
            seen[key] = (now, 0);
            Append($"{now.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture)} [{source}] {text}{suffix}\n");
        }
        Changed?.Invoke();
    }

    /// The newest entry, ignoring the header.
    public string? LastLine()
    {
        lock (gate)
        {
            try
            {
                using var s = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                s.Seek(Math.Max(0, s.Length - 4096), SeekOrigin.Begin);
                using var r = new StreamReader(s);
                return r.ReadToEnd().Split('\n', StringSplitOptions.RemoveEmptyEntries).LastOrDefault(l => !l.StartsWith('#'));
            }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
        }
    }

    public void Clear()
    {
        lock (gate)
        {
            try { System.IO.File.Delete(file); System.IO.File.Delete(old); } catch (IOException) { }
            seen.Clear();
            CreateIfAbsent();
        }
        Changed?.Invoke();
    }

    void CreateIfAbsent()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            if (!System.IO.File.Exists(file)) System.IO.File.WriteAllText(file, "# Agent Monitor error log\n");
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    void Append(string line)
    {
        // A log that cannot be written has nowhere to report that, so give up quietly.
        try
        {
            CreateIfAbsent();
            var size = new System.IO.FileInfo(file).Length;
            if (size + line.Length > maxBytes)
            {
                System.IO.File.Delete(old);
                System.IO.File.Move(file, old);
                CreateIfAbsent();
            }
            System.IO.File.AppendAllText(file, line);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
