import AppKit
import ApplicationServices

// MARK: - What is inside an app's window
//
// Every app gives an account of what is in its windows for the benefit of
// VoiceOver and the like: this is a button, here, this big; this is a
// picture; this is a row of a list. The reader here asks for that account
// (which needs leave, under Privacy & Security ▸ Accessibility) and keeps
// only the shapes: where the buttons, pictures, panes and rows are, as
// boxes to lay ledges along (see ContentLayout.swift). What anything says
// — a title, a value, a word of text — is never asked for.
//
// The account says where things are, not what they look like: a box that
// groups a few things may have nothing drawn round it at all, and a
// spider walking along its top would be walking on air. So where the app
// may see the screen (Screen Recording), a picture of the window is taken
// with each reading, and a thing is a ledge only if its top edge can be
// seen in it — a step in colour across it, or a line along it. Then
// anything at all in the window can be one, whatever it calls itself;
// words never are (a line of text has no top edge to see). Without leave
// to see, it goes by what things call themselves: buttons, pictures,
// fields, panes, rows. The picture is looked at for edges and not kept.
//
// All of it happens on a queue of its own: an app can be slow to answer,
// and a big window is a few thousand questions.

/// The window server's number for the window an element is (or is in).
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ window: UnsafeMutablePointer<CGWindowID>) -> AXError

final class AppReader {
    /// Whether the app may ask other apps about their windows at all.
    static var trusted: Bool { AXIsProcessTrusted() }

    /// Asks (the system's own dialog, which opens the right page of System
    /// Settings) if it has not been allowed yet.
    static func askForLeave() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    struct Reading {
        /// The boxes found, in AppKit screen points.
        var boxes: [ContentBox]
        /// How many things were asked about, and how long it took.
        var asked: Int
        var ms: Double
        /// Where the window was when it was read (AppKit screen points),
        /// and whether there was a picture of it to check the boxes by.
        var frame: CGRect
        var seen: Bool
    }

    /// One thing found in a window, kept to ask where it has got to.
    private struct Tracked {
        var key: Int
        var element: AXUIElement
        var line: Bool
        var radius: CGFloat
        /// The part of the screen it shows in, as worked out when it was
        /// found (from the top left of the main display).
        var clip: CGRect
    }

    private struct Known {
        var window: AXUIElement
        var ids: [Element: Int] = [:]
        var tracked: [Tracked] = []
        /// Where the last look at where things had got to left off (a slow
        /// app does not answer for all of them in time: the next starts
        /// with the rest).
        var followFrom = 0
    }

    /// The next name for a thing found: never used twice, in any window —
    /// a window read afresh must not hand out a name whoever climbs it
    /// still knows another thing by.
    private var nextID = 1

    /// An element as a dictionary key (two references to the same thing
    /// are equal).
    private struct Element: Hashable {
        let ref: AXUIElement
        static func == (a: Element, b: Element) -> Bool { CFEqual(a.ref, b.ref) }
        func hash(into h: inout Hasher) { h.combine(CFHash(ref)) }
    }

    /// A picture of a window, to look for edges in.
    private struct Picture {
        let data: CFData
        let bytes: UnsafePointer<UInt8>
        let width: Int, height: Int, rowBytes: Int
        /// The window's top left on the screen (from the top left of the
        /// main display), and picture pixels to a point.
        let origin: CGPoint
        let k: CGFloat

        init?(window id: CGWindowID, frame: CGRect) {
            guard CGPreflightScreenCaptureAccess(),
                  let img = CGWindowListCreateImage(.null, .optionIncludingWindow, id, [.boundsIgnoreFraming, .nominalResolution]),
                  img.width > 16, img.height > 16, img.bitsPerPixel == 32, img.bitsPerComponent == 8,
                  img.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Little,
                  [.premultipliedFirst, .first, .noneSkipFirst].contains(img.alphaInfo),
                  let data = img.dataProvider?.data, let bytes = CFDataGetBytePtr(data),
                  CFDataGetLength(data) >= img.bytesPerRow * img.height, frame.width > 1 else { return nil }
            self.data = data
            self.bytes = bytes
            width = img.width
            height = img.height
            rowBytes = img.bytesPerRow
            origin = frame.origin
            k = CGFloat(img.width) / frame.width
        }

        /// The colour at a point on the screen (blue, green, red), if it
        /// is in the picture.
        func at(_ p: CGPoint) -> (Int, Int, Int)? {
            let x = Int(((p.x - origin.x) * k).rounded(.down)), y = Int(((p.y - origin.y) * k).rounded(.down))
            guard x >= 0, y >= 0, x < width, y < height else { return nil }
            let i = y * rowBytes + x * 4
            return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        }

