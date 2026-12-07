using System.Text;
using System.Text.Json;

namespace AgentMonitor;

public sealed record UsageLimit(string? Group, string Name, double Percent, bool IsRemaining, DateTimeOffset? Reset)
{
    public string PercentText
    {
        get
        {
            var p = Math.Round(Percent * 10) / 10;
            var n = p == Math.Round(p) ? ((long)p).ToString() : p.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture);
            return $"{n}% {(IsRemaining ? "remaining" : "used")}";
        }
    }
    public double UsedFraction => Math.Clamp((IsRemaining ? 100 - Percent : Percent) / 100, 0, 1);
}

public sealed record QuotaUsage(IReadOnlyList<UsageLimit> Limits)
{
    /// The one limit Simple view shows: a used-up one if any, else the fullest 5h limit, else the fullest.
    public UsageLimit? Headline
    {
        get
        {
            static UsageLimit? Fullest(IEnumerable<UsageLimit> l) => l.OrderByDescending(x => x.UsedFraction).FirstOrDefault();
            return Fullest(Limits.Where(l => l.UsedFraction >= 1))
                ?? Fullest(Limits.Where(l => l.Name == "5h limit"))
                ?? Fullest(Limits);
        }
    }
}

public abstract record UsageResult
{
    public sealed record Usage(QuotaUsage Quota) : UsageResult;
    public sealed record NotSignedIn : UsageResult;
    public sealed record Failed(string Reason) : UsageResult;   // a fixed short reason, never command output
}

/// Takes only `status` and `command.data.groups` from the JSON object in the output.
public static class AgyUsage
{
    static readonly string[] SignedOut =
    {
        "not signed in", "not logged in", "not authenticated", "unauthenticated", "authentication required",
        "login required", "sign-in required", "please sign in", "please log in", "please login", "invalid_grant",
    };

    public static UsageResult Parse(byte[] output, byte[]? errors = null, int exit = 0)
    {
        var doc = Wrapper(output);
        using var _ = doc;
        var o = doc?.RootElement;
        string? status = o is { } oo && oo.TryGetProperty("status", out var s) && s.ValueKind == JsonValueKind.String ? s.GetString()?.ToUpperInvariant() : null;
        if (status == "SUCCESS")
        {
            var limits = new List<UsageLimit>();
            if (o!.Value.TryGetProperty("command", out var cmd) && cmd.ValueKind == JsonValueKind.Object
                && cmd.TryGetProperty("data", out var data) && data.ValueKind == JsonValueKind.Object
                && data.TryGetProperty("groups", out var groups))
                limits = Limits(groups);
            return limits.Count == 0 ? new UsageResult.Failed("no quota data in the output") : new UsageResult.Usage(new QuotaUsage(limits));
        }

        var text = Encoding.UTF8.GetString(errors ?? Array.Empty<byte>());
        if (o is { } obj)
        {
            if (obj.TryGetProperty("error", out var e)) text += " " + e.ToString();
        }
        else text += " " + Encoding.UTF8.GetString(output);
        var lower = text.ToLowerInvariant();
        if (SignedOut.Any(lower.Contains)) return new UsageResult.NotSignedIn();
        return status != null
            ? new UsageResult.Failed($"the command reported failure (exit {exit})")
            : new UsageResult.Failed($"output could not be parsed (exit {exit})");
    }

    /// The whole output, or else the first `{…}` in it that is JSON with a `status`.
    static JsonDocument? Wrapper(byte[] output)
    {
        try { return JsonDocument.Parse(output); } catch (JsonException) { }
        var count = 0;
        for (var start = 0; start < output.Length && count < 200; start++)
        {
            if (output[start] != (byte)'{') continue;
            count++;
            if (ClosingBrace(output, start) is not { } end) continue;
            try
            {
                var d = JsonDocument.Parse(output.AsMemory(start, end - start + 1));
                if (d.RootElement.ValueKind == JsonValueKind.Object && d.RootElement.TryGetProperty("status", out var st)
                    && st.ValueKind == JsonValueKind.String) return d;
                d.Dispose();
            }
            catch (JsonException) { }
        }
        return null;
    }

