// The toolbar button's little window: whether the app is on the line, and
// a tick box to keep the spider off the site showing.
(async () => {
  const status = document.getElementById("status");
  const dot = document.getElementById("dot");
  const row = document.getElementById("row");
  const keep = document.getElementById("keep");
  let host = "", tabId = -1, entry = null;
  try {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    if (tab) tabId = tab.id;
    if (tab && tab.url && /^https?:/.test(tab.url)) host = new URL(tab.url).hostname;
  } catch (e) {}

  async function refresh() {
    let s = null;
    try { s = await chrome.runtime.sendMessage({ type: "popup", host, tab: tabId }); } catch (e) {}
    const connected = !!(s && s.connected);
    dot.classList.toggle("on", connected && s.on);
    if (!connected) {
      status.textContent = "The Spider Buddy app isn't running on this Mac, or Climb Inside Apps is turned off in it (Your Mac ▸ Inside Apps).";
    } else if (!s.on) {
      status.textContent = "Connected. Your spider is away just now (hidden, or in its habitat).";
    } else if (s.keptOut) {
      status.textContent = "Connected. Your spider keeps out of this site.";
    } else if (!s.here) {
      status.textContent = host ? "Connected. Reload this page once and your spider can climb it."
                                : "Connected. Your spider can't climb this kind of page.";
    } else {
      status.textContent = "Connected. Your spider can climb about on this page.";
    }
    row.hidden = !(connected && host);
    if (host) {
      // (Kept out of by a name that covers it: that is the one to untick.)
      entry = (s && s.entry) || null;
      document.getElementById("keepText").textContent = `Keep the spider off ${entry || host}`;
      keep.checked = !!(s && s.keptOut);
    }
  }

  keep.addEventListener("change", async () => {
    try { await chrome.runtime.sendMessage({ type: "keepOut", host: keep.checked ? host : (entry || host), on: keep.checked }); } catch (e) {}
    setTimeout(refresh, 300);
  });
  refresh();
  setTimeout(refresh, 800);
})();
