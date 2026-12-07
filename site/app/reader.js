"use strict";
// Turns Claude Code transcript text, Antigravity results and a Grok usage file into the same
// card data the downloaded version draws. Rules mirror windows/Core. Nothing is sent anywhere,
// and no prompt, reply or command text is kept.
(function (root) {
  const MIN = 60000;
  const ACTIVE = 90 * 1000, STUCK = 5 * MIN, STUCK_DANGER = 15 * MIN, UNENDED_CUTOFF = 30 * MIN, INSTALL_WINDOW = 5 * MIN;

  const clip = (s, n = 40) => (s.length > n ? s.slice(0, n - 1) + "…" : s);
  const projectName = (path) => clip(String(path).replace(/[\\/]+$/, "").split(/[\\/]/).pop() || "Unknown project");
  const count = (n) => (n >= 1e6 ? (n / 1e6).toFixed(2) + "M" : n >= 1000 ? (n / 1000).toFixed(1) + "K" : String(n));
  const minutes = (ms) => { const m = Math.floor(ms / MIN); return m >= 60 ? `${Math.floor(m / 60)}h ${m % 60}m` : `${m}m`; };
  function ago(then, now) {
    const s = Math.floor((now - then) / 1000);
    if (s < 5) return "just now";
    if (s < 60) return `${s}s ago`;
    if (s < 3600) return `${Math.floor(s / 60)}m ago`;
    if (s < 86400) return `${Math.floor(s / 3600)}h ago`;
    return `${Math.floor(s / 86400)}d ago`;
  }
  function json(line) { try { const v = JSON.parse(line); return v && typeof v === "object" ? v : null; } catch { return null; } }
  function usageOf(message) {
    const u = message && message.usage;
    if (!u) return null;
    const n = (v) => (Number.isFinite(v) && v > 0 ? v : 0);
    return { input: n(u.input_tokens), output: n(u.output_tokens), cache: n(u.cache_read_input_tokens) + n(u.cache_creation_input_tokens) };
  }

  const INSTALL = /(?:^|[;&|]\s*)(npm|pnpm|yarn|bun|pip3?|uv|brew|cargo|apt-get|apt|bundle|gem|go|winget|choco|scoop|dotnet)\s+(install|add|i|ci|restore|sync|get)\b/;
  const LABELS = { read: "Reading files", edit: "Editing files", multiedit: "Editing files", notebookedit: "Editing files",
    write: "Writing files", grep: "Searching codebase", glob: "Searching codebase", websearch: "Checking docs",
    webfetch: "Checking docs", agent: "Running subagent", task: "Running subagent" };

  // The signature only compares one call with the next; it is never shown or stored.
  function step(block) {
    const name = String(block.name || "").toLowerCase();
    const signature = name + ":" + JSON.stringify(block.input || {});
    if (name === "bash" || name === "powershell") {
      const found = INSTALL.exec(String((block.input && block.input.command) || ""));
      return found ? { label: `Installing (${found[1]})`, install: found[1], signature } : { label: "Running command", signature };
    }
    return { label: LABELS[name] || (name ? `Using ${clip(String(block.name), 24)}` : "Working"), signature };
  }

  function transcript(text, truncated) {
    const t = { project: null, model: null, last: null, progress: null, action: null, pending: false, ended: false,
      installTool: null, installAt: null, installing: false, repeating: null };
    const recent = [];
    const lines = text.split("\n");
    if (truncated) lines.shift();
    for (const line of lines) {
      const l = json(line);
      if (!l) continue;
      const at = Date.parse(l.timestamp) || null;
      if (at) t.last = at;
      if (typeof l.cwd === "string") t.project = { key: l.cwd.toLowerCase(), name: projectName(l.cwd) };
      if (l.type === "user") { t.pending = t.installing = t.ended = false; if (at) t.progress = at; continue; }
      if (l.type !== "assistant" || !l.message) continue;
      if (at) t.progress = at;
      const m = l.message;
      if (typeof m.model === "string" && !m.model.startsWith("<")) t.model = clip(m.model);
      let used = false;
      for (const block of Array.isArray(m.content) ? m.content : []) {
        if (!block || block.type !== "tool_use") continue;
        used = true;
        const s = step(block);
        t.action = s.label;
        if (s.install) { t.installTool = s.install; t.installAt = at || t.last; t.installing = true; }
        recent.push(s);
        if (recent.length > 12) recent.shift();
      }
      const end = m.stop_reason === "end_turn";
      if (used) t.pending = true; else if (end) { t.pending = false; t.action = null; }
      t.ended = !used && end;
    }
    const newest = recent[recent.length - 1];
    if (recent.length >= 4 && recent.slice(-5).filter((r) => r.signature === newest.signature).length >= 4) t.repeating = newest.label;
    return t;
  }

  // One reply spans several lines with the same id, so the last one per id counts.
  function replyUsage(text, into, since) {
    for (const line of text.split("\n")) {
      if (!line.includes('"usage"') || !line.includes('"assistant"')) continue;
      const l = json(line);
      if (!l || l.type !== "assistant" || !l.message) continue;
      const u = usageOf(l.message), at = Date.parse(l.timestamp);
      if (u && at >= since) into.set(l.message.id || l.timestamp, u);
    }
  }

  const sum = (map) => [...map.values()].reduce((a, u) => ({ input: a.input + u.input, output: a.output + u.output, cache: a.cache + u.cache }),
    { input: 0, output: 0, cache: 0 });
  const total = (t) => t.input + t.output + t.cache;

  function agyRun(text, modified) {
    let o = json(text);
    if (Array.isArray(o)) o = o[o.length - 1];
    if (!o || (o.conversation_id === undefined && o.status === undefined)) return null;
    const status = typeof o.status === "string" ? clip(o.status, 24) : null;
    return { status, error: Boolean(o.error) || /ERROR|FAIL/i.test(status || ""), turns: o.num_turns, duration: o.duration_seconds,
      tokens: o.usage && o.usage.total_tokens, modified };
  }

  function grokFile(text) {
    const o = json(text);
    if (!o) return null;
    const at = Date.parse(o.fetchedAt);
    if (!at || !Number.isFinite(o.percentUsed) || o.percentUsed < 0) return null;
    return { percent: o.percentUsed, updated: at, reset: Date.parse(o.resetAt) || null, plan: typeof o.plan === "string" ? clip(o.plan) : null,
      credits: Number.isFinite(o.creditsLeftUsd) ? o.creditsLeftUsd : null };
  }

  const card = (title, extra = {}) => ({ title, status: null, tone: "muted", rows: [], bars: [], notes: [], ...extra });
  const note = (text, tone = null) => ({ text, tone });
  const row = (label, value, tone = null) => ({ label, value, tone });

  /** data: { sessions: [transcript + modified + tokens], today, todaySessions, agy, grok } */
  function build(data, now) {
    const jobs = data.sessions.map((s) => {
      const running = now - s.modified <= ACTIVE;
      const gap = now - (s.progress || s.last || s.modified);
      const stuck = (running && !s.ended && gap >= STUCK) || (s.pending && gap >= STUCK && gap <= UNENDED_CUTOFF);
      const active = running || stuck;
      const installed = s.installTool && ((active && s.installing) || now - (s.installAt || s.modified) <= INSTALL_WINDOW);
      const line = stuck ? `${s.action || "No output"} · no progress ${minutes(gap)}`
        : running ? (s.action ? `Running · ${s.action}` : "Current session")
          : [ago(s.last || s.modified, now), "Idle", s.model].filter(Boolean).join(" · ");
      return { ...s, running, stuck, active, gap, line, install: installed ? s.installTool : null,
        name: s.project ? s.project.name : "Unknown project", key: s.project ? s.project.key : "unknown", loop: active ? s.repeating : null };
    });

    const warnings = [];
    for (const j of jobs) {
      if (j.stuck) warnings.push(note(`Claude stuck (${minutes(j.gap)} no progress) in ${j.name}`, j.gap >= STUCK_DANGER ? "danger" : "warning"));
      if (j.loop) warnings.push(note(`Claude looping: ${j.loop} in ${j.name}`, "warning"));
    }
    const groups = new Map();
    for (const j of jobs) groups.set(j.key, [...(groups.get(j.key) || []), j]);
    for (const [key, list] of groups) {
      if (key === "unknown") continue;
      const active = list.filter((j) => j.active).length;
      const installing = list.filter((j) => j.install);
      const both = installing.length >= 2 && installing.some((j) => j.active);
      if (both) warnings.push(note(`Duplicate dependency install in ${list[0].name}`, "danger"));
      if (active >= 2 && !(both && active === installing.filter((j) => j.active).length))
        warnings.push(note(`${active} Claude sessions running in ${list[0].name}`, "warning"));
    }
    warnings.sort((a, b) => (a.tone === "danger" ? 0 : 1) - (b.tone === "danger" ? 0 : 1));

    const running = jobs.some((j) => j.running);
    const claudeStatus = running ? "Running" : jobs.length ? "Idle" : "No sessions";
    const claudeTone = running ? "accent" : jobs.length ? "success" : "muted";
    const claude = card("Claude Code", { status: claudeStatus, tone: claudeTone,
      link: "https://claude.ai/settings/usage", linkText: "Plan usage on claude.ai" });
    if (data.todaySessions) {
      claude.rows.push(row("Tokens today", `${count(total(data.today))} · ${data.todaySessions} session${data.todaySessions === 1 ? "" : "s"}`));
      claude.notes.push(note(`${count(data.today.input)} in · ${count(data.today.output)} out · ${count(data.today.cache)} cache`));
    } else claude.rows.push(row("Tokens today", "none yet"));
    claude.notes.push(...warnings);
    const recent = card("Recent sessions (tokens today)");
    recent.rows = jobs.slice(0, 5).map((j) => row(j.name, (j.tokens ? count(j.tokens) + " · " : "") + ago(j.last || j.modified, now)));

    const agy = card("Antigravity");
    if (data.agy) {
      const a = data.agy;
      agy.status = a.error ? "Error" : "Last run";
      agy.tone = a.error ? "danger" : "success";
      agy.rows.push(row("Result", a.error ? "Error" : a.status || "Saved", a.error ? "danger" : null));
      if (Number.isFinite(a.turns)) agy.rows.push(row("Turns", String(a.turns)));
      if (Number.isFinite(a.duration)) agy.rows.push(row("Duration", `${Math.round(a.duration)}s`));
      if (Number.isFinite(a.tokens)) agy.rows.push(row("Tokens", count(a.tokens)));
      agy.rows.push(row("Saved", ago(a.modified, now)));
    } else agy.notes.push(note("Use Add file to open a saved agy*.json result from your temporary folder."));
    agy.notes.push(note("Plan limits need the downloaded app, because a website cannot run agy."));

    const grok = card("Grok", { link: "https://grok.com/dashboard", linkText: "Grok dashboard" });
    if (data.grok) {
      const g = data.grok, stale = now - g.updated > 12 * 3600 * 1000;
      grok.status = stale ? "Usage file, stale" : "Usage file";
      grok.tone = stale ? "warning" : "success";
      const used = Math.min(1, g.percent / 100);
      grok.bars.push({ label: "Weekly limit", value: `${Math.round(g.percent * 10) / 10}% used`, used, stale,
        note: g.reset ? `Resets ${new Date(g.reset).toLocaleString()}` : null });
      if (g.plan) grok.rows.push(row("Plan", g.plan));
      if (g.credits !== null) grok.rows.push(row("Credits left", `$${g.credits.toFixed(2)}`));
    } else grok.notes.push(note("Use Add file to open your grok-usage.json."));

    const warnCard = card("Warnings", { notes: warnings.length ? warnings : [note("None")] });
    const progress = card("In progress");
    const idle = card("Recent projects");
    for (const [, list] of groups) {
      const target = list.some((j) => j.active) ? progress : idle;
      target.rows.push(row(list[0].name, ago(list[0].last || list[0].modified, now)));
      target.notes.push(...list.slice(0, 3).map((j) => note(`Claude · ${j.line}`, j.stuck ? "warning" : null)));
    }
    if (!progress.rows.length) progress.notes.push(note("None"));

    const projectTone = warnings.some((w) => w.tone === "danger") ? "danger" : warnings.length ? "warning" : "muted";
    const tabs = [
      { id: "claude", title: "Claude Code", tone: claudeTone, cards: recent.rows.length ? [claude, recent] : [claude] },
      { id: "antigravity", title: "Antigravity", tone: agy.tone, cards: [agy] },
      { id: "grok", title: "Grok", tone: grok.tone, cards: [grok] },
      { id: "projects", title: "Projects", tone: projectTone, cards: idle.rows.length ? [warnCard, progress, idle] : [warnCard, progress] },
    ];
    const latest = jobs[0];
    const simple = [
      card("Claude Code", { status: claudeStatus, tone: claudeTone,
        rows: data.todaySessions ? [row("Tokens today", count(total(data.today)))] : [],
        notes: [note(latest ? latest.line : "No recent activity")] }),
      card("Antigravity", { status: agy.status, tone: agy.tone, notes: data.agy ? [] : [note("No file added")] }),
      card("Grok", { status: grok.status, tone: grok.tone, bars: grok.bars, notes: data.grok ? [] : [note("No file added")] }),
      card("Projects", { notes: [warnings[0] || note(progress.rows.length ? `${progress.rows.length} project(s) in progress` : "No active projects")] }),
    ];
    return { tabs, simple };
  }

  const api = { transcript, replyUsage, sum, total, agyRun, grokFile, build };
  if (typeof module !== "undefined") module.exports = api;
  else root.Reader = api;
})(this);
