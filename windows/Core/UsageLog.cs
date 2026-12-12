namespace AgentMonitor;

/// <summary>A tiny local log of account usage, so an AI can read it instead of spending usage asking.
/// A line is added only when a figure changes; the file keeps the newest 200 lines.</summary>
public sealed class UsageLog(string directory)
{
    public static UsageLog Shared { get; set; } = new(Paths.LogFolder);
    const int Keep = 200;
    public string File { get; } = Path.Combine(directory, "usage.log");

    public void Record(string provider, IReadOnlyList<UsageLimit> limits, DateTimeOffset time)
    {
        try
        {
            var lines = System.IO.File.Exists(File) ? System.IO.File.ReadAllLines(File).ToList() : new List<string>();
            var changed = false;
            foreach (var limit in limits)
            {
                var key = string.Join(" | ", new[] { provider, limit.Group, limit.Name }.Where(s => s is not null));
                var used = Math.Clamp(limit.IsRemaining ? 100 - limit.Percent : limit.Percent, 0, 100);
                var value = $"{Math.Round(used, MidpointRounding.AwayFromZero)}% used";
                if (limit.Reset is { } reset) value += $", resets {reset.UtcDateTime:yyyy-MM-ddTHH:mm:ssZ}";
                if (lines.LastOrDefault(l => l.Contains($"\t{key}\t"))?.EndsWith("\t" + value) == true) continue;
                lines.Add($"{time.UtcDateTime:yyyy-MM-ddTHH:mm:ssZ}\t{key}\t{value}");
                changed = true;
            }
            if (!changed) return;
            Directory.CreateDirectory(directory);
            System.IO.File.WriteAllLines(File, lines.TakeLast(Keep));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { ErrorLog.Shared.Log("usage-log", e.GetType().Name); }
    }
}
