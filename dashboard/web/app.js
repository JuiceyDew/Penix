// nix-cluster dashboard: fetch /api/state every 10 s, draw the page picked in the sidebar.
"use strict";

const REFRESH_MS = 10000;
const PAGES = ["overview", "apps", "machines", "storage", "problems"];
let state = null;
let lastOk = 0;
const waking = {}; // node -> time its Wake button was pressed

const $ = (id) => document.getElementById(id);
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const page = () => (PAGES.includes(location.hash.slice(1)) ? location.hash.slice(1) : "overview");

// ---------- formatting ----------

function bytes(n) {
  if (!n) return "0 MB";
  if (n >= 1024 ** 4) return (n / 1024 ** 4).toFixed(2) + " TB";
  if (n >= 1024 ** 3) return (n / 1024 ** 3).toFixed(1) + " GB";
  return Math.round(n / 1024 ** 2) + " MB";
}
const cores = (m) => (m / 1000).toFixed(1);
function ago(iso) {
  const s = Math.max(0, (Date.now() - new Date(iso)) / 1000);
  if (s < 60) return Math.floor(s) + "s";
  if (s < 3600) return Math.floor(s / 60) + "m";
  if (s < 86400) return Math.floor(s / 3600) + "h " + Math.floor((s % 3600) / 60) + "m";
  return Math.floor(s / 86400) + "d " + Math.floor((s % 86400) / 3600) + "h";
}
const clock = (iso) => new Date(iso).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false });
const plural = (n, one, many) => n + " " + (n === 1 ? one : many || one + "s");
const k3s = (v) => (v || "").replace(/\+.*/, "");

// Links open on whatever address the dashboard was opened on (LAN IP or Tailscale)
const host = () => location.hostname;
const href = (l) => (l.port ? `http://${host()}:${l.port}` : `http://${host()}${l.path}`);
const linkText = (l) => (l.port ? `:${l.port}` : l.path === "/" ? "this page" : l.path);

// ---------- pieces ----------

const dotFor = { running: "up", failing: "down", starting: "wait" };

function stateLabel(a) {
  return `<span class="state ${esc(a.status)}"><span class="dot ${dotFor[a.status] || ""}"></span>${esc(a.reason ? `${a.status}, ${a.reason}` : a.status)}</span>`;
}

function openLinks(a) {
  const links = a.links.filter((l) => l.port || l.path !== "/"); // "/" is this dashboard
  if (!links.length) return `<span class="muted">—</span>`;
  return links.map((l) => `<a class="open" href="${esc(href(l))}" target="_blank" rel="noopener">Open ${esc(linkText(l))}</a>`).join(" ");
}

function meter(label, used, cap, fmt) {
  const pct = cap ? Math.min(1, used / cap) : 0;
  return `<div>
    <div class="meter-top mono"><span>${label}</span><span><b>${fmt(used)}</b> / ${fmt(cap)}</span></div>
    <div class="track"><div class="fill${pct > 0.85 ? " hot" : ""}" style="transform:scaleX(${pct.toFixed(4)})"></div></div>
  </div>`;
}

function blockHead(title, linkTo, linkLabel) {
  return `<div class="block-head"><h2>${title}</h2>${linkTo ? `<a class="mono" href="#${linkTo}">${linkLabel}</a>` : ""}</div>`;
}

function wakeButton(n) {
  if (!n.wakeable) return "";
  const pressed = waking[n.name] && Date.now() - waking[n.name] < 120000;
  return `<button class="btn" type="button" data-wake="${esc(n.name)}"${pressed ? " disabled" : ""}>${pressed ? "Wake sent" : "Wake"}</button>`;
}

function nodeCell(n, full) {
  const on = n.status === "online";
  const head = `<div class="node-head"><h3 class="node-name">${esc(n.name)}</h3>
      <span class="state mono ${on ? "" : "offline"}"><span class="dot ${on ? "up" : "wait"}"></span>${on ? "online" : "offline"}</span></div>
    <div class="node-meta mono">${n.role === "server" ? "control plane" : "worker"} · ${esc(n.ip)}</div>`;
  let body;
  if (on) {
    body = `<div class="meters">
        ${meter("CPU", n.cpuUsed, n.cpuCap, (m) => cores(m) + (m === n.cpuCap ? " cores" : ""))}
        ${meter("Memory", n.memUsed, n.memCap, bytes)}
      </div>`;
    if (full) {
      body += `<dl class="facts mono">
          <dt>Pods</dt><dd>${n.pods}</dd>
          <dt>k3s</dt><dd>${esc(k3s(n.k3s))}</dd>
          <dt>Kernel</dt><dd>${esc(n.kernel)}</dd>
        </dl>`;
    }
  } else {
    body = `<p class="off-note mono">Last seen ${esc(clock(n.lastSeen))}, ${esc(ago(n.lastSeen))} ago</p>${wakeButton(n)}`;
  }
  return `<article class="node${on ? "" : " off"}">${head}${body}</article>`;
}

