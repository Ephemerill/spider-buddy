// Spider Buddy, in the page. While the app on this Mac is climbing this
// page (and only then) it says where the things on it are — the boxes you
// can see: cards, bars, pictures, buttons, the lines between rows — and
// keeps saying so as the page scrolls, so the spider rides along. Where
// things are and how big, never what they are: no text, no addresses,
// nothing typed.
(() => {
  if (window.top !== window) return;

  // What a box is, as the app is told (bits).
  const LINE = 1;     // a line to stand on, not a box to walk round
  const FLOAT = 2;    // stays put (or sticks) while the page scrolls under it
  const MEDIA = 4;    // a picture, a film, a drawing
  const CONTROL = 8;  // a button, a field
  const NOTOP = 16;   // its top is under something else

  const MOST = 90;          // boxes told of at once
  const SMALLEST = 34;      // narrower than this (points) is nothing to stand on

  let port = null;
  let on = false;
  let zoom = 1;
  let observer = null;
  let surveyTimer = null, surveyDue = 0, lastSurvey = 0;
  let frame = 0;
  let beat = null;
  let lastSent = "";
  // How long the last look over the page took (ms): a slow page is looked
  // over less often.
  let cost = 0;
  // How long to wait after the page changes by itself before looking again:
  // longer each time a look finds nothing new (a page that fidgets).
  let patience = 350;
  // Where the page starts inside its window, learnt from the pointer.
  let inset = null;
  // Elements, by the number the app knows them by.
  const ids = new WeakMap();
  let nextId = 1;
  // The boxes last found: { el, kind, edge, radius, clips, float, x, y, sx, sy }
  let boxes = [];

  function connect() {
    try {
      port = chrome.runtime.connect({ name: "page" });
    } catch (e) {
      port = null; // the extension has gone (reloaded, removed)
      return;
    }
    port.onMessage.addListener((m) => {
      if (!m || m.type !== "measure") return;
      if (typeof m.zoom === "number" && m.zoom > 0 && m.zoom !== zoom) { zoom = m.zoom; inset = null; lastSent = ""; }
      setOn(!!m.on);
      if (on) soon(0);
    });
    port.onDisconnect.addListener(() => {
      port = null;
      setOn(false);
      // The go-between sleeps now and then; call it back up.
      setTimeout(() => { if (!port && chrome.runtime && chrome.runtime.id) connect(); }, 2000);
    });
    post({ type: "hello", host: location.hostname });
  }

  function post(m) {
    if (!port) return;
    try { port.postMessage(m); } catch (e) {}
  }

  const passive = { capture: true, passive: true };

  // Pinched in (the page magnified under the fingers, not zoomed): nothing
  // on it is where the page thinks it is, so nothing is told of till it
  // is let go again.
  const pinched = () => { const vv = window.visualViewport; return !!vv && Math.abs(vv.scale - 1) > 0.02; };
  function onView() {
    if (pinched()) measure(); else { lastSent = ""; soon(0); }
  }

  function setOn(v) {
    if (v === on) return;
    on = v;
    if (on) {
      window.addEventListener("scroll", onScroll, passive);
      window.addEventListener("resize", onResize, { passive: true });
      // (Pointer events keep the fractions a mouse event rounds off.)
      window.addEventListener("pointermove", onPointer, passive);
      window.addEventListener("pointerup", onClick, passive);
      // (A picture loading says so to the document; the window never hears.)
      document.addEventListener("load", onLoad, passive);
      if (window.visualViewport) {
        window.visualViewport.addEventListener("resize", onView);
        window.visualViewport.addEventListener("scroll", onView);
      }
      window.addEventListener("transitionend", onLoad, passive);
      document.addEventListener("visibilitychange", onShown);
      document.addEventListener("fullscreenchange", onShown);
      observer = new MutationObserver(onMutation);
      observer.observe(document.documentElement, {
        childList: true, subtree: true, attributes: true,
        attributeFilter: ["class", "style", "hidden", "open", "aria-expanded", "aria-hidden", "aria-selected"],
      });
      beat = setInterval(measure, 1000);
      lastSent = "";
      soon(0);
    } else {
      window.removeEventListener("scroll", onScroll, passive);
      window.removeEventListener("resize", onResize);
      window.removeEventListener("pointermove", onPointer, passive);
      window.removeEventListener("pointerup", onClick, passive);
      document.removeEventListener("load", onLoad, passive);
      if (window.visualViewport) {
        window.visualViewport.removeEventListener("resize", onView);
        window.visualViewport.removeEventListener("scroll", onView);
      }
      window.removeEventListener("transitionend", onLoad, passive);
      document.removeEventListener("visibilitychange", onShown);
      document.removeEventListener("fullscreenchange", onShown);
      if (observer) observer.disconnect();
      observer = null;
      clearTimeout(surveyTimer);
      surveyTimer = null;
      clearInterval(beat);
      beat = null;
      boxes = [];
    }
  }

  // MARK: When to look

  // A fresh look at the page in `delay` ms (but never more than three or so
  // a second); an earlier one already on its way stands.
  function soon(delay) {
    if (!on) return;
    const now = performance.now();
    const due = Math.max(now + delay, lastSurvey + Math.max(300, cost * 12));
    if (surveyTimer && surveyDue <= due) return;
    clearTimeout(surveyTimer);
    surveyDue = due;
    surveyTimer = setTimeout(() => { surveyTimer = null; survey(); }, Math.max(0, due - now));
  }

  // A scroll: everything is measured again on the next frame (the boxes
  // already known — cheap), and the page looked over afresh a few times a
  // second while it goes on, for what has come into view.
  function onScroll() {
    if (!frame) frame = requestAnimationFrame(() => { frame = 0; measure(); });
    patience = 350;
    soon(140);
  }

  function onResize() { inset = null; soon(200); }
  function onLoad() { soon(250); }
  function onShown() { lastSent = ""; soon(0); }
  function onMutation() { soon(patience); }

  function onClick() {
    patience = 350;
    soon(250);
    setTimeout(() => soon(0), 1200);
  }

  // The pointer over the page: where it is on the screen and where on the
  // page, which together say exactly where the page starts in its window
  // (past a sidebar, under the bars).
  function onPointer(e) {
    if (!e.isTrusted || pinched()) return;
    const ix = Math.round((e.screenX - window.screenX - e.clientX * zoom) * 2) / 2;
    const iy = Math.round((e.screenY - window.screenY - e.clientY * zoom) * 2) / 2;
    if (ix < -2 || iy < -2 || ix > window.outerWidth || iy > window.outerHeight) return;
    if (inset && Math.abs(inset[0] - ix) <= Math.max(1, zoom) && Math.abs(inset[1] - iy) <= Math.max(1, zoom)) return;
    inset = [ix, iy];
    if (!frame) frame = requestAnimationFrame(() => { frame = 0; measure(); });
  }

  // MARK: Looking the page over

  const parentOf = (el) => el.parentElement || (el.parentNode instanceof ShadowRoot ? el.parentNode.host : null);
  const isTop = (el) => !el || el === document.documentElement || el === document.body;

  function hit(x, y) {
    let el = document.elementFromPoint(x, y);
    for (let n = 0; el && el.shadowRoot && n < 8; n++) {
      const inner = el.shadowRoot.elementFromPoint(x, y);
      if (!inner || inner === el) break;
      el = inner;
    }
    return el;
  }

  function inside(el, x, y) {
    let h = hit(x, y);
    for (let n = 0; h && n < 60; n++) {
      if (h === el) return true;
      h = parentOf(h);
    }
    return false;
  }

  function color(s) {
    if (!s || s === "transparent") return null;
    const m = s.match(/^rgba?\(([\d.]+)[, ]+([\d.]+)[, ]+([\d.]+)(?:[,/ ]+([\d.]+%?))?\)/);
    if (m) {
      let a = m[4] === undefined ? 1 : parseFloat(m[4]);
      if (m[4] && m[4].endsWith("%")) a /= 100;
      return a < 0.02 ? null : [+m[1], +m[2], +m[3], a];
    }
    const c = s.match(/^color\(srgb ([\d.]+) ([\d.]+) ([\d.]+)(?: \/ ([\d.]+))?\)/);
    if (c) {
      const a = c[4] === undefined ? 1 : +c[4];
      return a < 0.02 ? null : [c[1] * 255, c[2] * 255, c[3] * 255, a];
    }
    // Some other way of writing a colour (oklch, lab, display-p3…): the
    // browser is asked what it comes to, by painting a dot of it.
    let v = odd.get(s);
    if (v === undefined) {
      v = [128, 128, 128, 1];
      try {
        if (!dot) dot = new OffscreenCanvas(1, 1).getContext("2d", { willReadFrequently: true });
        dot.clearRect(0, 0, 1, 1);
        dot.fillStyle = "#000";
        dot.fillStyle = s;
        dot.fillRect(0, 0, 1, 1);
        // (Read back as painted: its colour as it is, and how solid.)
        const d = dot.getImageData(0, 0, 1, 1).data;
        const a = d[3] / 255;
        v = a < 0.02 ? null : [d[0], d[1], d[2], a];
      } catch (e) {}
      if (odd.size > 400) odd.clear();
      odd.set(s, v);
    }
    return v;
  }
  const odd = new Map();
  let dot = null;

  const over = (c, b) => [0, 1, 2].map((i) => c[i] * c[3] + b[i] * (1 - c[3]));
  const apart = (a, b) => Math.abs(a[0] - b[0]) + Math.abs(a[1] - b[1]) + Math.abs(a[2] - b[2]);

  // A ledge has to be seen to be stood on: something whose edge is the
  // colour of what is round it, near enough, looks like thin air under the
  // spider's feet. How far a colour laid over what is behind it stands out
  // from it (0 not at all, 765 black on white) — and how far it has to: a
  // filled shape less than a thin line, a soft shadow most of all.
  const FILL = 24, RULE = 34, SHADE = 44;
  const WHITE = [255, 255, 255], BLACK = [0, 0, 0];
  function stands(c, up) {
    if (!c) return 0;
    if (up.plain) return apart(over(c, up.bg), up.bg);
    // Over a picture there is no telling what is behind it: as it would
    // over white and over black, half and half.
    return (apart(over(c, WHITE), WHITE) + apart(over(c, BLACK), BLACK)) / 2;
  }

  function line(width, style, col, up) {
    const w = parseFloat(width);
    return w >= 0.5 && style !== "none" && style !== "hidden" && stands(color(col), up) >= (w >= 2 ? FILL : RULE);
  }

  // Shadows: one cast outward makes a box of it; one drawn just inside the
  // top or bottom is a line across (how many lists rule their rows).
  function shadow(s, up) {
    if (!s || s === "none") return 0;
    let out = 0;
    for (const part of s.split(/,(?![^(]*\))/)) {
      const col = color((part.match(/((?:rgba?|color|oklch|oklab|lab|lch|hsla?|hwb)\([^)]*\))/) || [])[1]);
      if (!col) continue;
      const n = (part.replace(/((?:rgba?|color|oklch|oklab|lab|lch|hsla?|hwb)\([^)]*\))/, "").match(/-?[\d.]+px/g) || []).map(parseFloat);
      if (/inset/.test(part)) {
        if (stands(col, up) < RULE) continue;
        if (n.length >= 2 && n[0] === 0 && Math.abs(n[1]) >= 0.5 && Math.abs(n[1]) <= 3 && !(n[2] > 1)) out |= n[1] < 0 ? 4 : 2;
        else if (n.length >= 4 && n[3] >= 0.5 && n[3] <= 3) out |= 1;
      } else {
        // (Blurred, it is fainter than its colour says; with nowhere to
        // fall — no offset, blur or spread — it is not there at all.)
        const blur = n[2] || 0, reach = Math.abs(n[0] || 0) + Math.abs(n[1] || 0) + blur + Math.max(n[3] || 0, 0);
        if (reach < 0.5) continue;
        if (stands([col[0], col[1], col[2], col[3] * (blur > 0.5 ? 0.6 : 1)], up) >= SHADE) out |= 1;
      }
    }
    return out;
  }

  const MEDIA_TAGS = new Set(["IMG", "VIDEO", "CANVAS", "IFRAME", "EMBED", "OBJECT", "PICTURE"]);
  const CONTROL_TAGS = new Set(["BUTTON", "INPUT", "SELECT", "TEXTAREA"]);

  // The page looked over: a grid of points across the window, whatever is
  // showing at each, and everything that holds it — so only what can be
  // seen is ever considered. Of those, the ones that look like something:
  // a colour of their own, an outline, a shadow, a picture.
  function survey() {
    if (!on) return;
    lastSurvey = performance.now();
    const began = lastSurvey;
    const W = window.innerWidth, H = window.innerHeight;
    if (document.hidden || document.fullscreenElement || pinched()) {
      boxes = [];
      send(document.fullscreenElement ? "film" : "hidden");
      return;
    }
    const small = SMALLEST / zoom;
    const memo = new Map();
    const rootCol = color(getComputedStyle(document.body || document.documentElement).backgroundColor)
      || color(getComputedStyle(document.documentElement).backgroundColor)
      // (A page with no colour of its own is the browser's: dark, where
      // the page says it can be and the Mac is.)
      || (/dark/.test(getComputedStyle(document.documentElement).colorScheme) && window.matchMedia("(prefers-color-scheme: dark)").matches
          ? [18, 18, 18, 1] : [255, 255, 255, 1]);
    const pictured = (el) => !!el && getComputedStyle(el).backgroundImage !== "none";
    const ROOT = { clips: [], float: false, fixed: false, sticky: false, faint: false, bg: over(rootCol, [255, 255, 255]),
                   plain: !pictured(document.body) && !pictured(document.documentElement) };

    // What holds for an element's contents: what clips them, whether they
    // stay put, and the colour behind them.
    function info(el) {
      if (isTop(el)) return ROOT;
      let i = memo.get(el);
      if (i) return i;
      const p = info(parentOf(el));
      const cs = getComputedStyle(el);
      const pos = cs.position;
      const fixed = p.fixed || pos === "fixed";
      const float = p.float || pos === "fixed" || pos === "sticky";
      const sticky = p.sticky || pos === "sticky";
      // (Faded out, or in something that is: not there to be seen.)
      const faint = p.faint || +cs.opacity < 0.2;
      let clips = pos === "fixed" ? [] : p.clips;
      if (cs.overflowX !== "visible" || cs.overflowY !== "visible") clips = clips.concat(el);
      const c = color(cs.backgroundColor);
      const pictured = cs.backgroundImage !== "none";
      const bg = c && c[3] >= 0.5 ? over(c, p.bg) : p.bg;
      // (`outer`: what clips the element itself — nothing but the window,
      // for one that stays put.)
      i = { cs, clips, outer: pos === "fixed" ? [] : p.clips, float, fixed, sticky, faint, bg,
            plain: pictured ? false : (c && c[3] >= 0.9 ? true : p.plain), c, pictured, up: p };
      memo.set(el, i);
      return i;
    }

    // What an element looks like: 0 nothing, else a kind — with `edge`
    // "t" or "b" for a line along its top or bottom only.
    function looks(el, i, r) {
      const cs = i.cs;
      const tag = el.tagName;
      if (cs.visibility === "hidden" || cs.display === "contents" || i.faint) return null;
      if (MEDIA_TAGS.has(tag)) return r.height >= 20 ? { kind: MEDIA } : null;
      if (tag === "svg" || tag === "SVG") return r.width >= 64 && r.height >= 64 ? { kind: MEDIA } : null;
      const control = CONTROL_TAGS.has(tag) || el.getAttribute("role") === "button";
      const k = control ? CONTROL : 0;
      const up = i.up;
      // An outline round it, or a shadow under it, that can be seen: a box
      // whatever is next to it.
      const t = line(cs.borderTopWidth, cs.borderTopStyle, cs.borderTopColor, up);
      const b = line(cs.borderBottomWidth, cs.borderBottomStyle, cs.borderBottomColor, up);
      const l = line(cs.borderLeftWidth, cs.borderLeftStyle, cs.borderLeftColor, up);
      const rt = line(cs.borderRightWidth, cs.borderRightStyle, cs.borderRightColor, up);
      if (t && b && (l || rt)) return { kind: k };
      const sh = shadow(cs.boxShadow, up);
      if (sh & 1) return { kind: k };
      if (cs.outlineStyle !== "none" && parseFloat(cs.outlineWidth) >= 1 && stands(color(cs.outlineColor), up) >= RULE) return { kind: k };
      // A colour of its own, standing out from what is behind it (`fill`:
      // by that alone, so its top still has to stand out from whatever
      // is just above it).
      // (A rule of its own along its top is an edge whatever is above.)
      if (i.c && stands(i.c, up) >= FILL) return { kind: k, fill: up.plain && !t && !(sh & 2) ? over(i.c, up.bg) : null };
      if (i.pictured && r.height >= 20 && r.width >= 48) return { kind: k };
      if (cs.backdropFilter && cs.backdropFilter !== "none" && !up.plain) return { kind: k };
      if (t || (sh & 2)) return { kind: LINE, edge: "t" };
      if (b || (sh & 4)) return { kind: LINE, edge: "b" };
      if (tag === "HR" && stands(i.c || color(cs.color), up) >= RULE) return { kind: LINE, edge: "t" };
      // (A slider, which the browser draws with no border or fill to go
      // by. Any other control with nothing to see about it is no ledge.)
      if (tag === "INPUT" && el.type === "range" && cs.appearance !== "none" && cs.appearance !== "" && r.height >= 16) return { kind: CONTROL };
      return null;
    }

    const found = [];
    const seen = new Set();
    const old = new Map(boxes.map((b) => [b.el, b]));
    const consider = (el) => {
      const r = el.getBoundingClientRect();
      if (r.width < small || r.height < 1 || r.bottom <= 0 || r.top >= H || r.right <= 0 || r.left >= W) return;
      if (r.width >= W * 0.985 && r.height >= H * 0.985) return;   // the page itself
      const i = info(el);
      const what = looks(el, i, r);
      if (!what) return;
      if (!(what.kind & LINE) && r.height < 12) { what.kind |= LINE; what.edge = "t"; }
      found.push({ el, r, i, kind: what.kind | (i.float ? FLOAT : 0), edge: what.edge || "", fill: what.fill || null });
    };
    const stepX = Math.max(28, W / 38), stepY = Math.max(24, H / 30);
    for (let y = stepY / 2; y < H; y += stepY) {
      for (let x = stepX / 2; x < W; x += stepX) {
        // Whatever is on top there, and all that holds it…
        for (let el = hit(x, y), n = 0; el && !isTop(el) && n < 80; el = parentOf(el), n++) {
          if (seen.has(el)) break;
          seen.add(el);
          consider(el);
        }
      }
    }
    // What was told of last time and missed by the grid this time (a thin
    // thing between two of its points) is looked at again, not dropped.
    for (const b of boxes) {
      if (seen.has(b.el) || !b.el.isConnected || isTop(b.el)) continue;
      seen.add(b.el);
      consider(b.el);
    }
    // Pictures are often under something see-through that takes their
    // clicks (and so are never what is "there" at a point): they are
    // looked for by name.
    let pictures = 0;
    for (const el of document.querySelectorAll("img, video, canvas, iframe")) {
      if (seen.has(el)) continue;
      const r = el.getBoundingClientRect();
      if (r.width < small || r.height < 20 || r.bottom <= 0 || r.top >= H || r.right <= 0 || r.left >= W) continue;
      seen.add(el);
      consider(el);
      if (++pictures >= 200) break;
    }

    // Whether something has a look of its own that would hide what is
    // under it.
    const solids = new Map();
    const solid = (el) => {
      if (isTop(el)) return false;
      let v = solids.get(el);
      if (v === undefined) {
        const what = looks(el, info(el), el.getBoundingClientRect());
        v = !!what && !(what.kind & LINE);
        solids.set(el, v);
      }
      return v;
    };
    // Whether an element is what shows at a point: on top there, or under
    // nothing but its own contents and things with no look of their own.
    const shows = (el, x, y) => {
      if (inside(el, x, y)) return true;
      for (const s of document.elementsFromPoint(x, y)) {
        if (s === el) return true;
        if (el.contains(s)) continue;
        // (Down to what holds it with nothing in the way: it is there,
        // even if it takes no clicks itself and so is not listed.)
        if (s.contains(el)) return true;
        if (solid(s)) return false;
      }
      return false;
    };

    // The same box found twice (something wrapped in something its own
    // size): once will do — and the one told of last time, if either was,
    // so that a box keeps its name from one look to the next (whatever is
    // standing on it is standing on that name).
    const first = new Map();
    for (const f of found) {
      const r = f.r;
      const y = f.edge === "b" ? r.bottom : r.top;
      const key = (f.kind & LINE)
        ? `l${Math.round(r.left / 4)},${Math.round(y / 3)},${Math.round(r.width / 4)}`
        : `b${Math.round(r.left / 3)},${Math.round(r.top / 3)},${Math.round(r.width / 3)},${Math.round(r.height / 3)}`;
      const had = first.get(key);
      if (!had || (old.has(f.el) && !old.has(had.el))) first.set(key, f);
    }
    const kept = [];
    for (const f of first.values()) {
      const r = f.r;
      // Is its top showing (what there is of it in view), or under
      // something — and if under something, is any of it showing?
      const cl = clipOf(f.i.outer, W, H);
      const vx0 = Math.max(r.left, cl[0]) + 3, vx1 = Math.min(r.right, cl[0] + cl[2]) - 3;
      if (vx1 - vx0 < small * 0.6) continue;
      const vy0 = Math.max(r.top, cl[1], 0), vy1 = Math.min(r.bottom, cl[1] + cl[3], H);
      if (vy1 - vy0 < 0.5 && !(f.kind & LINE)) continue;
      const across = (py) => [0.2, 0.5, 0.8].some((q) => shows(f.el, vx0 + (vx1 - vx0) * q, py));
      const py = f.edge === "b" ? Math.max(r.bottom - 2, r.top) : Math.min(vy0 + 2, r.bottom - 0.5);
      if (py < 0 || py >= H) { if (f.kind & LINE) continue; }
      else if (!across(py)) {
        if ((f.kind & LINE) || vy1 - vy0 < 10 || !across((vy0 + vy1) / 2)) continue;
        f.kind |= NOTOP;
      } else if (f.fill && r.top - 3 >= Math.max(cl[1], 0)) {
        // A box by its colour alone, with something just as much that
        // colour right above it (one white card on top of another): its
        // top is no edge anyone could see.
        // (Looked at right above it and a little higher: a gap of a
        // pixel or two between two cards is an edge. So is a rule along
        // the bottom of whatever is above, and so is a picture.)
        let same = 0;
        for (const q of [0.2, 0.5, 0.8]) {
          const px = vx0 + (vx1 - vx0) * q;
          const like = (yy) => {
            const a = hit(px, yy);
            if (!a || a === f.el || f.el.contains(a)) return false;
            const ai = info(a);
            if (!ai.plain || ai.pictured || MEDIA_TAGS.has(a.tagName) || apart(ai.bg, f.fill) >= FILL) return false;
            if (ai.cs && (line(ai.cs.borderBottomWidth, ai.cs.borderBottomStyle, ai.cs.borderBottomColor, ai.up)
                          || (shadow(ai.cs.boxShadow, ai.up) & 4))) return false;
            return true;
          };
          if (like(r.top - 1) && like(r.top - 3)) same++;
        }
        if (same >= 2) f.kind |= NOTOP;
      }
      f.size = (vx1 - vx0) * Math.min(Math.max(Math.min(r.bottom, H) - Math.max(r.top, 0), 0) + 40, 260)
        * ((f.kind & LINE) ? 0.45 : 1) * (old.has(f.el) ? 1.5 : 1);
      kept.push(f);
    }
    kept.sort((a, b) => b.size - a.size);
    kept.length = Math.min(kept.length, MOST);

    boxes = kept.map((f) => {
      const was = old.get(f.el);
      return {
        el: f.el, kind: f.kind, edge: f.edge,
        radius: Math.min(parseFloat(f.i.cs.borderTopLeftRadius) || 0, f.r.width / 2, f.r.height / 2),
        clips: f.i.outer, float: f.i.float, fixed: f.i.fixed, sticky: f.i.sticky,
        x: was ? was.x : null, y: was ? was.y : null, sx: was ? was.sx : 0, sy: was ? was.sy : 0,
      };
    });
    const said = lastSent;
    cost = performance.now() - began;
    measure();
    // A page that keeps changing without anything moving is looked at less
    // and less often.
    patience = lastSent === said ? Math.min(patience * 1.6, 3000) : 350;
  }

  // The part of the window something shows in: the window, cut down by
  // each thing round it that clips what is in it.
  function clipOf(clips, W, H, cache) {
    let x0 = 0, y0 = 0, x1 = W, y1 = H;
    for (const c of clips) {
      let r = cache && cache.get(c);
      if (!r) {
        const b = c.getBoundingClientRect();
        r = [b.left + c.clientLeft, b.top + c.clientTop, c.clientWidth || b.width, c.clientHeight || b.height];
        if (cache) cache.set(c, r);
      }
      x0 = Math.max(x0, r[0]); y0 = Math.max(y0, r[1]);
      x1 = Math.min(x1, r[0] + r[2]); y1 = Math.min(y1, r[1] + r[3]);
    }
    return [x0, y0, Math.max(0, x1 - x0), Math.max(0, y1 - y0)];
  }

  // How far everything round a box has scrolled, all told.
  function scrolled(b) {
    let x = b.fixed ? 0 : window.scrollX, y = b.fixed ? 0 : window.scrollY;
    for (const c of b.clips) { x += c.scrollLeft; y += c.scrollTop; }
    return [x, y];
  }

  const r1 = (v) => Math.round(v * 10) / 10;

  // Where the known boxes are now. An element that has gone somewhere a
  // scroll does not account for (a list reusing its rows for new ones, a
  // page laid out afresh) is a new box as far as the app is concerned:
  // nothing standing on the old one is carried off with it.
  function measure() {
    if (!on) return;
    if (document.hidden) { send("hidden"); return; }
    if (pinched()) { boxes = []; send("hidden"); return; }
    if (document.fullscreenElement) { boxes = []; send("film"); return; }
    const W = window.innerWidth, H = window.innerHeight;
    const cache = new Map();
    const out = [];
    const live = [];
    for (const b of boxes) {
      const el = b.el;
      if (!el.isConnected) continue;
      const r = el.getBoundingClientRect();
      if (r.width < 1 || r.height < 0.5) continue;
      live.push(b);
      const s = scrolled(b);
      let id = ids.get(el);
      if (id !== undefined && b.x !== null && !b.sticky) {
        // (Gone somewhere on the screen, and not where the scroll would
        // have taken it. A scroll that moved nothing — the browser keeping
        // the page still while something above it grew — is no move.)
        const px = b.x - (s[0] - b.sx), py = b.y - (s[1] - b.sy);
        const jumped = Math.abs(r.left - b.x) > 160 || Math.abs(r.top - b.y) > 160;
        if (jumped && (Math.abs(r.left - px) > 160 || Math.abs(r.top - py) > 160)) id = undefined;
      }
      if (id === undefined) { id = nextId++; ids.set(el, id); }
      b.x = r.left; b.y = r.top; b.sx = s[0]; b.sy = s[1];
      const c = clipOf(b.clips, W, H, cache);
      if (c[2] < 4 || c[3] < 2) continue;
      let y = r.top, h = r.height;
      if (b.kind & LINE) { y = b.edge === "b" ? r.bottom - 1 : r.top; h = 1; }
      if (r.right < c[0] - 40 || r.left > c[0] + c[2] + 40 || y + h < c[1] - 40 || y > c[1] + c[3] + 40) continue;
      out.push([id, r1(r.left), r1(y), r1(r.width), r1(h), b.kind, r1(b.radius), r1(c[0]), r1(c[1]), r1(c[2]), r1(c[3])]);
    }
    boxes = live;
    send(null, out);
  }

  function send(why, list) {
    const m = {
      type: "boxes",
      v: { w: window.innerWidth, h: window.innerHeight, ow: window.outerWidth, oh: window.outerHeight,
           dpr: window.devicePixelRatio, inset },
      b: list || [],
    };
    if (why) m.why = why;
    const s = JSON.stringify(m);
    if (s === lastSent) return;
    lastSent = s;
    m.ms = Math.round(cost);
    post(m);
  }

  // (A page the browser is making ready ahead of time, behind the one
  // showing, says nothing until it is the one showing.)
  if (document.prerendering) document.addEventListener("prerenderingchange", connect, { once: true });
  else connect();
})();
