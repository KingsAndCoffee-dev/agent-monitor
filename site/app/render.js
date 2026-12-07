"use strict";
// Draws the cards. Shared by the web link (site/app) and the downloaded web version.
// Text is only ever set with textContent: nothing read from disk is treated as HTML.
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
