"use strict";
// el() and card() come from render.js.
const token = location.hash.slice(1) || sessionStorage.getItem("token") || "";
if (location.hash) { sessionStorage.setItem("token", token); history.replaceState(null, "", location.pathname); }

let data = null;
let tab = localStorage.getItem("tab") || "antigravity";
let simple = localStorage.getItem("simple") === "1";
let last = "";

const $ = (id) => document.getElementById(id);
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
