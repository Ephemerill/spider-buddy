// Spider Buddy's go-between: keeps a line open to the app on this Mac
// (a WebSocket on 127.0.0.1 only), tells the page showing in each window
// to report on itself while the app is climbing inside apps, and passes
// what it reports on — with the window it is in, so the app can tell
// which of the windows on the screen it is.
//
// The app says whether it is climbing at all, and which sites to keep out
// of: a page on one of those is never asked for anything. Nothing is sent
// anywhere but the app, and nothing a page says is kept here. A line
// counts as the app's only once it has sent its config; anything on a
// port that stays quiet is dropped and the next port tried.

const PORTS = [47219, 47220, 47221];
let socket = null;
let open = false;
let portIndex = 0;
let retrying = null;
// What the app wants: climbing or not, and the sites to keep out of.
let config = { on: false, blocked: [] };
// Pages connected to us, by tab: { port, host, on, zoom }.
const pages = new Map();
// Tabs asked to report, and the window each is showing in.
const measuring = new Map();
const zooms = new Map();
let lastState = "";
let choosing = false, again = false;

function connect() {
  if (socket) return;
  clearTimeout(retrying);
  retrying = null;
  let ws;
  try {
    ws = new WebSocket(`ws://127.0.0.1:${PORTS[portIndex]}/spider`);
  } catch (e) {
    retry();
    return;
  }
  socket = ws;
  ws.onopen = () => {
    // Say hello, but hold everything else until the app's config comes back.
    try { ws.send(JSON.stringify({ type: "hello", v: 2, version: chrome.runtime.getManifest().version })); } catch (e) {}
    setTimeout(() => {
      if (socket !== ws || open) return;
      // Something answered but is not the app: leave it, try the next port.
      ws.onclose = null;
      try { ws.close(); } catch (e) {}
      socket = null;
      portIndex = (portIndex + 1) % PORTS.length;
      if (portIndex !== 0) connect(); else retry();
    }, 1000);
  };
  ws.onmessage = (e) => {
    let m;
    try { m = JSON.parse(e.data); } catch (err) { return; }
    if (m.type === "config") {
      if (!open) { open = true; lastState = ""; }
      config = { on: !!m.on, blocked: Array.isArray(m.blocked) ? m.blocked.map((s) => String(s).toLowerCase()) : [] };
      choose();
    } else if (m.type === "reload") {
      // The app has come with a newer copy of this extension and put it
      // where this one was loaded from: start again from that.
      chrome.runtime.reload();
    }
  };
  ws.onclose = () => {
    socket = null;
    const was = open;
    open = false;
    config = { on: false, blocked: config.blocked };
    choose();
    // Not there: the next of its ports straight away, and round again in
    // a few seconds once all have been tried.
    if (!was) {
      portIndex = (portIndex + 1) % PORTS.length;
      if (portIndex !== 0) { connect(); return; }
    }
    retry();
  };
  ws.onerror = () => {};
}

function retry() {
  if (retrying) return;
  retrying = setTimeout(() => { retrying = null; connect(); }, 3000);
}

function send(m) {
  if (socket && open) {
    try { socket.send(JSON.stringify(m)); } catch (e) {}
  }
}

// The entry on the app's list that keeps a site out, if one does: its own
// name, or one that covers it ("example.com", for "mail.example.com").
function keptOut(host) {
  host = (host || "").toLowerCase().replace(/\.+$/, "");
  return config.blocked.find((b) => host === b || host.endsWith("." + b)) || null;
}

// Which tabs should be reporting: the one showing in each window, unless
// its site is one to keep out of. Every other page is told to stop. The
// app is told how things stand: the windows, which tab is showing in
// each, and which of those are being kept out of.
async function choose() {
  if (choosing) { again = true; return; }
  choosing = true;
  try {
    const want = new Map();
    const state = { type: "state", windows: [], showing: [], keptOut: [] };
    let windows = [];
    if (open && config.on) {
      try { windows = await chrome.windows.getAll({ populate: true }); } catch (e) {}
    }
    for (const w of windows) {
      if (w.state === "minimized") continue;
      const box = { id: w.id, left: w.left, top: w.top, width: w.width, height: w.height, state: w.state, focused: !!w.focused };
      state.windows.push(box);
      const tab = (w.tabs || []).find((t) => t.active);
      const p = tab && pages.get(tab.id);
      if (!p || p.host === null) continue;
      if (keptOut(p.host)) {
        state.keptOut.push([tab.id, w.id]);
      } else {
        want.set(tab.id, box);
        state.showing.push([tab.id, w.id]);
      }
    }
    for (const [tab, p] of pages) {
      const now = want.has(tab);
      if (now) measuring.set(tab, want.get(tab)); else measuring.delete(tab);
      if (now && !zooms.has(tab)) {
        try { zooms.set(tab, await chrome.tabs.getZoom(tab)); } catch (e) { zooms.set(tab, 1); }
      }
      const zoom = zooms.get(tab) || 1;
      if (p.on !== now || (now && p.zoom !== zoom)) {
        p.on = now;
        p.zoom = zoom;
        try { p.port.postMessage({ type: "measure", on: now, zoom }); } catch (e) {}
      }
    }
    if (open) {
      const s = JSON.stringify(state);
      if (s !== lastState) { lastState = s; send(state); }
    }
  } finally {
    choosing = false;
    if (again) { again = false; choose(); }
  }
}

