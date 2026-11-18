import CoreGraphics

// MARK: - Ledges from boxes
//
// Whatever finds the things inside a window — the browser extension, for a
// page (PageBridge.swift); the app's own account of itself, for anything
// else (AppReader.swift) — they come here as boxes, and leave as surfaces
// for the map: a box big enough is walked right round, as a window is (on
// top of it, down its sides, hanging under it); anything smaller, or a
// ruled line, is a ledge along its top.
//
// A box keeps its shape in the map however much of it shows: what is cut
// off — scrolled out of the part of the window it shows in, or under
// something that stays put over it — is blocked, not removed, so a spider
// standing on it keeps its place as the page scrolls, and steps off (or is
// tipped off) when its own stretch goes out of sight.

/// Something inside a window to climb on, in AppKit screen points.
struct ContentBox: Equatable {
    /// Its name within its window: the same for as long as it is the same
    /// thing.
    var key: Int
    /// All of it, showing or not.
    var rect: CGRect
    /// The part of the screen it can show in.
    var clip: CGRect
    /// A line to stand on (its top), not a box to walk round.
    var line = false
    /// It stays put over whatever scrolls under it (a bar stuck to the top
    /// of a page): things under it are covered by it.
    var floating = false
    /// Its top is under something else.
    var noTop = false
    var radius: CGFloat = 0
}

enum ContentLayout {
    /// The most surfaces one window is given.
    static let most = 70
    /// How wide the spider stands, foot to foot, at its usual size (twice
    /// the radius it takes a corner at: `Spider.cornerRadius`).
    static let stance: CGFloat = 76

    /// Whether a box of this size is walked right round (else along its
    /// top only): big enough that its corners are well apart.
    static func around(_ b: ContentBox, standoff off: CGFloat) -> Bool {
        !b.line && b.rect.width >= max(130, off * 5.5) && b.rect.height >= max(90, off * 4)
    }

    /// Ledges end to end are one ledge: the cells of a table's row each
    /// rule their own stretch of the line under it, and a spider should
    /// not have to hop from one to the next. Those along the same line,
    /// showing in the same part of the window, with no gap to speak of
    /// between them, are joined — under the name of one that was a ledge
    /// last time (`kept`) if any was, else of the leftmost, so the ledge
    /// keeps its name as cells come and go at its ends.
    static func joined(_ boxes: [ContentBox], standoff off: CGFloat, kept: Set<Int> = []) -> [ContentBox] {
        var out: [ContentBox] = []
        var ledges: [ContentBox] = []
        for b in boxes {
            if around(b, standoff: off) || b.noTop { out.append(b) } else { ledges.append(b) }
        }
        ledges.sort { $0.rect.maxY != $1.rect.maxY ? $0.rect.maxY > $1.rect.maxY : $0.rect.minX < $1.rect.minX }
        var i = 0
        while i < ledges.count {
            // Those along one line: tops within a point and a half of the
            // highest of them.
            var j = i + 1
            while j < ledges.count, ledges[i].rect.maxY - ledges[j].rect.maxY <= 1.5 { j += 1 }
            var run: ContentBox?
            for b in ledges[i..<j].sorted(by: { $0.rect.minX != $1.rect.minX ? $0.rect.minX < $1.rect.minX : $0.key < $1.key }) {
                if var r = run, b.rect.minX - r.rect.maxX <= 8,
                   r.floating == b.floating, abs(r.clip.minX - b.clip.minX) < 1, abs(r.clip.maxX - b.clip.maxX) < 1,
                   abs(r.clip.minY - b.clip.minY) < 1, abs(r.clip.maxY - b.clip.maxY) < 1 {
                    // (As a line along the top of both: what is under it —
                    // two things of different heights — no longer matters,
                    // and it is never walked round.)
                    let top = max(r.rect.maxY, b.rect.maxY)
                    let right = max(r.rect.maxX, b.rect.maxX)
                    r.rect = CGRect(x: r.rect.minX, y: top - 1, width: right - r.rect.minX, height: 1)
                    r.radius = 0
                    r.line = true
                    if kept.contains(b.key), !kept.contains(r.key) { r.key = b.key }
                    run = r
                } else {
                    if let r = run { out.append(r) }
                    run = b
                }
            }
            if let r = run { out.append(r) }
            i = j
        }
        return out
    }