    /// Braces inside JSON strings do not count.
    public static int? ClosingBrace(byte[] bytes, int start)
    {
        int depth = 0; bool inString = false, escaped = false;
        for (var i = start; i < bytes.Length; i++)
        {
            var c = bytes[i];
            if (inString)
            {
                if (escaped) escaped = false;
                else if (c == (byte)'\\') escaped = true;
                else if (c == (byte)'"') inString = false;
            }
            else if (c == (byte)'"') inString = true;
            else if (c == (byte)'{') depth++;
            else if (c == (byte)'}') { depth--; if (depth == 0) return i; }
        }
        return null;
    }

    static List<UsageLimit> Limits(JsonElement groups)
    {
        var list = new List<UsageLimit>();
        if (groups.ValueKind != JsonValueKind.Array) return list;
        foreach (var g in groups.EnumerateArray())
        {
            if (g.ValueKind != JsonValueKind.Object) continue;
            var groupName = g.TryGetProperty("name", out var gn) && gn.ValueKind == JsonValueKind.String ? Parse_.OneLine(gn.GetString()!, 40) : null;
            if (!g.TryGetProperty("buckets", out var buckets) || buckets.ValueKind != JsonValueKind.Array) continue;
            foreach (var b in buckets.EnumerateArray())
            {
                // A bucket without a usable fraction is left out, not shown as zero.
                if (Parse_.Num(b, "remaining_fraction") is not { } f || f < 0 || f > 1 || BucketName(b) is not { } name) continue;
                var reset = b.TryGetProperty("reset_time", out var rt) && rt.ValueKind == JsonValueKind.String
                    ? Parse_.IsoDate(rt.GetString()) : null;
                if (reset is { } r && r.ToUnixTimeSeconds() <= 0) reset = null;   // the epoch means "no reset time"
                list.Add(new UsageLimit(groupName, name, f * 100, true, reset));
            }
        }
        return list;
    }

    /// The reported names end in "Remaining", which the percentage already says.
    static string? BucketName(JsonElement b)
    {
        var window = b.TryGetProperty("window", out var w) && w.ValueKind == JsonValueKind.String ? w.GetString() : null;
        if (window == "weekly") return "Weekly limit";
        if (window == "5h") return "5h limit";
        if (!b.TryGetProperty("name", out var n) || n.ValueKind != JsonValueKind.String || string.IsNullOrEmpty(n.GetString())) return null;
        return Parse_.OneLine(n.GetString()!.Replace(" Remaining", ""), 40);
    }
}

// Short alias so this file reads like the parsers file without exposing extra public API.
static class Parse_
{
    public static string OneLine(string s, int max) => AgentMonitor.Parse.OneLine(s, max);
    public static double? Num(JsonElement o, string n) => AgentMonitor.Parse.Num(o, n);
    public static DateTimeOffset? IsoDate(string? s) => AgentMonitor.Parse.IsoDate(s);
}

// MARK: Grok

public sealed record GrokBot(string Name, double SharePercent);

public enum GrokSource { File, Cache }

public sealed record GrokReading
{
    public GrokSource Source { get; init; }
    public string? Plan { get; init; }
    public double PercentUsed { get; init; }
    public DateTimeOffset? Reset { get; init; }
    public double? CreditsUsd { get; init; }
    public DateTimeOffset Updated { get; init; }
    public DateTimeOffset StaleAfter { get; init; }
    public IReadOnlyList<GrokBot> Bots { get; init; } = Array.Empty<GrokBot>();
    public bool SharedWithOtherApps { get; init; }

    public UsageLimit Weekly => new(null, "Weekly limit", PercentUsed, false, Reset);
}

