"use strict";
// Picks files in the browser and shows them. el() and card() come from render.js, parsing from reader.js.
const $ = (id) => document.getElementById(id);
const state = { source: null, data: null, view: null, tab: "claude", simple: false };
const cache = new Map();   // path -> { stamp, value }, so unchanged files are not read again
const startOfToday = () => new Date().setHours(0, 0, 0, 0);

async function remember(path, file, read) {
  const stamp = `${file.size}:${file.lastModified}`;
  const hit = cache.get(path);
  if (hit && hit.stamp === stamp) return hit.value;
  const value = await read(file);
  cache.set(path, { stamp, value });
  return value;
}

// A folder source lists transcripts as { project, session, sub, get() }.
async function listHandle(root) {
  let projects = root;
  try { projects = await root.getDirectoryHandle("projects"); } catch { /* the projects folder itself was chosen */ }
  const out = [];
  for await (const [project, dir] of projects.entries()) {
    if (dir.kind !== "directory") continue;
    for await (const [name, entry] of dir.entries()) {
      if (entry.kind === "file" && name.endsWith(".jsonl")) out.push({ project, session: name, sub: false, get: () => entry.getFile() });
      if (entry.kind !== "directory") continue;
      try {
        const subagents = await entry.getDirectoryHandle("subagents");
        for await (const [child, file] of subagents.entries())
          if (child.endsWith(".jsonl")) out.push({ project, session: `${name}/${child}`, sub: true, get: () => file.getFile() });
      } catch { /* no subagents */ }
    }
  }
  return out;
}

function listFiles(files) {
  return [...files].filter((f) => f.name.endsWith(".jsonl")).map((f) => {
    const parts = f.webkitRelativePath.split("/");
    const sub = parts.at(-2) === "subagents";
    return { project: parts.at(sub ? -4 : -2), session: sub ? `${parts.at(-3)}/${f.name}` : f.name, sub, get: async () => f };
  });
}

async function readSessions(entries) {
  const files = await Promise.all(entries.map(async (e) => ({ ...e, file: await e.get() })));
  files.sort((a, b) => b.file.lastModified - a.file.lastModified);
  const today = startOfToday(), usage = new Map(), perFile = new Map(), todaySessions = new Set();
  for (const f of files.filter((f) => f.file.lastModified >= today)) {
    const path = `${f.project}/${f.session}`;
    const mine = await remember("usage:" + path, f.file, async (file) => {
      const map = new Map();
      Reader.replyUsage(await file.text(), map, today);
      return map;
    });
    for (const [id, u] of mine) usage.set(id, u);
    if (mine.size) { todaySessions.add(path); perFile.set(path, Reader.total(Reader.sum(mine))); }
  }
  const perProject = new Map(), chosen = [];
  for (const f of files.filter((f) => !f.sub)) {
    const n = perProject.get(f.project) || 0;
    if (n >= 2 || chosen.length >= 10) continue;
    perProject.set(f.project, n + 1);
    chosen.push(f);
  }
  const sessions = [];
  for (const f of chosen) {
    const path = `${f.project}/${f.session}`;
    const parsed = await remember("tail:" + path, f.file, async (file) => {
      const from = Math.max(0, file.size - 262144);
      return Reader.transcript(await file.slice(from).text(), from > 0);
    });
    sessions.push({ ...parsed, modified: f.file.lastModified, tokens: perFile.get(path) || 0 });
  }
  return { sessions, today: Reader.sum(usage), todaySessions: todaySessions.size };
}

function demo() {
  const now = Date.now(), min = 60000;
  const session = (name, over) => ({ project: { key: name, name }, model: "claude-sonnet", last: now, progress: now, action: null,
    pending: false, ended: true, installTool: null, installAt: null, installing: false, repeating: null, modified: now, tokens: 0, ...over });
  return {
    sessions: [
      session("web-shop", { action: "Editing files", ended: false, tokens: 2400000 }),
      session("game-tools", { action: "Running command", pending: true, ended: false, last: now - 8 * min, progress: now - 8 * min, modified: now - 8 * min, tokens: 910000 }),
      session("notes-app", { last: now - 130 * min, progress: now - 130 * min, modified: now - 130 * min, tokens: 180000 }),
    ],
    today: { input: 41000, output: 268000, cache: 3181000 }, todaySessions: 3,
    agy: { status: "SUCCESS", error: false, turns: 4, duration: 112, tokens: 94400, modified: now - 35 * min },
    grok: { percent: 51.7, updated: now - 20 * min, reset: now + 3 * 86400000, plan: "SuperGrok", credits: null },
  };
}