        private static func apart(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Int {
            abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2)
        }

        /// Whether there is an edge to see along the line from `a` to `b`
        /// (`inward`: a step into the thing it is the edge of): most of the
        /// way along, the colour just inside differs from the colour just
        /// outside, or there is a line between them that differs from
        /// both. Only the part of it in `clip` is looked at.
        func edge(from a: CGPoint, to b: CGPoint, inward: CGVector, clip: CGRect) -> Bool {
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len >= 24 else { return false }
            let n = min(max(Int(len / 10), 8), 28)
            let inset = min(8, len * 0.1)
            var valid = 0, hits = 0
            for s in 0..<n {
                let t = (inset + (len - 2 * inset) * (CGFloat(s) + 0.5) / CGFloat(n)) / len
                let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                func off(_ d: CGFloat) -> CGPoint { CGPoint(x: p.x + inward.dx * d, y: p.y + inward.dy * d) }
                // (The edge and what is inside it have to be in what it
                // shows in; what is outside it need not be — a thing flush
                // with the top of what holds it has its outside just
                // beyond that, and is as good an edge as any.)
                guard clip.contains(off(4)), clip.contains(off(0.5)), let inside = at(off(4)), let outside = at(off(-4)) else { continue }
                valid += 1
                var seen = Picture.apart(inside, outside)
                for d in [-1.5, -0.5, 0.5, 1.5] as [CGFloat] {
                    guard let m = at(off(d)) else { continue }
                    seen = max(seen, min(Picture.apart(m, inside), Picture.apart(m, outside)))
                }
                if seen >= Picture.plain { hits += 1 }
            }
            return valid >= 6 && hits * 20 >= valid * 13
        }

        /// How far two colours have to differ (the three parts' differences
        /// added up, of 765) for the step between them to be seen as an
        /// edge.
        static let plain = 26
    }

    private let queue = DispatchQueue(label: "spider.reader", qos: .utility)
    private var known: [CGWindowID: Known] = [:]
    /// Apps already told to give an account of themselves (see `prepare`).
    private var prepared: [pid_t: [String]] = [:]
    /// Apps that would not say whether they had done as asked, and how
    /// many times they have been asked since.
    private var unsure: [pid_t: Int] = [:]

    init() {
        // An app that is busy (or hung) is given a quarter of a second to
        // answer any one question, not the six seconds it would get.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
    }

    /// The most things asked about in one reading, and the longest it may
    /// take.
    private static let mostAsked = 3500
    private static let longest: CFTimeInterval = 0.7
    /// The most boxes kept from one.
    private static let mostBoxes = 150

    // MARK: Reading

    /// Reads a window: everything in it worth climbing on. `frame`: the
    /// window's, in AppKit screen points. Answers on the main thread; nil
    /// if the window could not be found or would not answer.
    func read(window id: CGWindowID, pid: pid_t, frame: CGRect, primaryTop: CGFloat, done: @escaping (Reading?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let r = self.reading(window: id, pid: pid, frame: frame, primaryTop: primaryTop)
            DispatchQueue.main.async { done(r) }
        }
    }

    /// Where the things last found in a window are now (while it scrolls):
    /// only they are asked, and only where they are. Nil if nothing is
    /// known of the window.
    func follow(window id: CGWindowID, primaryTop: CGFloat, done: @escaping ([ContentBox]?) -> Void) {
        queue.async { [weak self] in
            guard let self, let k = self.known[id], !k.tracked.isEmpty else { DispatchQueue.main.async { done(nil) }; return }
            let t0 = CACurrentMediaTime()
            var out: [ContentBox] = []
            out.reserveCapacity(k.tracked.count)
            let n = k.tracked.count
            var next = k.followFrom % n
            for _ in 0..<n {
                // (A slow app: what there was time for; the rest next time.)
                if CACurrentMediaTime() - t0 > 0.05 { break }
                let t = k.tracked[next]
                next = (next + 1) % n
                guard let f = AppReader.frame(of: t.element), f.width > 0.5, f.height > 0.5 else { continue }
                out.append(AppReader.box(key: t.key, frame: f, clip: t.clip, line: t.line, radius: t.radius, primaryTop: primaryTop))
            }
            self.known[id]?.followFrom = next
            DispatchQueue.main.async { done(out) }
        }
    }

    func forget(window id: CGWindowID) {
        queue.async { [weak self] in self?.known[id] = nil }
    }