public abstract record GrokFileResult
{
    public sealed record Missing : GrokFileResult;
    public sealed record Reading(GrokReading Value) : GrokFileResult;
    public sealed record Failed(string Reason) : GrokFileResult;
}

/// Picks between the two sources and keeps the last good values.
public sealed class GrokUsageState
{
    public GrokReading? Reading { get; private set; }
    public string? Warning { get; private set; }
    bool kept;
    GrokReading? lastFile;

    public void Apply(GrokFileResult file, GrokReading? cache, DateTimeOffset now)
    {
        Warning = null;
        switch (file)
        {
            case GrokFileResult.Missing: lastFile = null; break;
            case GrokFileResult.Reading r: lastFile = r.Value; break;
            case GrokFileResult.Failed f: Warning = "usage file read failed: " + f.Reason; break;
        }
        var next = Choose(lastFile, cache, Warning != null, now);
        kept = next == null && Reading != null;
        if (next != null) Reading = next;
    }

    public bool IsStale(DateTimeOffset now) =>
        Reading is { } r && (kept || now >= r.StaleAfter || (r.Source == GrokSource.File && Warning != null));

    public string SourceText(DateTimeOffset now)
    {
        if (Reading is not { } r) return Warning == null ? "No usage data yet" : "No usage data";
        var source = r.Source == GrokSource.File ? "Usage file" : "Grok Bot cache";
        return IsStale(now) ? source + ", stale" : source;
    }

    /// The fresher source wins; the cache has no bots or sharing flag, so those still come from a current file.
    public static GrokReading? Choose(GrokReading? file, GrokReading? cache, bool fileFailed, DateTimeOffset now)
    {
        if (cache is null) return file;
        if (file is null) return cache;
        if (cache.Updated <= file.Updated) return file;
        if (!fileFailed && now < file.StaleAfter)
            return cache with { Bots = file.Bots, SharedWithOtherApps = file.SharedWithOtherApps };
        return cache;
    }
}

public static class GrokUsage
{
    public static readonly TimeSpan StaleAge = TimeSpan.FromHours(12);
    const string CacheSuffix = ".weekly-usage.cache";

    static JsonDocument? TryParse(byte[] d) { try { return JsonDocument.Parse(d); } catch (JsonException) { return null; } }

    static string? Text(JsonElement o, string name) =>
        o.ValueKind == JsonValueKind.Object && o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String
        && v.GetString() is { Length: > 0 } s ? Parse.OneLine(s, 40) : null;

    /// `grok-usage.json`. Null without a `fetchedAt` and a `percentUsed`.
    public static GrokReading? ParseFile(byte[] data)
    {
        using var doc = TryParse(data);
        if (doc is null || doc.RootElement.ValueKind != JsonValueKind.Object) return null;
        var o = doc.RootElement;
        var fetched = o.TryGetProperty("fetchedAt", out var f) && f.ValueKind == JsonValueKind.String ? Parse.IsoDate(f.GetString()) : null;
        if (fetched is not { } at || Parse.Num(o, "percentUsed") is not { } percent || percent < 0) return null;
        var bots = new List<GrokBot>();
        if (o.TryGetProperty("bots", out var arr) && arr.ValueKind == JsonValueKind.Array)
            foreach (var b in arr.EnumerateArray())
                if (Text(b, "name") is { } name && Parse.Num(b, "sharePercent") is { } share && share is >= 0 and <= 100)
                    bots.Add(new GrokBot(name, share));
        var reset = o.TryGetProperty("resetAt", out var ra) && ra.ValueKind == JsonValueKind.String ? Parse.IsoDate(ra.GetString()) : null;
        return new GrokReading
        {
            Source = GrokSource.File, Plan = Text(o, "plan"), PercentUsed = percent, Reset = reset,
            CreditsUsd = Parse.Num(o, "creditsLeftUsd"), Updated = at, StaleAfter = at + StaleAge, Bots = bots,
            SharedWithOtherApps = o.TryGetProperty("sharedWithOtherApps", out var sh) && sh.ValueKind == JsonValueKind.True,
        };
    }

