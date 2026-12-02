import AppKit
import CoreGraphics
import QuartzCore

// MARK: - Climbing inside apps
//
// A window is more than its four edges: there are things in it — cards and
// bars and pictures on a web page, the panes and buttons and rows of an
// app — and, if you let it, the spider climbs about on those too. The
// watcher here picks the windows (the few in front that can be seen, of
// apps you have not said to keep out of), finds out what is in each, and
// hands the map ledges along them (see ContentLayout.swift), each with a
// name that lasts as long as the thing does — so a spider standing on one
// stays on it as the page scrolls under the pointer.
//
// What is in a window comes from one of two places:
//
//   · a browser's page, from the Spider Buddy extension added to that
//     browser (PageBridge.swift): the boxes on the page, measured by the
//     page itself and sent again every frame it scrolls;
//   · any other app, from the account every app gives of its windows for
//     VoiceOver's sake (AppReader.swift), read every few seconds, after a
//     click, and — many times a second — while it scrolls.
//
// Neither reads anything: where things are and how big, never what they
// say. The extension also names the site, so the sites you say to keep
// out of are kept out of; a page on one of them is never asked anything.

final class ContentWatcher {
    /// Climbing inside apps at all (the setting).
    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled { bridge.start() } else { bridge.stop(); forget() }
            bridge.configure(on: enabled && !paused, blocked: blockedSites)
        }
    }
    /// The browser extension's line (see PageBridge.swift).
    let bridge = PageBridge()
    private let reader = AppReader()

    /// Apps to keep out of, by bundle identifier.
    var blockedApps: Set<String> = [] {
        didSet {
            guard blockedApps != oldValue else { return }
            let out = sites.filter { blockedApps.contains($0.value.window.bundleID ?? "") }
            let gone = out.map(\.key)
            for id in gone { drop(id) }
            // (And whatever was switched on in them to read them, off.)
            // (Also any of them running but not being climbed just now: covered,
            // minimized, on another Space; they may have been read earlier.)
            var pids = Set(out.values.map(\.window.pid))
            for id in blockedApps.subtracting(oldValue) {
                for a in NSRunningApplication.runningApplications(withBundleIdentifier: id) { pids.insert(a.processIdentifier) }
            }
            reader.restore(pids)
            if !gone.isEmpty { changed(settled: true) }
        }
    }
    /// Sites to keep out of: a name ("mail.google.com") and everything
    /// under it.
    var blockedSites: [String] = [] {
        didSet { if blockedSites != oldValue { bridge.configure(on: enabled && !paused, blocked: blockedSites) } }
    }

    /// In the tank, hidden or put away: not looking at anything for now
    /// (and the extension is told, so no page goes on measuring itself for
    /// nobody).
    var paused = false {
        didSet { if paused != oldValue { bridge.configure(on: enabled && !paused, blocked: blockedSites) } }
    }
    /// How big the spider is: it needs room to fit.
    var scale: CGFloat = 0.95 {
        didSet { if scale != oldValue, !sites.isEmpty { changed(settled: true) } }
    }
    /// The height of its body line off an edge (the map's `standoff`).
    var standoff: CGFloat = 22
    /// Taking it easy (Low Power Mode): apps are read less often.
    var lowPower = false
    /// The ledges have changed — a different shape under the spider
    /// (`settled`, when it re-reads its footing), or only carried along by
    /// a scroll or a window moved.
    var onChange: ((_ settled: Bool) -> Void)?
    /// Something the menu says has changed: a browser's extension came on
    /// the line, leave was given, a different app is in front.
    var onStatus: (() -> Void)?
    /// From the extension's own little window: keep out of a site, or stop
    /// keeping out of it.
    var onKeepOut: ((String, Bool) -> Void)? {
        get { bridge.onKeepOut }
        set { bridge.onKeepOut = newValue }
    }
    /// Boxes that kept their shape and went somewhere else at the last
    /// change that was `settled` — how far each went, by its ledge's name:
    /// whatever is on one goes along with it.
    private(set) var moved: [String: V2] = [:]
    /// SPIDER_PAGE_LOG=1: what it finds, as it finds it (stderr).
    var log = ProcessInfo.processInfo.environment["SPIDER_PAGE_LOG"] == "1"

    /// Where a window's boxes come from.
    private enum Source: Equatable {
        /// Nowhere (yet): a browser without the extension, an app it has
        /// no leave to ask.
        case nothing
        case page(PageBridge.Key)
        case app
    }

    /// One of a browser's windows, as the extension on a line numbers them.
    private struct Bound: Hashable {
        var line: Int
        var id: Int
    }

    /// A window it is climbing inside, and what it has found there.
    private struct Site {
        var window: TrackedWindow
        /// It has a full-screen Space to itself.
        var taken: Bool
        /// The screen it fills (full screen, or maximized), if it does.
        var screen: CGRect?
        var source: Source = .nothing
        /// A browser's window: which of the browser's own windows it is
        /// (as the extension numbers them), once that is known.
        var browser: Bound?
        var boxes: [ContentBox] = []
        /// An app: its boxes were checked against a picture of the window
        /// (see AppReader.swift), not only taken at their word.
        var seen = false
        /// A page: its site. Something on it has gone full screen (a film).
        var host: String?
        var film = false
        /// An app: when it is next to be read, whether a reading is under
        /// way, and the last scroll over it.
        var dueAt: CFTimeInterval = 0
        var busy = false
        var lastScroll: CFTimeInterval = -100
        var lastFollow: CFTimeInterval = -100
        var readAfterScroll = false
        /// Readings in a row that found nothing new: it is read less and
        /// less often while nothing in it changes.
        var same = 0
        /// The boxes (by key) that were laid out as ledges last time.
        var laid: Set<Int> = []

        /// An app with a full-screen Space to itself may be showing a film
        /// — its buttons still there by its own account, though faded out
        /// of sight. Unless its boxes were seen to be there in a picture,
        /// it is left alone: a film to sit and watch, as it always was.
        var mayBeFilm: Bool { source == .app && taken && !window.maximized && !seen }
    }

    private var sites: [CGWindowID: Site] = [:]
    /// Where the page starts in each browser window, as the pointer last
    /// showed, and how much of the window was not page then.
    private var learnt: [Bound: (inset: CGPoint, bars: CGSize)] = [:]
    /// The windows as last seen, front first: to tell whether a scroll or a
    /// click went to a window being climbed (and not to one over it).
    private var windowsFront: [TrackedWindow] = []
    private var trusted = false
    private var trustAsked: CFTimeInterval = -100
    /// Browsers in sight that the extension could be added to and has not
    /// been; whether there is an app in sight it has no leave to read.
    private var bareBrowsers: [String] = []
    private var unreadApps = false
    private var statusWas = ""

    /// The most windows climbed inside at once: the few in front.
    private static let most = 4
    /// A scroll is over when nothing has come for this long (momentum
    /// comes as events too).
    private static let scrollQuiet: CFTimeInterval = 0.3

    init() {
        bridge.onBoxes = { [weak self] key in
            guard let self else { return }
            for (id, s) in self.sites where s.source == .page(key) { self.readPage(id) }
        }
        bridge.onState = { [weak self] in
            guard let self else { return }
            self.learnt = self.learnt.filter { b in self.bridge.windows[b.key.line]?.contains { $0.id == b.key.id } ?? false }
            var any = false
            for id in Array(self.sites.keys) where self.resolve(id) { any = true }
            if any { self.changed(settled: true) }
            self.status()
        }
        bridge.onConnection = { [weak self] in
            self?.say("extension: \(self?.bridge.connected == true ? "on the line" : "gone")")
            self?.status()
        }
    }

    // MARK: Which windows

    /// The windows as the tracker sees them (front first), the full-screen
    /// ones, and the screens (frame, visible frame): which to climb inside.
    func update(windows: [TrackedWindow], taken: [TrackedWindow], screens: [(frame: CGRect, visible: CGRect)],
                now: CFTimeInterval = CACurrentMediaTime()) {
        windowsFront = windows
        guard enabled else { return }
        var chosen: [(w: TrackedWindow, taken: Bool, screen: CGRect?)] = []
        var browsers: [String] = []
        var apps = false
        func consider(_ w: TrackedWindow, taken: Bool) {
            guard let bundle = w.bundleID, !blockedApps.contains(bundle), w.pid != ProcessInfo.processInfo.processIdentifier,
                  !w.widget else { return }
            let screen = taken ? (screens.first { $0.frame.intersects(w.frame) }?.frame)
                               : screens.first { WindowTracker.fills(w.frame, visible: $0.visible) }?.frame
            chosen.append((w, taken, screen))
        }
        for w in taken { consider(w, taken: true) }
        var over: [CGRect] = []
        for w in windows {
            defer { over.append(w.frame) }
            guard chosen.count < ContentWatcher.most, w.frame.width >= 320, w.frame.height >= 220,
                  ContentWatcher.share(of: w.frame, clearOf: over) >= 0.35 else { continue }
            consider(w, taken: false)
        }
        if chosen.count > ContentWatcher.most { chosen.removeLast(chosen.count - ContentWatcher.most) }

        var structure = false, moves = false
        let ids = Set(chosen.map(\.w.id))
        for id in Array(sites.keys) where !ids.contains(id) {
            if !(sites[id]?.boxes.isEmpty ?? true) { structure = true }
            say("window \(id) gone")
            drop(id)
        }
        for c in chosen {
            let id = c.w.id
            if var s = sites[id] {
                let resized = abs(c.w.frame.width - s.window.frame.width) > 0.5 || abs(c.w.frame.height - s.window.frame.height) > 0.5
                let shifted = c.w.frame.origin != s.window.frame.origin
                if c.w.depth != s.window.depth || c.screen != s.screen { moves = true }
                let d = V2(c.w.frame.minX - s.window.frame.minX, c.w.frame.maxY - s.window.frame.maxY)
                s.window = c.w
                s.taken = c.taken
                s.screen = c.screen
                if shifted, !resized, s.source == .app {
                    // Moved as it is: what is in it goes with it (as its
                    // edges do), without waiting to be read again.
                    s.boxes = s.boxes.map { b in
                        var b = b
                        b.rect = b.rect.offsetBy(dx: d.x, dy: d.y)
                        b.clip = b.clip.offsetBy(dx: d.x, dy: d.y)
                        return b
                    }
                    moves = true
                }
                if resized { s.dueAt = min(s.dueAt, now + 0.25) }
                sites[id] = s
                if resolve(id) { structure = true }
                if shifted || resized, case .page = sites[id]?.source, readPage(id, tell: false) { moves = true }
            } else {
                sites[id] = Site(window: c.w, taken: c.taken, screen: c.screen, dueAt: now)
                say("window \(id): \(c.w.bundleID ?? c.w.owner) \(Int(c.w.frame.width))×\(Int(c.w.frame.height))\(c.taken ? " (full screen)" : "")")
                if resolve(id) { structure = true }
            }
            switch sites[id]?.source {
            case .some(.nothing) where Browsers.isBrowser(c.w.bundleID) && !extensionCovers(c.w):
                // (A window being resized is ahead of what its browser says
                // of it: matched up already, it is not one without.)
                if let b = c.w.bundleID { browsers.append(b) }
            case .some(.nothing) where !Browsers.isBrowser(c.w.bundleID):
                apps = true
            default: break
            }
        }
        bareBrowsers = browsers
        unreadApps = apps
        if structure { changed(settled: true) } else if moves { changed(settled: false) }
        status()
    }

    /// How much of a rect is clear of the rects in front of it (roughly: a
    /// grid of points).
    private static func share(of r: CGRect, clearOf over: [CGRect]) -> CGFloat {
        guard !over.isEmpty else { return 1 }
        var clear = 0
        for i in 0..<6 {
            for j in 0..<6 {
                let p = CGPoint(x: r.minX + r.width * (CGFloat(i) + 0.5) / 6, y: r.minY + r.height * (CGFloat(j) + 0.5) / 6)
                if !over.contains(where: { $0.contains(p) }) { clear += 1 }
            }
        }
        return CGFloat(clear) / 36
    }

    private func drop(_ id: CGWindowID) {
        if sites[id]?.source == .app { reader.forget(window: id) }
        sites[id] = nil
    }

    private func forget() {
        let had = sites.values.contains { !$0.boxes.isEmpty }
        sites = [:]
        reader.forgetAll()
        bareBrowsers = []
        unreadApps = false
        if had { changed(settled: true) }
    }

    /// The app is quitting: other apps are left as they were found.
    func shutDown() {
        reader.restore(wait: true)
    }

    private func say(_ s: @autoclosure () -> String) {
        if log { fputs("inside: \(s())\n", stderr) }
    }

    private var primaryTop: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    /// A frame in the browser's terms: from the top left of the main display.
    private func topLeft(_ f: CGRect) -> CGRect {
        CGRect(x: f.minX, y: primaryTop - f.maxY, width: f.width, height: f.height)
    }

    // MARK: Where a window's boxes come from

    private func matches(_ bw: PageBridge.Window, _ r: CGRect, sizeOnly: Bool = false) -> Bool {
        let f = bw.frame
        let size = abs(f.width - r.width) <= 8 && abs(f.height - r.height) <= 8
        if sizeOnly { return size }
        if size && abs(f.minX - r.minX) <= 8 && abs(f.minY - r.minY) <= 8 { return true }
        // Full screen, a browser's bars may be a window of their own over
        // the page's: the page's then reaches right across, but not up to
        // the top.
        return bw.state == "fullscreen" && f.insetBy(dx: -4, dy: -4).contains(r) && r.width >= f.width - 8 && r.height >= f.height * 0.6
    }

    /// The page showing in a browser's window on the screen. A window on
    /// the screen and a window as its browser numbers it are one thing for
    /// as long as both last: once the two are matched up (by where they
    /// are) they stay matched, however the window is then dragged or
    /// resized, and whatever tab it turns to — the page is whichever is
    /// showing in it. Where several of the browser's windows are in the
    /// very same place, the one whose page is in sight is taken, then the
    /// one in front; and a match whose page says it is out of sight, while
    /// this window plainly is not, is looked at again.
    private func page(for id: CGWindowID) -> PageBridge.Page? {
        guard var s = sites[id], Browsers.isBrowser(s.window.bundleID) else { return nil }
        let r = topLeft(s.window.frame)
        func page(_ b: Bound) -> PageBridge.Page? { bridge.page(line: b.line, window: b.id) }
        if let b = s.browser, !(bridge.windows[b.line]?.contains { $0.id == b.id } ?? false) { s.browser = nil }
        // (…as is one showing no page at all: another of the browser's
        // windows in the same place may be the one with the page.)
        let shown = s.browser.flatMap(page)
        if s.browser == nil || shown == nil || shown?.why == "hidden" {
            let claimed = sites.filter { $0.key != id }.compactMap(\.value.browser)
            var best: (b: Bound, score: Int)?
            for (line, ws) in bridge.windows {
                for bw in ws where matches(bw, r) {
                    let b = Bound(line: line, id: bw.id)
                    if claimed.contains(b) { continue }
                    let p = page(b)
                    let score = (p != nil && p?.why != "hidden" ? 4 : 0) + (bw.focused ? 2 : 0) + (b == s.browser ? 1 : 0)
                    if best == nil || score > best!.score { best = (b, score) }
                }
            }
            if let best { s.browser = best.b }
        }
        sites[id] = s
        return s.browser.flatMap(page)
    }

    /// Whether a browser's window is one an extension on the line knows of
    /// (showing a page or not, kept out of or not).
    private func extensionCovers(_ w: TrackedWindow) -> Bool {
        if sites[w.id]?.browser != nil { return true }
        let r = topLeft(w.frame)
        return bridge.windows.values.contains { $0.contains { matches($0, r) } }
    }

    /// Works out afresh where a window's boxes come from. True if what it
    /// has to climb changed with it.
    @discardableResult
    private func resolve(_ id: CGWindowID) -> Bool {
        guard let window = sites[id]?.window else { return false }
        // (Which of the browser's windows it is, first: that is kept with it.)
        let showing = Browsers.isBrowser(window.bundleID) ? page(for: id) : nil
        guard var s = sites[id] else { return false }
        let was = s.source
        if Browsers.isBrowser(s.window.bundleID) {
            s.source = showing.map { .page($0.key) } ?? .nothing
        } else {
            s.source = trusted ? .app : .nothing
        }
        guard s.source != was else { return false }
        say("window \(id): \(s.source)")
        if was == .app { reader.forget(window: id) }
        let had = !s.boxes.isEmpty
        s.boxes = []
        s.host = nil
        s.film = false
        s.seen = false
        s.dueAt = 0
        s.busy = false
        sites[id] = s
        if case .page = s.source { readPage(id, tell: false) }
        return had || !(sites[id]?.boxes.isEmpty ?? true)
    }

    // MARK: A browser's page

    /// Lays a page's boxes out on the screen, as the extension last gave
    /// them. True if anything changed (and, with `tell`, says so).
    @discardableResult
    private func readPage(_ id: CGWindowID, tell: Bool = true) -> Bool {
        guard var s = sites[id], case .page(let key) = s.source, let p = bridge.pages[key] else { return false }
        let fresh = boxes(of: p, in: s.window)
        let film = p.why == "film"
        if s.host != p.host { s.host = p.host; say("window \(id): on \(p.host.isEmpty ? "a page" : p.host)") }
        s.film = film
        sites[id] = s
        return apply(id, fresh, tell: tell)
    }

    /// A page's boxes in screen points. The page's own measure is from the
    /// top left of the page area; where that is in the window comes from
    /// the pointer's last pass over it (exactly), or, until then, from the
    /// page area being at the bottom of the window, under the bars.
    private func boxes(of p: PageBridge.Page, in w: TrackedWindow) -> [ContentBox] {
        guard !p.boxes.isEmpty, p.why == nil else { return [] }
        let top = primaryTop
        let z = p.zoom
        let wf = topLeft(w.frame)
        let bw = bridge.window(of: p)
        // The window's top left: as the window server has it (the
        // fresher, while a window is dragged or resized) — but full
        // screen, where the browser's window is the whole screen and the
        // server's may be only the page's part of it, as the browser has it.
        var origin = wf.origin
        var outer = wf.size
        if let bw, bw.state == "fullscreen", !matches(bw, wf, sizeOnly: true) {
            origin = bw.frame.origin
            outer = bw.frame.size
        }
        let view = CGSize(width: p.view.width * z, height: p.view.height * z)
        var inset = CGPoint(x: 0, y: max(0, outer.height - view.height))
        // (How much of the window is not page, across and down: while that
        // stays the same — the same bars, the same sidebar — so does where
        // the page starts, whatever the window's size or the page's zoom,
        // and what the pointer last said of it still holds.)
        let bars = CGSize(width: outer.width - view.width, height: outer.height - view.height)
        let which = Bound(line: p.key.line, id: p.window)
        if let i = p.inset, i.x >= -2, i.y >= -2, i.x + view.width <= outer.width + 6, i.y + view.height <= outer.height + 6 {
            inset = i
            // (Remembered only as said of the window at this size: said of
            // it mid-resize, the bars would be measured wrong.)
            if abs(p.outer.width - outer.width) <= 8, abs(p.outer.height - outer.height) <= 8 { learnt[which] = (i, bars) }
        } else if let l = learnt[which], abs(l.bars.width - bars.width) <= max(2, z), abs(l.bars.height - bars.height) <= max(2, z) {
            inset = l.inset
        } else if bars.width > max(3, z) {
            // A sidebar, or the like, and no telling yet which side of the
            // page it is on: nothing is laid out until the pointer has
            // been over the page to say.
            return []
        }
        let vx = origin.x + inset.x, vy = origin.y + inset.y
        func place(_ r: CGRect) -> CGRect {
            CGRect(x: vx + r.minX * z, y: top - (vy + r.maxY * z), width: r.width * z, height: r.height * z)
        }
        return p.boxes.map { b in
            ContentBox(key: b.id, rect: place(b.rect), clip: place(b.clip), line: b.flags & PageBridge.Box.line != 0,
                       floating: b.flags & PageBridge.Box.floating != 0, noTop: b.flags & PageBridge.Box.noTop != 0,
                       radius: b.radius * z)
        }
    }

    /// New boxes for a window. True if they differ from the ones it had.
    @discardableResult
    private func apply(_ id: CGWindowID, _ fresh: [ContentBox], tell: Bool = true) -> Bool {
        guard var s = sites[id], fresh != s.boxes else { return false }
        let was = Dictionary(s.boxes.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var settled = false
        var went: [String: V2] = [:]
        for b in fresh {
            guard let o = was[b.key] else { continue }
            if abs(o.rect.width - b.rect.width) > 1.5 || abs(o.rect.height - b.rect.height) > 1.5
                || ContentLayout.around(o, standoff: standoff) != ContentLayout.around(b, standoff: standoff) {
                settled = true
            } else if o.rect.origin != b.rect.origin {
                went["page:\(id):\(b.key)"] = V2(b.rect.minX - o.rect.minX, b.rect.minY - o.rect.minY)
            }
        }
        s.boxes = fresh
        sites[id] = s
        if tell {
            moved = settled ? went : [:]
            onChange?(settled)
        }
        return true
    }

    private func changed(settled: Bool) {
        moved = [:]
        onChange?(settled)
    }

    // MARK: The ledges

    /// Every window's ledges, laid out on the screen as surfaces.
    func loops() -> [SurfaceLoop] {
        guard enabled else { return [] }
        var out: [SurfaceLoop] = []
        let desk = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        for (id, s) in sites where !s.film && !s.boxes.isEmpty && !s.mayBeFilm {
            // (Only as much of the window as is on a screen.)
            let prefix = "page:\(id):"
            let made = ContentLayout.loops(s.boxes, prefix: prefix, window: (s.screen ?? s.window.frame).intersection(desk),
                                           depth: s.taken ? 0 : s.window.depth, standoff: standoff, scale: scale, kept: s.laid)
            // (Only those that hold a top: a box that lost its top to a
            // ledge already there is not to take it back next time.)
            sites[id]?.laid = Set(made.compactMap { l -> Int? in
                guard let top = l.segs.first, !(top.blocked.first.map { $0.lo <= 0 && $0.hi >= top.len } ?? false) else { return nil }
                return Int(l.id.dropFirst(prefix.count))
            })
            out += made
        }
        return out
    }

    /// Screens an app has taken whole — full screen, or maximized — whose
    /// window is being climbed inside: not a film to sit and watch.
    var pageScreens: [CGRect] {
        sites.values.compactMap { s in s.boxes.count >= 3 && !s.film && !s.mayBeFilm ? s.screen : nil }
    }

    // MARK: What you do

    /// A scroll went to whatever is under the pointer: an app being read,
    /// perhaps — whose things are asked where they are, over and over,
    /// until it is still. (A page says so itself.)
    func scrolled(at p: V2, now: CFTimeInterval = CACurrentMediaTime()) {
        guard enabled, !paused, let id = site(at: p), sites[id]?.source == .app else { return }
        sites[id]?.lastScroll = now
        sites[id]?.readAfterScroll = true
        sites[id]?.same = 0
    }

    /// A click in an app being read: it may open something, or go
    /// somewhere else.
    func clicked(at p: V2, now: CFTimeInterval = CACurrentMediaTime()) {
        guard enabled, !paused, let id = site(at: p), let s = sites[id], s.source == .app else { return }
        sites[id]?.dueAt = min(s.dueAt, now + 0.3)
        sites[id]?.same = 0
        // …and again when whatever it started has come in.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, let q = self.sites[id] else { return }
            self.sites[id]?.dueAt = min(q.dueAt, CACurrentMediaTime())
        }
    }

    /// The window being climbed under a point, if nothing is in front of
    /// it there.
    private func site(at p: V2) -> CGWindowID? {
        for (id, s) in sites where s.window.frame.contains(p.point) {
            if s.taken { return id }
            let front = windowsFront.first { $0.frame.contains(p.point) }
            if front == nil || front?.id == id { return id }
        }
        return nil
    }

    // MARK: Reading apps

    /// Once a frame: sets off whatever readings are due. (Cheap: the
    /// asking itself is on the reader's own queue.)
    func tick(now: CFTimeInterval = CACurrentMediaTime()) {
        guard enabled, !paused else { return }
        if now - trustAsked > 3 {
            trustAsked = now
            let t = AppReader.trusted
            if t != trusted {
                trusted = t
                say("leave to read apps: \(t ? "given" : "not given")")
                var any = false
                for id in Array(sites.keys) where resolve(id) { any = true }
                if any { changed(settled: true) }
                unreadApps = unreadApps && !t
                status()
            }
        }
        let top = primaryTop
        for (id, s) in sites where s.source == .app && !s.busy {
            if now - s.lastScroll < ContentWatcher.scrollQuiet {
                // Scrolling: where its things have got to, thirty times a
                // second.
                guard now - s.lastFollow > 1.0 / 30 else { continue }
                sites[id]?.busy = true
                sites[id]?.lastFollow = now
                reader.follow(window: id, primaryTop: top) { [weak self] boxes in
                    guard let self, self.sites[id]?.source == .app else { return }
                    self.sites[id]?.busy = false
                    // (Only those that answered in time: the rest stay put.)
                    if let boxes, var all = self.sites[id]?.boxes {
                        let fresh = Dictionary(boxes.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
                        // (Where each is; what it shows in — moved along
                        // with the window, if that has moved — is kept.)
                        for i in all.indices { if let b = fresh[all[i].key] { all[i].rect = b.rect } }
                        self.apply(id, all)
                    }
                }
            } else if s.readAfterScroll || now >= s.dueAt {
                sites[id]?.busy = true
                sites[id]?.readAfterScroll = false
                let w = s.window
                // (Not due while it is read, so a click or a resize meanwhile
                // can ask for sooner with a min().)
                sites[id]?.dueAt = .infinity
                reader.read(window: id, pid: w.pid, frame: w.frame, primaryTop: top) { [weak self] r in
                    guard let self, var q = self.sites[id], q.source == .app else { return }
                    let now = CACurrentMediaTime()
                    q.busy = false
                    guard let r else {
                        // It would not say: again in a while.
                        q.dueAt = min(q.dueAt, now + 5)
                        self.sites[id] = q
                        return
                    }
                    self.sites[id] = q
                    // (Read where the window was then; it may have moved since.)
                    var boxes = r.boxes
                    let d = V2(q.window.frame.minX - r.frame.minX, q.window.frame.maxY - r.frame.maxY)
                    self.sites[id]?.seen = r.seen
                    if d.x != 0 || d.y != 0 {
                        boxes = boxes.map { b in
                            var b = b
                            b.rect = b.rect.offsetBy(dx: d.x, dy: d.y)
                            b.clip = b.clip.offsetBy(dx: d.x, dy: d.y)
                            return b
                        }
                    }
                    let fresh = self.apply(id, boxes)
                    if fresh {
                        self.say(String(format: "window %d: read in %.0f ms — %d things asked, %d boxes (%@)", id, r.ms, r.asked, r.boxes.count,
                                        r.seen ? "edges seen in a picture" : "by what things call themselves"))
                    }
                    // Every couple of seconds while things in it are
                    // changing, less and less often while they are not (a
                    // click or a scroll in it brings the next at once);
                    // half as often in Low Power Mode.
                    let same = fresh ? 0 : (self.sites[id]?.same ?? 0) + 1
                    self.sites[id]?.same = same
                    // (Unless one was asked for sooner while this was under
                    // way — a click, a resize: that still stands.)
                    let next = CACurrentMediaTime() + min(2.5 * pow(1.5, Double(same)), 9) * (self.lowPower ? 2 : 1)
                    let asked = self.sites[id]?.dueAt ?? .infinity
                    self.sites[id]?.dueAt = min(asked, next)
                }
            }
        }
    }

    // MARK: For the menu

    /// The app in front that it is climbing inside, and — in a browser —
    /// the site showing.
    var front: (name: String, bundleID: String, host: String?)? {
        guard enabled, let s = sites.values.filter({ !$0.boxes.isEmpty && !$0.mayBeFilm }).min(by: { ($0.taken ? -1 : $0.window.depth) < ($1.taken ? -1 : $1.window.depth) }),
              let bundle = s.window.bundleID else { return nil }
        let name = NSRunningApplication(processIdentifier: s.window.pid)?.localizedName ?? s.window.owner
        return (name, bundle, s.host.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// What it is climbing inside, in words.
    var summary: String? {
        guard enabled else { return nil }
        let live = sites.values.filter { !$0.boxes.isEmpty && !$0.film && !$0.mayBeFilm }
        guard !live.isEmpty else { return nil }
        var names: [String] = []
        for s in live.sorted(by: { $0.window.depth < $1.window.depth }) {
            let n = NSRunningApplication(processIdentifier: s.window.pid)?.localizedName ?? s.window.owner
            if !names.contains(n) { names.append(n) }
        }
        return "Climbing about inside \(names.count > 2 ? names.prefix(2).joined(separator: ", ") + " and more" : names.joined(separator: " and "))."
    }

    /// A browser in sight that the extension could be added to, and has
    /// not been: its name and the address of its extensions page.
    var browserWantingExtension: (name: String, address: String)? {
        // (Paused, every page has been told to stop: no telling.)
        guard enabled, !paused else { return nil }
        return bareBrowsers.lazy.compactMap(ContentWatcher.extensionsPage(for:)).first
    }

    /// An app is in sight to climb inside, and it has no leave to ask it
    /// what is in its windows.
    var wantsLeave: Bool { enabled && unreadApps && !trusted }
    /// Apps are being read without a picture to check what is found by
    /// (see AppReader.swift): allowed to see the screen, it would stand
    /// only on what can be seen.
    var wantsToSee: Bool { enabled && trusted && sites.values.contains { $0.source == .app } && !CGPreflightScreenCaptureAccess() }
    var hasLeave: Bool { trusted || AppReader.trusted }
    var extensionConnected: Bool { bridge.connected }

    private func status() {
        let f = front
        let now = "\(bridge.connected)|\(trusted)|\(bareBrowsers)|\(unreadApps)|\(f?.bundleID ?? "")|\(f?.host ?? "")|\(sites.values.filter { !$0.boxes.isEmpty }.count)"
        if now != statusWas { statusWas = now; onStatus?() }
    }

    /// Tools: every window being climbed and what was found in it.
    var debugSites: [(id: CGWindowID, app: String, source: String, host: String?, boxes: [ContentBox], window: CGRect)] {
        sites.map { ($0.key, $0.value.window.bundleID ?? $0.value.window.owner, "\($0.value.source)", $0.value.host, $0.value.boxes, $0.value.window.frame) }
    }

    /// Browsers the extension can be added to (the Chromium family), with
    /// the address of their extensions page.
    static func extensionsPage(for bundleID: String) -> (name: String, address: String)? {
        let known: [(String, String, String)] = [
            ("com.brave.Browser", "Brave", "brave://extensions"), ("com.google.Chrome", "Chrome", "chrome://extensions"),
            ("com.microsoft.edgemac", "Edge", "edge://extensions"), ("company.thebrowser.", "Arc", "arc://extensions"),
            ("com.vivaldi.Vivaldi", "Vivaldi", "vivaldi://extensions"), ("com.operasoftware.", "Opera", "opera://extensions"),
            ("org.chromium.", "Chromium", "chrome://extensions"), ("ai.perplexity.comet", "Comet", "chrome://extensions"),
        ]
        return known.first { bundleID.hasPrefix($0.0) }.map { ($0.1, $0.2) }
    }
}