    func forgetAll() {
        queue.async { [weak self] in self?.known = [:] }
        restore()
    }

    private static func box(key: Int, frame f: CGRect, clip: CGRect, line: Bool, radius: CGFloat, primaryTop: CGFloat) -> ContentBox {
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: primaryTop - r.maxY, width: r.width, height: r.height) }
        var rect = flip(f)
        // A line is the top of the thing: a hair's breadth of it.
        if line { rect = CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1) }
        return ContentBox(key: key, rect: rect, clip: flip(clip), line: line, radius: radius)
    }

    // MARK: Asking

    private static func frame(of e: AXUIElement) -> CGRect? {
        var values: CFArray?
        let attrs = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(e, attrs, [], &values) == .success,
              let v = values as? [AnyObject], v.count == 2 else { return nil }
        return rect(v[0], v[1])
    }

    private static func rect(_ pos: AnyObject, _ size: AnyObject) -> CGRect? {
        guard CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }

    /// An app whose windows are drawn by a browser engine inside it
    /// (Spotify, Slack, Discord, VS Code…) says nothing about what is in
    /// them until something asks it to: the first time one is read, it is
    /// asked — and what was switched on to ask is remembered, to switch
    /// off again when the reading stops for good (see `restoreAll`).
    /// Whatever was on already (VoiceOver's doing, or another tool's) is
    /// left alone, then and after.
    private func prepare(_ pid: pid_t, _ app: AXUIElement) {
        // (Once — unless it would not say last time whether it had done as
        // asked: then again, a few times.)
        guard prepared[pid] == nil || unsure[pid] != nil else { return }
        if prepared.count > 200 {
            prepared = prepared.filter { kill($0.key, 0) == 0 }
            unsure = unsure.filter { prepared[$0.key] != nil }
        }
        var switched = prepared[pid] ?? []
        var incomplete = false
        defer {
            prepared[pid] = switched
            if incomplete, unsure[pid, default: 0] < 5 { unsure[pid, default: 0] += 1 } else { unsure[pid] = nil }
        }
        guard let url = NSRunningApplication(processIdentifier: pid)?.bundleURL else { incomplete = true; return }
        let frameworks = url.appendingPathComponent("Contents/Frameworks")
        let fm = FileManager.default
        var wanted: [String] = []
        if fm.fileExists(atPath: frameworks.appendingPathComponent("Electron Framework.framework").path) {
            wanted = ["AXManualAccessibility"]
        } else if fm.fileExists(atPath: frameworks.appendingPathComponent("Chromium Embedded Framework.framework").path) {
            // (Both ways of asking: which it answers to depends on how old
            // the engine inside it is.)
            wanted = ["AXManualAccessibility", "AXEnhancedUserInterface"]
        }
        for name in wanted where !switched.contains(name) {
            var v: CFTypeRef?
            let had = AXUIElementCopyAttributeValue(app, name as CFString, &v)
            if had == .success, (v as? Bool) == true { continue }
            let set = AXUIElementSetAttributeValue(app, name as CFString, kCFBooleanTrue)
            if set == .success { switched.append(name) }
            if had == .cannotComplete || set == .cannotComplete { incomplete = true }
        }
    }

    /// Switches off again whatever was switched on in other apps to read
    /// them (all of them, or only `pids`): when climbing inside apps is
    /// turned off, an app is to be kept out of, or this app quits.
    /// `wait`: not back until it is done (quitting).
    func restore(_ pids: Set<pid_t>? = nil, wait: Bool = false) {
        let work = { [self] in
            for (pid, names) in prepared where !names.isEmpty && (pids?.contains(pid) ?? true) {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.2)
                // (What would not be switched off — the app busy — is kept,
                // to try again; an app that has gone has nothing to undo.)
                let left = kill(pid, 0) != 0 ? [] : names.filter { AXUIElementSetAttributeValue(app, $0 as CFString, kCFBooleanFalse) == .cannotComplete }
                prepared[pid] = left.isEmpty ? nil : left
                unsure[pid] = nil
            }
        }
        if wait { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    /// The app's own element for one of its windows.
    private func element(for id: CGWindowID, pid: pid_t, app: AXUIElement, frame: CGRect, primaryTop: CGFloat) -> AXUIElement? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v) == .success,
              let windows = v as? [AXUIElement] else { return nil }
        for w in windows {
            var wid: CGWindowID = 0
            if _AXUIElementGetWindow(w, &wid) == .success, wid == id { return w }
        }
        // (By where it is, if it will not say which it is.)
        let want = CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
        return windows.first { w in
            guard let f = AppReader.frame(of: w) else { return false }
            return abs(f.minX - want.minX) < 3 && abs(f.minY - want.minY) < 3 && abs(f.width - want.width) < 3 && abs(f.height - want.height) < 3
        }
    }

    /// What kind of thing a role is to a spider: nothing, a box, a line
    /// along its top, a pane (a box, if it is not all but the whole
    /// window) — or words, which are never anything to stand on.
    private enum Shape { case none, box, line, pane, text }

    private static func shape(role: String, subrole: String?, parent: String?) -> Shape {
        switch role {
        case "AXImage":
            return .box
        case "AXButton", "AXPopUpButton", "AXMenuButton", "AXTextField", "AXSearchField", "AXComboBox", "AXColorWell",
             "AXDateField", "AXSegmentedControl", "AXIncrementor":
            return .box
        case "AXTextArea":
            return .pane
        case "AXRow":
            return .line
        case "AXCell":
            return parent == "AXRow" ? .none : .box
        case "AXScrollArea", "AXTable", "AXOutline", "AXList", "AXBrowser", "AXTabGroup", "AXToolbar", "AXGrid", "AXCollection":
            return .pane
        case "AXGroup":
            if let s = subrole, s.hasPrefix("AXLandmark") || s == "AXApplicationGroup" || s == "AXDocumentArticle" { return .pane }
            return .none
        case "AXHeading", "AXStaticText", "AXLink":
            return .text
        case "AXSlider", "AXProgressIndicator", "AXLevelIndicator", "AXSplitter":
            return .line
        default:
            return .none
        }
    }

    /// Roles whose contents never show outside them.
    private static let clipping: Set<String> = ["AXScrollArea", "AXWebArea", "AXTable", "AXOutline", "AXList", "AXBrowser", "AXWindow"]
    /// Lists that can say which of their rows are showing, so the hundreds
    /// that are not need not be asked about.
    private static let rowed: Set<String> = ["AXTable", "AXOutline"]

    private func reading(window id: CGWindowID, pid: pid_t, frame: CGRect, primaryTop: CGFloat) -> Reading? {
        guard AppReader.trusted else { return nil }
        let t0 = CACurrentMediaTime()
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        prepare(pid, app)
        var k: Known
        if let was = known[id] {
            k = was
        } else {
            guard let w = element(for: id, pid: pid, app: app, frame: frame, primaryTop: primaryTop) else { return nil }
            k = Known(window: w)
        }
        // (The window itself not answering in time is no reading this
        // time — and no reason to forget it, and with it the names its
        // things are known by. Only one that is gone is forgotten.)
        var wv: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(k.window, [kAXPositionAttribute, kAXSizeAttribute] as CFArray, [], &wv)
        guard err == .success, let a = wv as? [AnyObject], a.count == 2, let whole = AppReader.rect(a[0], a[1]) else {
            if err != .cannotComplete { known[id] = nil }
            return nil
        }
        let attrs = [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute] as CFArray
        // (Taken before the asking, which is what takes the time: nearer
        // to where things are when they are asked.)
        let picture = Picture(window: id, frame: whole)
        var found: [(el: AXUIElement, frame: CGRect, clip: CGRect, shape: Shape, area: CGFloat)] = []
        var places = Set<[Int]>()
        var silent = 0
        var asked = 0
        // (Deepest first would do as well; this way what is on top of the
        // window — its bars — is found before a long page uses up the time.)
        var stack: [(el: AXUIElement, clip: CGRect, parent: String?, depth: Int)] = [(k.window, whole, nil, 0)]
        while let (el, clip, parent, depth) = stack.popLast() {
            if asked >= AppReader.mostAsked || CACurrentMediaTime() - t0 > AppReader.longest { break }
            asked += 1
            var values: CFArray?
            let q0 = CACurrentMediaTime()
            let answer = AXUIElementCopyMultipleAttributeValues(el, attrs, [], &values)
            // The app is not answering (busy, or hung): no reading this
            // time — what was found before stands — sooner than wait out
            // the time allowed for every one of the things in its window,
            // or hand back a reading with a hole where one of them (and
            // all that is in it) should be. (A thing that says at once it
            // cannot answer is only passed over: one broken thing does not
            // make a window unreadable.)
            if answer == .cannotComplete {
                if CACurrentMediaTime() - q0 > 0.2 { return nil }
                silent += 1
                if silent >= 3 { return nil }
                continue
            }
            guard answer == .success, let v = values as? [AnyObject], v.count == 5, let role = v[0] as? String else { continue }
            let subrole = v[1] as? String
            let f = AppReader.rect(v[2], v[3])
            var inner = clip
            if let f, f.width >= 1, f.height >= 1 {
                // Out of sight (scrolled off, in a part of the window that
                // is shut): nothing of it, or in it, to climb.
                let shown = f.intersection(clip)
                if shown.isNull || shown.width < 2 || shown.height < 1 { continue }
                let big = f.width >= whole.width * 0.97 && f.height >= whole.height * 0.9
                let shape = AppReader.shape(role: role, subrole: subrole, parent: parent)
                if depth > 0, !big, shape != .text {
                    if let picture {
                        // Anything whose top can be seen — once for each
                        // place (a thing and what wraps it are often the
                        // same size): walked right round if its sides can
                        // be seen too, else along its top.
                        let place = [Int(f.minX / 3), Int(f.minY / 3), Int(f.width / 3)]
                        if f.width >= 60, f.height >= 12, !places.contains(place),
                           picture.edge(from: CGPoint(x: f.minX, y: f.minY), to: CGPoint(x: f.maxX, y: f.minY), inward: CGVector(dx: 0, dy: 1), clip: clip) {
                            places.insert(place)
                            let round = shape != .line && f.width >= 120 && f.height >= 80
                                && picture.edge(from: CGPoint(x: f.minX, y: f.minY), to: CGPoint(x: f.minX, y: f.maxY), inward: CGVector(dx: 1, dy: 0), clip: clip)
                                && picture.edge(from: CGPoint(x: f.maxX, y: f.minY), to: CGPoint(x: f.maxX, y: f.maxY), inward: CGVector(dx: -1, dy: 0), clip: clip)
                            found.append((el, f, clip, round ? .box : .line, round ? f.width * f.height : f.width * 12))
                        }
                    } else {
                        switch shape {
                        case .none, .text: break
                        case .box:
                            if f.width >= 34, f.height >= 14 { found.append((el, f, clip, .box, f.width * f.height)) }
                        case .pane:
                            if f.width >= 60, f.height >= 40 { found.append((el, f, clip, .box, f.width * f.height)) }
                        case .line:
                            if f.width >= 50, f.height >= 8 { found.append((el, f, clip, .line, f.width * 12)) }
                        }
                    }
                }
                // What is inside it shows only inside it — taken as so for
                // anything of a real size, not only what says it scrolls:
                // a browser engine's scrolling parts do not say so.
                if AppReader.clipping.contains(role) || (f.width >= 20 && f.height >= 20) { inner = shown }
            }
            guard depth < 60 else { continue }
            var kids = v[4] as? [AXUIElement] ?? []
            if AppReader.rowed.contains(role), kids.count > 40 {
                var rows: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, kAXVisibleRowsAttribute as CFString, &rows) == .success,
                   let shownRows = rows as? [AXUIElement], !shownRows.isEmpty {
                    kids = shownRows
                }
            }
            if kids.count > 600 { kids = Array(kids.prefix(600)) }
            for kid in kids.reversed() { stack.append((kid, inner, role, depth + 1)) }
        }
        // The biggest boxes, then the longest lines: as many as are kept.
        found.sort { $0.area > $1.area }
        if found.count > AppReader.mostBoxes { found.removeLast(found.count - AppReader.mostBoxes) }
        var ids: [Element: Int] = [:]
        var tracked: [Tracked] = []
        var boxes: [ContentBox] = []
        for f in found {
            let e = Element(ref: f.el)
            let key: Int
            if let had = k.ids[e] { key = had } else { key = nextID; nextID += 1 }
            guard ids[e] == nil else { continue }
            ids[e] = key
            let line = f.shape == .line
            let radius: CGFloat = line ? 0 : min(8, f.frame.height / 4)
            tracked.append(Tracked(key: key, element: f.el, line: line, radius: radius, clip: f.clip))
            boxes.append(AppReader.box(key: key, frame: f.frame, clip: f.clip, line: line, radius: radius, primaryTop: primaryTop))
        }
        k.ids = ids
        k.tracked = tracked
        known[id] = k
        if known.count > 12 { known = known.filter { $0.key == id } }
        return Reading(boxes: boxes, asked: asked, ms: (CACurrentMediaTime() - t0) * 1000,
                       frame: CGRect(x: whole.minX, y: primaryTop - whole.maxY, width: whole.width, height: whole.height),
                       seen: picture != nil)
    }
}
