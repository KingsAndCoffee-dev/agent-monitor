"use strict";
// Text is only ever set with textContent: nothing read from disk is treated as HTML.
const token = location.hash.slice(1) || sessionStorage.getItem("token") || "";
if (location.hash) { sessionStorage.setItem("token", token); history.replaceState(null, "", location.pathname); }

let data = null;
let tab = localStorage.getItem("tab") || "antigravity";
let simple = localStorage.getItem("simple") === "1";
let last = "";

const $ = (id) => document.getElementById(id);
function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function bar(b) {
  const wrap = el("div", b.stale ? "stale" : "");
  const row = el("div", "row");
  row.append(el("span", "", b.label), el("span", "", b.value));
  const track = el("meter-track");
  track.setAttribute("role", "img");
  track.setAttribute("aria-label", `${b.label}: ${b.value}`);
  const fill = el("meter-fill", b.used >= 1 ? "danger" : b.used >= 0.8 ? "warning" : "");
  fill.style.width = `${Math.round(b.used * 100)}%`;
  track.append(fill);
  wrap.append(row, track);
  if (b.note) wrap.append(el("p", "", b.note));
  return wrap;
}

function card(c) {
  const box = el("section");
  const head = el("div", "head");
  head.append(el("h2", "", c.title));
  if (c.status) {
    const status = el("span", "status");
    status.append(el("i", `dot ${c.tone}`), document.createTextNode(c.status));
    head.append(status);
  }
  box.append(head);
  for (const r of c.rows) {
    const row = el("div", "row");
    row.append(el("span", "", r.label), el("span", r.tone || "", r.value));
    box.append(row);
  }
  box.append(...c.bars.map(bar));
  for (const n of c.notes) box.append(el("p", n.tone || "", n.text));
  if (c.command) {
    const line = el("div", "command");
    const copy = el("button", "", "Copy");
    copy.type = "button";
    copy.onclick = () => navigator.clipboard.writeText(c.command).then(() => { copy.textContent = "Copied"; });
    line.append(el("code", "", c.command), copy);
    box.append(line);
  }
  if (c.link && c.link.startsWith("https://")) {
    const link = el("a", "", c.linkText);
    link.href = c.link;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    box.append(link);
  }
  return box;
}

function render() {
  document.body.classList.toggle("simple", simple);
  $("mode").setAttribute("aria-pressed", String(simple));
  $("tabs").hidden = simple;
  if (!data) return;
  const current = data.tabs.find((t) => t.id === tab) || data.tabs[0];
  $("tabs").replaceChildren(...data.tabs.map((t) => {
    const button = el("button");
    button.type = "button";
    button.setAttribute("aria-pressed", String(t.id === current.id));
    button.append(el("i", `dot ${t.tone}`), document.createTextNode(t.title));
    button.onclick = () => { tab = t.id; localStorage.setItem("tab", tab); render(); };
    return button;
  }));
  $("cards").replaceChildren(...(simple ? data.simple : current.cards).map(card));
  $("daemon").textContent = `${data.daemon} · ${data.updated}`;
}

function problem(text) {
  $("problem").textContent = text;
  $("problem").hidden = !text;
}

async function refresh() {
  try {
    const reply = await fetch("/api/snapshot", { headers: { "X-AgentMonitor-Token": token } });
    if (reply.status === 401) return problem("Open the address that agent-monitor-web printed when it started.");
    if (!reply.ok) throw new Error(String(reply.status));
    const text = await reply.text();
    problem("");
    // Redraw only on change, so focus and a "Copied" label survive.
    if (text !== last) { last = text; data = JSON.parse(text); render(); }
  } catch {
    problem("Agent Monitor is not running. Showing the last values.");
  }
}

$("mode").onclick = () => { simple = !simple; localStorage.setItem("simple", simple ? "1" : "0"); render(); };
render();
refresh();
setInterval(() => { if (!document.hidden) refresh(); }, 5000);
