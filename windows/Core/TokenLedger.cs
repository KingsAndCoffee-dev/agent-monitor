namespace AgentMonitor;

/// Today's Claude Code tokens per session, from every transcript under ~/.claude/projects.
/// Each refresh reads only what a transcript gained since the last one. Use from one thread only.
public sealed class TokenLedger
{
    /// The most read from one file per refresh, so a big first read is spread out.
    public const int Chunk = 8_000_000;

    sealed class Session
    {
        public long Offset;
        public Dictionary<string, Tokens> Replies = new();     // today's, by reply id
    }

    readonly Dictionary<string, Session> sessions = new();
    DateTime? day;

    /// Today's tokens by transcript path, for those with any.
    public Dictionary<string, Tokens> Update(IReadOnlyList<FileRecord> files, DateTimeOffset now)
    {
        var local = now.ToLocalTime();
        var today = local.Date;
        if (day != today)
        {
            day = today;
            foreach (var s in sessions.Values) s.Replies = new();
        }
        var paths = files.Select(f => f.Path).ToHashSet();
        foreach (var k in sessions.Keys.Where(k => !paths.Contains(k)).ToList()) sessions.Remove(k);

        var startOfDay = new DateTimeOffset(today, local.Offset);
        var result = new Dictionary<string, Tokens>();
        foreach (var f in files)
        {
            if (!sessions.TryGetValue(f.Path, out var s)) sessions[f.Path] = s = new Session();
            if (f.Size < s.Offset) { s = new Session(); sessions[f.Path] = s; }       // replaced or cut short
            if (f.Size > s.Offset && Files.Read(f, s.Offset, Chunk) is { } data)
            {
                var last = Array.LastIndexOf(data, (byte)'\n');
                if (last >= 0)
                {
                    // Whole lines only; a line still being written is read next time.
                    s.Offset += last + 1;
                    foreach (var r in Parse.ReplyUsage(System.Text.Encoding.UTF8.GetString(data, 0, last + 1)))
                        if (r.Date >= startOfDay) s.Replies[r.Id] = r.Tokens;
                }
                else if (data.Length >= Chunk) s.Offset += data.Length;                // one line longer than a chunk: skip it
            }
            var total = s.Replies.Values.Aggregate(new Tokens(), (a, b) => a + b);
            if (total.Total > 0) result[f.Path] = total;
        }
        return result;
    }
}