    /// Grok Bot's unofficial weekly-usage cache. Null if expired or unusable; `modified` stands in for a missing `readAtMs`.
    public static GrokReading? ParseCache(byte[] data, DateTimeOffset? modified, DateTimeOffset now)
    {
        using var doc = Root(data);
        if (doc is null) return null;
        var root = doc.RootElement;
        if (Find("percentUsed", root) is not { } usage || Parse.Num(usage, "percentUsed") is not { } percent || percent < 0) return null;
        var updated = Ms(Find("readAtMs", root) is { } ra ? Parse.Num(ra, "readAtMs") : null) ?? modified;
        if (updated is not { } upd) return null;
        var expires = Ms(Find("expiresAtMs", root) is { } ea ? Parse.Num(ea, "expiresAtMs") : null);
        if (expires is { } x && x <= now) return null;
        return new GrokReading
        {
            Source = GrokSource.Cache, Plan = Text(usage, "unifiedPlanName") ?? Text(usage, "grokPlanLabel"),
            PercentUsed = percent, Reset = Ms(Parse.Num(usage, "nextResetMs")),
            CreditsUsd = Parse.Num(usage, "prepaidBalanceCents") / 100, Updated = upd, StaleAfter = expires ?? upd + StaleAge,
        };
    }

    /// Whether a file in Grok Bot's cache folder is a weekly-usage blob; its stem is the base32 of the cache key.
    public static bool IsCacheBlob(string filename)
    {
        if (!filename.EndsWith(".blob", StringComparison.OrdinalIgnoreCase) || filename.Contains("secret", StringComparison.OrdinalIgnoreCase)) return false;
        if (Base32(Path.GetFileNameWithoutExtension(filename)) is not { } bytes) return false;
        string key;
        try { key = new UTF8Encoding(false, true).GetString(bytes); } catch (ArgumentException) { return false; }
        return key.EndsWith(CacheSuffix, StringComparison.Ordinal) && !key.Contains("secret", StringComparison.OrdinalIgnoreCase);
    }

    /// RFC 4648 base32, in either case, with or without padding.
    public static byte[]? Base32(string s)
    {
        const string alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
        var digits = s.ToUpperInvariant().TrimEnd('=');
        var output = new List<byte>();
        int buffer = 0, bits = 0;
        foreach (var c in digits)
        {
            var v = alphabet.IndexOf(c);
            if (v < 0) return null;
            buffer = ((buffer << 5) | v) & 0xFFF;
            bits += 5;
            if (bits >= 8) { bits -= 8; output.Add((byte)((buffer >> bits) & 0xFF)); }
        }
        return output.ToArray();
    }

    /// The whole blob, or else the JSON object starting at its first `{`.
    static JsonDocument? Root(byte[] data)
    {
        if (TryParse(data) is { } whole) return whole;
        var start = Array.IndexOf(data, (byte)'{');
        if (start < 0 || AgyUsage.ClosingBrace(data, start) is not { } end) return null;
        return TryParse(data[start..(end + 1)]);
    }

    /// The shallowest object holding `key`, so slightly different nesting still reads.
    static JsonElement? Find(string key, JsonElement root)
    {
        var queue = new Queue<JsonElement>();
        queue.Enqueue(root);
        while (queue.Count > 0)
        {
            var next = queue.Dequeue();
            if (next.ValueKind != JsonValueKind.Object) continue;
            if (next.TryGetProperty(key, out _)) return next;
            foreach (var p in next.EnumerateObject().OrderBy(p => p.Name, StringComparer.Ordinal)) queue.Enqueue(p.Value);
        }
        return null;
    }

    static DateTimeOffset? Ms(double? v) => v is > 0 ? DateTimeOffset.FromUnixTimeMilliseconds((long)v.Value) : null;
}