function appsTable(apps, compact) {
  if (!apps.length) return `<p class="empty">No apps yet. Add a file to k8s/apps/ and run deploy-apps</p>`;
  const head = compact
    ? `<tr><th>App</th><th>Status</th><th class="hide-sm">Machine</th><th class="num hide-sm">Up for</th><th>Open</th></tr>`
    : `<tr><th>App</th><th>Status</th><th class="hide-sm">Machine</th><th class="num hide-sm">Up for</th><th class="num hide-sm">Restarts</th>
         <th class="hide-sm">Version</th><th class="num hide-sm">CPU</th><th class="num hide-sm">Memory</th><th>Open</th></tr>`;
  const rows = apps.map((a) => {
    const sub = !compact && a.name !== a.namespace ? `<small>${esc(a.name)}</small>` : "";
    const up = a.started && a.status !== "stopped" ? esc(ago(a.started)) : "—";
    const common = `<td class="name">${esc(a.namespace)}${sub}</td><td>${stateLabel(a)}</td><td class="hide-sm">${esc(a.node || "—")}</td><td class="num hide-sm">${up}</td>`;
    const extra = compact ? "" : `<td class="num hide-sm">${a.restarts}</td><td class="hide-sm" title="${esc(a.image)}">${esc(a.version)}</td>
        <td class="num hide-sm">${a.cpu ? a.cpu + "m" : "—"}</td><td class="num hide-sm">${a.mem ? bytes(a.mem) : "—"}</td>`;
    return `<tr>${common}${extra}<td>${openLinks(a)}</td></tr>`;
  }).join("");
  return `<div class="table-wrap"><table><thead>${head}</thead><tbody>${rows}</tbody></table></div>`;
}

function problemList(list) {
  const errs = (state.errors || []).map((e) => `<div class="read-errors mono">Couldn't read ${esc(e)}</div>`).join("");
  if (!list.length) return `<div class="problems">${errs}<p class="empty">No problems in the last hour</p></div>`;
  return `<div class="problems">${errs}${list.map((p) => `
    <div class="problem mono">
      <span class="muted">${esc(clock(p.time))}</span>
      <span class="where" title="${esc(p.where)}">${esc(p.where)}</span>
      <span class="reason" title="${esc(p.reason)}">${esc(p.reason)}</span>
      <span class="msg">${esc(p.message)}</span>
      <span class="count muted">${p.count > 1 ? "×" + p.count : ""}</span>
    </div>`).join("")}</div>`;
}

// ---------- pages ----------

const pages = {
  overview() {
    const apps = state.apps;
    const failing = apps.filter((a) => a.status === "failing").length;
    const starting = apps.filter((a) => a.status === "starting").length;
    const online = state.nodes.filter((n) => n.status === "online").length;
    const s = state.storage;
    const appNote = failing ? [`${failing} failing`, "bad"] : starting ? [`${starting} starting`, "wait"] : [apps.length ? "all running" : "none yet", ""];
    const nodeNote = online === state.nodes.length ? ["all awake", ""] : [`${state.nodes.length - online} asleep`, "wait"];
    const poolNote = s ? [`${esc(s.pool)} ${s.state.toLowerCase()}`, s.state === "ONLINE" ? "" : "bad"] : ["status unknown", "wait"];
    const probs = state.problems.length;
    const stat = (label, value, note) =>
      `<div class="stat"><div class="stat-label mono">${label}</div><div class="stat-value">${value}</div><div class="stat-note mono ${note[1]}">${note[0]}</div></div>`;
    return `
      <div class="stats">
        ${stat("Apps", apps.length, appNote)}
        ${stat("Machines", `${online}<small> / ${state.nodes.length}</small>`, nodeNote)}
        ${stat("Storage used", s ? bytes(s.used).replace(" ", "<small> ") + "</small>" : "—", poolNote)}
        ${stat("Problems", probs, probs ? ["last hour", "bad"] : ["last hour", ""])}
      </div>
      ${blockHead("Apps", "apps", "All details")}
      ${appsTable(apps, true)}
      ${blockHead("Machines", "machines", "All details")}
      <div class="nodes mini">${state.nodes.map((n) => nodeCell(n, false)).join("")}</div>`;
  },
  apps() {
    return `<div class="gap"></div>${appsTable(state.apps, false)}`;
  },
  machines() {
    return `<div class="nodes">${state.nodes.map((n) => nodeCell(n, true)).join("")}</div>`;
  },
  storage() {
    const s = state.storage;
    const vols = state.apps.flatMap((a) => a.volumes.map((v) => ({ ...v, app: a.namespace })));
    const volTable = vols.length
      ? `<div class="table-wrap"><table><thead><tr><th>App</th><th>Volume</th><th>Where</th><th class="num">Size</th></tr></thead><tbody>
          ${vols.map((v) => `<tr><td class="name">${esc(v.app)}</td><td>${esc(v.name)}</td><td>${esc(v.where)}</td><td class="num">${esc(v.size || "—")}</td></tr>`).join("")}
        </tbody></table></div>`
      : `<p class="empty">No app keeps data yet</p>`;
    if (!s) return `<p class="empty">Pool status not available</p>${blockHead("App data")}${volTable}`;
    const ok = s.state === "ONLINE";
    return `
      <div class="pool">
        <div>
          <div class="pool-name">${esc(s.pool)}<span class="state"><span class="dot ${ok ? "up" : "down"}"></span>${esc(s.state.toLowerCase())}</span></div>
          <div class="meters">${meter("Used", s.used, s.used + s.avail, bytes)}</div>
          <p class="scrub mono">${s.scrub ? esc(s.scrub) : "No scrub yet, runs monthly"}</p>
        </div>
        <div class="disks mono">
          <div class="muted">Disks, mirrored</div>
          ${s.disks.map((d) => `<div class="disk"><span title="${esc(d.name)}">${esc(d.name.replace(/^ata-/, ""))}</span>
            <span class="state"><span class="dot ${d.state === "ONLINE" && !d.errors ? "up" : "down"}"></span>${esc(d.state.toLowerCase())}${d.errors ? ", " + d.errors + " errors" : ""}</span></div>`).join("")}
        </div>
      </div>
      ${blockHead("App data")}
      ${volTable}`;
  },
  problems() {
    return `<div class="gap"></div>${problemList(state.problems)}`;
  },
};