function render() {
  const open = Boolean(state.data);
  $("start").hidden = open;
  $("open").hidden = !open;
  document.body.classList.toggle("simple", state.simple);
  $("mode").hidden = !open;
  $("mode").setAttribute("aria-pressed", String(state.simple));
  if (!open) return;
  state.view = Reader.build(state.data, Date.now());
  const current = state.view.tabs.find((t) => t.id === state.tab) || state.view.tabs[0];
  $("tabs").hidden = state.simple;
  $("tabs").replaceChildren(...state.view.tabs.map((t) => {
    const button = el("button");
    button.type = "button";
    button.setAttribute("aria-pressed", String(t.id === current.id));
    button.append(el("i", `dot ${t.tone}`), document.createTextNode(t.title));
    button.onclick = () => { state.tab = t.id; render(); };
    return button;
  }));
  $("cards").replaceChildren(...(state.simple ? state.view.simple : current.cards).map(card));
  $("source").textContent = state.source;
}

function problem(text) { $("problem").textContent = text; $("problem").hidden = !text; }

let timer = null;
function show(data, source) {
  clearInterval(timer);
  state.data = { agy: null, grok: null, ...data };
  state.source = source;
  problem("");
  render();
}

async function openClaude(list, live) {
  problem("Reading…");
  try {
    const first = await list();
    if (!first.length) return problem("No Claude Code sessions found there. Choose your .claude folder.");
    const keep = state.data && state.source !== "Demo data" ? { agy: state.data.agy, grok: state.data.grok } : {};
    show({ ...keep, ...(await readSessions(first)) }, live ? "Live from your folder" : "Snapshot: choose again to update");
    if (!live) return;
    let busy = false;
    timer = setInterval(async () => {
      if (busy || document.hidden) return;
      busy = true;
      try { Object.assign(state.data, await readSessions(await list())); render(); }
      catch { problem("The folder can no longer be read. Choose it again."); clearInterval(timer); }
      finally { busy = false; }
    }, 10000);
  } catch { problem("That folder could not be read."); }
}

async function choose() {
  if (!window.showDirectoryPicker) return $("folder").click();
  let root;
  try { root = await window.showDirectoryPicker({ id: "claude", mode: "read" }); }
  catch { return; }   // cancelled
  openClaude(() => listHandle(root), true);
}

async function addFiles(files) {
  const next = state.data && state.source !== "Demo data" ? state.data
    : { sessions: [], today: { input: 0, output: 0, cache: 0 }, todaySessions: 0, agy: null, grok: null };
  let used = 0;
  for (const file of [...files].sort((a, b) => a.lastModified - b.lastModified)) {
    if (file.size > 4000000) continue;
    const text = await file.text();
    const grok = Reader.grokFile(text);
    const agy = grok ? null : Reader.agyRun(text, file.lastModified);
    if (grok) { next.grok = grok; state.tab = "grok"; used++; }
    if (agy) { next.agy = agy; state.tab = "antigravity"; used++; }
  }
  if (!used) return problem("That file is not a grok-usage.json or an Antigravity result.");
  state.data = next;
  if (!state.source || state.source === "Demo data") state.source = "Added files";
  problem("");
  render();
}

const permitted = (run) => () => ($("allow").checked ? run() : ($("close").onclick(), problem("Tick the permission box first.")));
for (const button of document.querySelectorAll("[data-act=choose]")) button.onclick = permitted(choose);
for (const button of document.querySelectorAll("[data-act=file]")) button.onclick = permitted(() => $("file").click());
// Nothing can be chosen until the box is ticked; the answer is remembered in this browser only.
function gate() {
  const allowed = $("allow").checked;
  for (const button of document.querySelectorAll("[data-needs-allow]")) button.disabled = !allowed;
}
$("allow").checked = localStorage.getItem("allow") === "1";
$("allow").onchange = () => { localStorage.setItem("allow", $("allow").checked ? "1" : "0"); gate(); };
gate();
$("demo").onclick = () => show(demo(), "Demo data");
$("close").onclick = () => { clearInterval(timer); cache.clear(); state.data = state.source = null; state.simple = false; problem(""); render(); };
$("mode").onclick = () => { state.simple = !state.simple; render(); };
$("folder").onchange = (e) => { const files = [...e.target.files]; e.target.value = ""; openClaude(async () => listFiles(files), false); };
$("file").onchange = (e) => { const files = [...e.target.files]; e.target.value = ""; addFiles(files); };
render();
