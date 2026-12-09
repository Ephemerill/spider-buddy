// The toolbar button's little window: whether the app is on the line, and
// a tick box to keep the spider off the site showing.
(async () => {
  const status = document.getElementById("status");
  const dot = document.getElementById("dot");
  const row = document.getElementById("row");
  const keep = document.getElementById("keep");
  let host = "", tabId = -1, entry = null, ticked = 0;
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
      status.textContent = "Spider Buddy isn't running, or Climb Inside Apps is off (Your Mac ▸ Inside Apps).";
    } else if (!s.on) {
      status.textContent = "Connected. Your spider is hidden or in its habitat right now.";
    } else if (s.keptOut) {
      status.textContent = "Connected. Your spider stays off this site.";
    } else if (!s.here) {
      status.textContent = host ? "Connected. Reload this page so your spider can climb it."
                                : "Connected. Your spider can't climb this kind of page.";
    } else {
      status.textContent = "Connected. Your spider can climb on this page.";
    }
    row.hidden = !(connected && host);
    if (host) {
      // (Kept out of by a name that covers it: that is the one to untick.)
      entry = (s && s.entry) || null;
      document.getElementById("keepText").textContent = `Keep the spider off ${entry || host}`;
      // (Leave a just-made tick alone while the app is still catching up.)
      if (Date.now() > ticked) keep.checked = !!(s && s.keptOut);
    }
  }

  keep.addEventListener("change", async () => {
    try { await chrome.runtime.sendMessage({ type: "keepOut", host: keep.checked ? host : (entry || host), on: keep.checked }); } catch (e) {}
    ticked = Date.now() + 1500;
    setTimeout(refresh, 300);
    setTimeout(refresh, 800);
    setTimeout(refresh, 1600);
  });
  refresh();
  setTimeout(refresh, 800);
})();
