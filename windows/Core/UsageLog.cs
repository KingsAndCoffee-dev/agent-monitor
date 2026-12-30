using System.Text.Json;

namespace AgentMonitor;

/// <summary>A tiny local log of account usage, so an AI can read it instead of spending usage asking.
/// A line is added only when a figure changes; the file keeps the newest 200 lines.
/// Also appends structured daily JSONL to events-YYYY-MM-DD.jsonl for automated audits.</summary>
public sealed class UsageLog(string directory)
{
    public static UsageLog Shared { get; set; } = new(Paths.LogFolder);
    const int Keep = 200;
    public string File { get; } = Path.Combine(directory, "usage.log");
    public string EventsFile(DateTimeOffset time) => Path.Combine(directory, $"events-{time.UtcDateTime:yyyy-MM-dd}.jsonl");

    public void Record(string provider, IReadOnlyList<UsageLimit> limits, DateTimeOffset time)
    {
        try
        {
            var lines = System.IO.File.Exists(File) ? System.IO.File.ReadAllLines(File).ToList() : new List<string>();
            var jsonl = new List<string>();
            var changed = false;
            foreach (var limit in limits)
            {
                var key = string.Join(" | ", new[] { provider, limit.Group, limit.Name }.Where(s => s is not null));
                var used = Math.Clamp(limit.IsRemaining ? 100 - limit.Percent : limit.Percent, 0, 100);
                var usedPct = (int)Math.Round(used, MidpointRounding.AwayFromZero);
                var value = $"{usedPct}% used";
                string? resetStr = limit.Reset is { } reset ? $"{reset.UtcDateTime:yyyy-MM-ddTHH:mm:ssZ}" : null;
                if (resetStr is not null) value += $", resets {resetStr}";
                if (lines.LastOrDefault(l => l.Contains($"\t{key}\t"))?.EndsWith("\t" + value) == true) continue;
                lines.Add($"{time.UtcDateTime:yyyy-MM-ddTHH:mm:ssZ}\t{key}\t{value}");
                var obj = new Dictionary<string, object?> {
                    ["ts"] = $"{time.UtcDateTime:yyyy-MM-ddTHH:mm:ssZ}",
                    ["kind"] = "usage",
                    ["provider"] = provider,
                    ["name"] = limit.Name,
                    ["used_pct"] = usedPct,
                };
                if (limit.Group is not null) obj["group"] = limit.Group;
                if (resetStr is not null) obj["reset"] = resetStr;
                jsonl.Add(JsonSerializer.Serialize(obj));
                changed = true;
            }
            if (!changed) return;
            Directory.CreateDirectory(directory);
            System.IO.File.WriteAllLines(File, lines.TakeLast(Keep));
            if (jsonl.Count > 0) System.IO.File.AppendAllLines(EventsFile(time), jsonl);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { ErrorLog.Shared.Log("usage-log", e.GetType().Name); }
    }
}