chrome.runtime.onConnect.addListener((port) => {
  if (port.name !== "page" || !port.sender || !port.sender.tab) return;
  const tab = port.sender.tab.id;
  // (Another copy of the page script in the same page — put there again
  // by an update — is told to stop: one to a page.)
  const old = pages.get(tab);
  if (old && old.port !== port && old.on) {
    try { old.port.postMessage({ type: "measure", on: false }); } catch (e) {}
  }
  // (Until it has said which site it is on, it is not asked anything:
  // it may be one to keep out of.)
  pages.set(tab, { port, host: null, on: false, zoom: 0 });
  connect();
  port.onMessage.addListener((m) => {
    if (typeof m !== "object" || !m) return;
    const p = pages.get(tab);
    if (!p || p.port !== port) return;
    if (m.type === "hello") {
      p.host = String(m.host || "");
      choose();
      return;
    }
    const where = measuring.get(tab);
    if (!where || m.type !== "boxes") return;
    send({ ...m, tab, win: where.id, host: p.host || "", zoom: zooms.get(tab) || 1 });
  });
  port.onDisconnect.addListener(() => {
    // (Only when the page's own line goes: another copy's going leaves
    // the page as it is.)
    const p = pages.get(tab);
    if (p && p.port === port) { pages.delete(tab); measuring.delete(tab); }
    choose();
  });
});

// The little window under the toolbar button: is the app there, and is
// this site one it keeps out of? Ticking the box tells the app, which
// keeps the list.
chrome.runtime.onMessage.addListener((m, sender, reply) => {
  if (!m || typeof m !== "object") return;
  if (m.type === "popup") {
    connect();
    const entry = keptOut(m.host);
    reply({ connected: open, on: config.on, keptOut: !!entry, entry, here: pages.has(m.tab) });
  } else if (m.type === "keepOut" && m.host) {
    send({ type: "keepOut", host: String(m.host).toLowerCase(), on: !!m.on });
    reply({ sent: open });
  }
});

chrome.tabs.onActivated.addListener(() => choose());
chrome.tabs.onZoomChange.addListener((z) => { zooms.set(z.tabId, z.newZoomFactor); choose(); });
chrome.tabs.onRemoved.addListener((tab) => { zooms.delete(tab); });
chrome.windows.onBoundsChanged && chrome.windows.onBoundsChanged.addListener(() => choose());
chrome.windows.onFocusChanged.addListener(() => choose());
chrome.windows.onCreated.addListener(() => choose());
chrome.windows.onRemoved.addListener(() => choose());
chrome.runtime.onStartup.addListener(() => connect());
// Just added, or started again from newer files: the pages already open
// have no page script of this one's (a browser only puts it in pages as
// they load), so it is put in them now — no reloading every tab.
async function intoOpenPages() {
  let tabs = [];
  try { tabs = await chrome.tabs.query({ url: ["http://*/*", "https://*/*"] }); } catch (e) {}
  // (All at once: one that cannot take a script — still loading, or a
  // page of the browser's own — does not hold the rest up.)
  await Promise.all(tabs.filter((t) => !t.discarded && t.status !== "unloaded" && !pages.has(t.id)).map((t) =>
    chrome.scripting.executeScript({ target: { tabId: t.id }, files: ["page.js"] }).catch(() => {})));
}
chrome.runtime.onInstalled.addListener((d) => {
  connect();
  if (d.reason === "install" || d.reason === "update") intoOpenPages();
});
connect();
// While the app is there, a word now and then keeps this worker (and the
// line) from being put to sleep — and has another look at the windows, in
// case one moved without a word.
setInterval(() => { if (open) { send({ type: "alive" }); choose(); } }, 20000);