const titles = {
  overview: () => ["Overview", `k3s ${k3s((state.nodes[0] || {}).k3s)}   ·   kernel ${(state.nodes[0] || {}).kernel || "—"}`],
  apps: () => ["Apps", "Every app in k8s/apps/, found automatically"],
  machines: () => ["Machines", `${state.nodes.filter((n) => n.status === "online").length} of ${state.nodes.length} online`],
  storage: () => ["Storage", state.storage ? `Checked ${clock(state.storage.checked)}` : "ZFS pool on server"],
  problems: () => ["Problems", "Kubernetes warnings from the last hour"],
};

function draw() {
  const p = page();
  document.querySelectorAll(".nav a").forEach((a) => (a.dataset.page === p ? a.setAttribute("aria-current", "page") : a.removeAttribute("aria-current")));
  if (!state) return;
  const [t, sub] = titles[p]();
  $("title").textContent = t;
  $("subtitle").textContent = sub;
  $("page").innerHTML = pages[p]();

  const online = state.nodes.filter((n) => n.status === "online").length;
  const bad = state.apps.filter((a) => a.status === "failing").length;
  $("n-apps").textContent = state.apps.length;
  $("n-apps").classList.toggle("bad", bad > 0);
  $("n-machines").textContent = `${online}/${state.nodes.length}`;
  $("n-storage").textContent = state.storage ? state.storage.state.toLowerCase() : "";
  $("n-storage").classList.toggle("bad", !!state.storage && state.storage.state !== "ONLINE");
  $("n-problems").textContent = state.problems.length;
  $("n-problems").classList.toggle("bad", state.problems.length > 0);
}

// ---------- updates ----------

function tickUpdated() {
  if (!lastOk) return;
  const s = Math.floor((Date.now() - lastOk) / 1000);
  $("updated").textContent = s < 2 ? "updated just now" : `updated ${s}s ago`;
  document.querySelector(".live").classList.toggle("stale", s > (REFRESH_MS / 1000) * 3);
}

async function refresh() {
  const live = document.querySelector(".live");
  live.classList.add("busy");
  try {
    const r = await fetch("api/state", { cache: "no-store" });
    if (!r.ok) throw new Error(r.status);
    state = await r.json();
    lastOk = Date.now();
    draw();
  } catch (e) {
    $("updated").textContent = "can't reach the server";
    live.classList.add("stale");
  } finally {
    live.classList.remove("busy");
    tickUpdated();
  }
}

document.addEventListener("click", async (e) => {
  const t = e.target.closest("button[data-wake]");
  if (!t) return;
  const name = t.dataset.wake;
  t.disabled = true;
  t.textContent = "Sending";
  try {
    const r = await fetch(`api/wake/${encodeURIComponent(name)}`, { method: "POST" });
    if (!r.ok) throw new Error(await r.text());
    waking[name] = Date.now();
  } catch (err) {
    t.textContent = "Wake failed, try again";
    t.disabled = false;
    return;
  }
  draw();
});

window.addEventListener("hashchange", () => {
  draw();
  const pg = $("page");
  pg.style.animation = "none";
  void pg.offsetWidth; // restart the short entrance on page switch
  pg.style.animation = "";
  window.scrollTo(0, 0);
});

draw();
refresh();
setInterval(refresh, REFRESH_MS);
setInterval(tickUpdated, 1000);