    /// Surfaces for a window's boxes, named `prefix` and each box's key.
    /// `window`: its frame — nothing shows, or is stood on, outside it.
    /// `kept`: the boxes (by key) that were ledges the last time: of two
    /// near enough the same, the one that was there already stays, so a
    /// ledge does not change its name under whatever stands on it because
    /// something like it turned up (a row lit as the pointer passes over).
    static func loops(_ boxes: [ContentBox], prefix: String, window: CGRect, depth: Int,
                      standoff off: CGFloat, scale: CGFloat, kept: Set<Int> = []) -> [SurfaceLoop] {
        // The spider's stance — its feet, end to end — and half of it: a
        // ledge has to be at least as long as that for it to stand on at
        // all, and it stops half of it short of each end (and of wherever
        // a ledge is cut off or covered), so every foot has ledge under it.
        let span = stance * scale
        let half = span / 2
        let minLen = span + 12
        let gap = 12 * scale
        let room = window.insetBy(dx: 2, dy: 2)
        let floats = boxes.filter { $0.floating && !$0.line }.compactMap { f -> CGRect? in
            let r = f.rect.intersection(f.clip)
            return r.isNull || r.width < 8 || r.height < 8 ? nil : r
        }
        // The biggest first, and always in the same order (not by how much
        // of each happens to show): which of two near enough the same is
        // kept does not change as the page scrolls.
        let order = joined(boxes, standoff: off, kept: kept).sorted {
            // (What was a ledge already comes first of all: something new
            // turning up along the same top — a row lit as the pointer
            // passes — does not take it from under whatever stands on it.)
            let k0 = kept.contains($0.key), k1 = kept.contains($1.key)
            if k0 != k1 { return k0 }
            let a0 = around($0, standoff: off), a1 = around($1, standoff: off)
            if a0 != a1 { return a0 }
            if $0.rect.width != $1.rect.width { return $0.rect.width > $1.rect.width }
            return $0.key < $1.key
        }
        var out: [SurfaceLoop] = []
        // The tops taken so far: one just under or over another along the
        // same stretch is the same ledge twice (a thing and its wrapping).
        // (Like with like only: a bar that stays put and a card scrolling
        // past under it are never the same thing.)
        var tops: [(y: CGFloat, lo: CGFloat, hi: CGFloat, floating: Bool)] = []
        var named = Set<Int>()

        /// Blocks everything of the body line `s` but the stretch where
        /// its edge shows — in the clip, with the body itself in the
        /// window — stopping half a stance short of wherever the edge is
        /// cut off, and whatever of that a floating thing covers. `ext`:
        /// how far the edge under it runs on past each end of the body
        /// line (half a stance, for a ledge; less than nothing round a
        /// box, whose body line goes on round its corners). How much is
        /// left open.
        func block(_ s: inout Seg, clip: CGRect, floating: Bool, ext: CGFloat) -> CGFloat {
            let n = s.normal * off
            // (Blocked a little past its ends wherever an end is itself no
            // place to stand: the very end of a blocked stretch would else
            // count as open, a spot to land on in mid-air.)
            let all = (CGFloat(-1), s.len + 1)
            guard s.len + 2 * ext > 1 else { s.block(all); return 0 }
            let edge = Seg(s.a - n - s.dir * ext, s.b - n + s.dir * ext, s.facing)
            guard let e = edge.span(inside: clip.insetBy(dx: -0.75, dy: -0.75)), let w = s.span(inside: room) else {
                s.block(all)
                return 0
            }
            // (The edge's stretch, in the body line's own measure.)
            var lo = e.0 > 0.5 ? e.0 - ext + half : 0
            var hi = e.1 < edge.len - 0.5 ? e.1 - ext - half : s.len
            lo = max(lo, w.0, 0)
            hi = min(hi, w.1, s.len)
            guard hi - lo > 4 else { s.block(all); return 0 }
            if lo > 0 { s.block((-1, lo)) }
            if hi < s.len { s.block((hi, s.len + 1)) }
            if !floating {
                for f in floats {
                    guard let c = edge.span(inside: f.insetBy(dx: -1, dy: -1)) else { continue }
                    let c0 = max(c.0 - ext - half, 0), c1 = min(c.1 - ext + half, s.len)
                    if c1 > c0 { s.block((c0 <= 0 ? -1 : c0, c1 >= s.len ? s.len + 1 : c1)) }
                }
            }
            var left = hi - lo
            for b in s.blocked where b.hi > lo && b.lo < hi { left -= min(b.hi, hi) - max(b.lo, lo) }
            return max(left, 0)
        }

        for b in order {
            guard out.count < most else { break }
            // (One surface to a name: the map goes by them.)
            guard !named.contains(b.key) else { continue }
            let r = b.rect
            let clip = b.clip.intersection(window)
            guard !clip.isNull, r.width >= minLen else { continue }
            let shown = r.insetBy(dx: 0, dy: -1).intersection(clip)
            guard !shown.isNull, shown.width >= minLen else { continue }
            let top = r.maxY
            var topShows = !b.noTop && top <= clip.maxY + 0.75 && top >= clip.minY
            if topShows {
                let lo = shown.minX, hi = shown.maxX
                if tops.contains(where: { $0.floating == b.floating && abs($0.y - top) < gap
                                          && min($0.hi, hi) - max($0.lo, lo) >= 0.5 * min($0.hi - $0.lo, hi - lo) }) {
                    // The same top twice. A ledge is dropped; a box walked
                    // round keeps its sides and underside (whether its top
                    // happens to be in view or not), without a top.
                    guard around(b, standoff: off) else { continue }
                    topShows = false
                }
            }
            let id = "\(prefix)\(b.key)"
            if around(b, standoff: off) {
                let o = r.insetBy(dx: -off, dy: -off)
                let tl = V2(o.minX, o.maxY), tr = V2(o.maxX, o.maxY)
                let br = V2(o.maxX, o.minY), bl = V2(o.minX, o.minY)
                var segs = [Seg(tl, tr, .up), Seg(tr, br, .right), Seg(br, bl, .down), Seg(bl, tl, .left)]
                var left: CGFloat = 0, topOpen: CGFloat = 0
                for i in segs.indices {
                    if i == 0, !topShows { segs[i].block((-1, segs[i].len + 1)); continue }
                    let open = block(&segs[i], clip: clip, floating: b.floating, ext: -off)
                    if i == 0 { topOpen = open }
                    left += open
                }
                guard left >= span else { continue }
                // (A top with nothing of it open — under a bar stuck over
                // it, say — is not in the way of the bar's own.)
                if topOpen < 10 { topShows = false }
                var loop = SurfaceLoop(id: id, kind: .webLedge, segs: segs, closed: true, depth: depth, rect: r)
                loop.edge = SurfaceMap.rectEdge(r, inside: false)
                // (Its corners taken as rounded a little even where they
                // are square: a foot on the curve just inside a square
                // corner is still on the box, and the legs go round a
                // curve far more easily than a point.)
                loop.cornerRadius = min(max(b.radius, 12 * scale), r.width / 2, r.height / 2)
                out.append(loop)
            } else {
                guard topShows else { continue }
                var seg = Seg(V2(r.minX + half, top + off), V2(r.maxX - half, top + off), .up)
                guard seg.len >= 12, block(&seg, clip: clip, floating: b.floating, ext: half) >= 10 else { continue }
                var loop = SurfaceLoop(id: id, kind: .webLedge, segs: [seg], closed: false, depth: depth, rect: r)
                loop.edge = [Seg(V2(r.minX, top), V2(r.maxX, top), .up)]
                out.append(loop)
            }
            named.insert(b.key)
            if topShows { tops.append((top, shown.minX, shown.maxX, b.floating)) }
        }
        return out
    }
}
