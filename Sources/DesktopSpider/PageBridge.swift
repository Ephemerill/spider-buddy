import AppKit
import Network

// MARK: - The browser extension's line to the app
//
// The Spider Buddy extension (Extension/ in the repo), added to a browser,
// tells the app what a picture of the page could only guess at: where the
// boxes on the page are — the cards, bars, pictures, buttons and ruled
// lines you can see — and where they have got to, frame by frame, as the
// page scrolls. The app lays ledges along them (see ContentSurfaces.swift).
//
// The line is a WebSocket on 127.0.0.1 only — nothing outside the Mac can
// reach it — taking only the Spider Buddy extension itself (the browser
// says which extension a connection comes from, and neither a page nor
// another extension can pose as it: its identity is fixed by the key in
// its manifest). What comes over it is positions and sizes, and the name
// of the site (to keep out of the ones you say to): never anything on the
// page. What goes back is whether to report at all, and that list of
// sites. (The browser's word for who is on the line is all there is to go
// on: another program on this Mac could say the same, so what is taken
// from the line is kept small and plain.)

final class PageBridge {
    /// A box on a page, as the page has it: in the page's own pixels from
    /// the top left of the window's page area, y going down.
    struct Box: Equatable {
        var id: Int
        var rect: CGRect
        /// The part of the page area it can show in (what scrolls it cuts
        /// it off at its edges).
        var clip: CGRect
        var flags: Int
        var radius: CGFloat

        static let line = 1, floating = 2, media = 4, control = 8, noTop = 16
    }

    /// A page: which browser (the line it came in on) and which tab.
    struct Key: Hashable {
        var line: Int
        var tab: Int
    }

    /// A browser window as the browser has it: screen points from the top
    /// left of the main display.
    struct Window: Equatable {
        var id: Int
        var frame: CGRect
        var state: String
        var focused: Bool
    }

    /// The page showing in a window, as it last described itself.
    struct Page {
        var key: Key
        var window: Int
        var host: String
        /// Screen points to one of the page's pixels (the tab's zoom).
        var zoom: CGFloat = 1
        /// The page area and the whole window, in the page's pixels and in
        /// points.
        var view: CGSize = .zero
        var outer: CGSize = .zero
        /// Where the page area starts inside the window (points, from its
        /// top left), once the pointer has been over it to tell.
        var inset: CGPoint?
        var boxes: [Box] = []
        /// Why there are none: "hidden" (covered, or another tab's turn),
        /// "film" (something on it has gone full screen).
        var why: String?
    }

    private(set) var pages: [Key: Page] = [:]
    /// Each browser's windows, the tab showing in each, and the windows
    /// showing a site to keep out of.
    private(set) var windows: [Int: [Window]] = [:]
    private(set) var showing: [Key: Int] = [:]
    private(set) var keptOut: [Int: Set<Int>] = [:]
    /// Whether an extension is on the line at all.
    var connected: Bool { !lines.isEmpty }
    /// A page's boxes changed: found afresh, or moved by a scroll.
    var onBoxes: ((Key) -> Void)?
    /// The windows, or which pages are showing in them, changed.
    var onState: (() -> Void)?
    /// From the extension's own little window: keep out of this site, or
    /// no longer.
    var onKeepOut: ((String, Bool) -> Void)?
    /// A browser came on the line, or went off it.
    var onConnection: (() -> Void)?
    /// An extension said which version it is (as it comes on the line).
    var onVersion: ((_ line: Int, _ version: String) -> Void)?

    /// Tells the extension on a line to start itself again from the files
    /// it was loaded from (which the app has just brought up to date).
    func reload(line: Int) { send(["type": "reload"], to: line) }

    /// (SPIDER_PAGE_PORT=n, for testing: that one port instead, so a test
    /// run and an extension built to match keep to themselves.)
    static let ports: [UInt16] = ProcessInfo.processInfo.environment["SPIDER_PAGE_PORT"].flatMap { UInt16($0) }.map { [$0] }
        ?? [47219, 47220, 47221]
    /// Who the extension is, in every browser it is added to: the name a
    /// browser makes of the key in Extension/manifest.json. (The Chrome Web
    /// Store gives a published one a name of its own: that goes here too,
    /// when there is one.)
    static let extensions: Set<String> = ["iokbniboloadkmfjlikjdiofbcfhfadc"]
    /// The most browsers on the line at once, the most pages kept for each,
    /// and the biggest message taken (a page's boxes are a few thousand
    /// characters).
    private static let mostLines = 8
    private static let mostPages = 48
    private static let biggest = 256 * 1024
    private var listener: NWListener?
    private var connections: [Int: NWConnection] = [:]
    /// The lines that are up (main thread's copy).
    private var lines: Set<Int> = []
    private var nextLine = 1
    private let queue = DispatchQueue(label: "spider.bridge", qos: .userInitiated)
    private var portIndex = 0
    /// Whether the line is meant to be up (start() to stop()), so a late
    /// failure or a retry does not bring it back after it was put down.
    private var wanted = false
    /// How many sites each line has asked to keep out of, so far.
    private var keepOutsSaid: [Int: Int] = [:]
    private static let mostKeepOuts = 200
    private static let longestHost = 253
    private var config: (on: Bool, blocked: [String]) = (false, [])

    var running: Bool { listener != nil }

    func start() {
        wanted = true
        guard listener == nil, portIndex < PageBridge.ports.count else { return }
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = PageBridge.biggest
        // The extension only. (SPIDER_PAGE_ANY_ORIGIN=1, for testing: any
        // extension, and who each was is said.)
        let anyone = ProcessInfo.processInfo.environment["SPIDER_PAGE_ANY_ORIGIN"] == "1"
        ws.setClientRequestHandler(queue) { _, headers in
            let origin = headers.first { $0.name.lowercased() == "origin" }?.value ?? ""
            let prefix = "chrome-extension://"
            var ok = origin.hasPrefix(prefix) && PageBridge.extensions.contains(String(origin.dropFirst(prefix.count)))
            if anyone {
                fputs("inside: a line from \(origin)\(ok ? "" : " (not the extension)")\n", stderr)
                ok = origin.hasPrefix(prefix)
            }
            return NWProtocolWebSocket.Response(status: ok ? .accept : .reject, subprotocol: nil)
        }
        let params = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        guard let port = NWEndpoint.Port(rawValue: PageBridge.ports[portIndex]),
              let l = try? NWListener(using: params, on: port) else { tryNextPort(); return }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                DispatchQueue.main.async {
                    // (Only if it is still the line in use: not one that was
                    // put down, or put up again, since.)
                    guard let self, self.listener === l else { return }
                    self.listener = nil
                    self.tryNextPort()
                }
            }
        }
        l.start(queue: queue)
        listener = l
    }

    private func tryNextPort() {
        listener?.cancel()
        listener = nil
        guard wanted else { return }
        portIndex += 1
        guard portIndex < PageBridge.ports.count else {
            // Every port busy: try them all again in a while.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.wanted, self.listener == nil else { return }
                self.portIndex = 0
                self.start()
            }
            return
        }
        start()
    }

    func stop() {
        wanted = false
        listener?.cancel()
        listener = nil
        portIndex = 0
        queue.async { [weak self] in
            self?.connections.values.forEach { $0.cancel() }
            self?.connections = [:]
        }
        pages = [:]
        windows = [:]
        showing = [:]
        keptOut = [:]
        keepOutsSaid = [:]
        lines = []
    }

    /// What the extension is to do: report at all, and the sites whose
    /// pages it is never to ask anything of.
    func configure(on: Bool, blocked: [String]) {
        guard on != config.on || blocked != config.blocked else { return }
        config = (on, blocked)
        broadcast(configMessage)
    }

    private var configMessage: [String: Any] { ["type": "config", "on": config.on, "blocked": config.blocked] }

    /// The browser window a page is showing in.
    func window(of page: Page) -> Window? {
        windows[page.key.line]?.first { $0.id == page.window }
    }

    /// The page showing in one of a browser's windows.
    func page(line: Int, window: Int) -> Page? {
        pages.values.first { $0.key.line == line && $0.window == window }
    }

    // MARK: The line

    private func accept(_ c: NWConnection) {
        if connections.count >= PageBridge.mostLines {
            // (Ones not yet through the handshake give way to a new one.)
            for (k, o) in connections where o.state != .ready { o.cancel(); connections[k] = nil }
            guard connections.count < PageBridge.mostLines else { c.cancel(); return }
        }
        let line = nextLine
        nextLine += 1
        connections[line] = c
        c.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.lines.insert(line)
                    self.send(self.configMessage, to: line)
                    self.onConnection?()
                }
            case .failed, .cancelled:
                self?.queue.async { self?.connections[line] = nil }
                DispatchQueue.main.async {
                    guard let self, self.lines.remove(line) != nil else { return }
                    let had = self.pages.keys.filter { $0.line == line }
                    for k in had { self.pages[k] = nil }
                    self.showing = self.showing.filter { $0.key.line != line }
                    self.windows[line] = nil
                    self.keptOut[line] = nil
                    self.keepOutsSaid[line] = nil
                    self.onConnection?()
                    self.onState?()
                }
            default: break
            }
        }
        c.start(queue: queue)
        // One that has not got through the handshake in a few seconds is let go.
        queue.asyncAfter(deadline: .now() + 5) { if c.state != .ready { c.cancel() } }
        receive(c, line)
    }

    private func receive(_ c: NWConnection, _ line: Int) {
        c.receiveMessage { [weak self] data, _, _, error in
            if let data, !data.isEmpty,
               let m = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                // (Made sense of here, off the main thread: a scrolling
                // page says where everything is sixty times a second.)
                let parsed = PageBridge.parse(m, line: line)
                DispatchQueue.main.async { self?.handle(parsed, line: line) }
            }
            if error == nil { self?.receive(c, line) } else { c.cancel() }
        }
    }

    private func send(_ m: [String: Any], to line: Int) {
        guard let data = try? JSONSerialization.data(withJSONObject: m) else { return }
        queue.async { [weak self] in
            guard let c = self?.connections[line] else { return }
            let meta = NWProtocolWebSocket.Metadata(opcode: .text)
            let ctx = NWConnection.ContentContext(identifier: "text", metadata: [meta])
            c.send(content: data, contentContext: ctx, isComplete: true, completion: .idempotent)
        }
    }

    private func broadcast(_ m: [String: Any]) {
        for line in lines { send(m, to: line) }
    }

    // MARK: What it says

    private enum Said {
        case boxes(Page)
        case state(windows: [Window], showing: [(tab: Int, window: Int)], keptOut: [Int])
        case keepOut(String, Bool)
        case hello(String)
        case nothing
    }

    /// A number, if it is one that makes sense for anything here (not
    /// infinite, not astronomically big): whatever is on the other end of
    /// the line, nothing it says may be more than it seems.
    private static func num(_ v: Any?) -> CGFloat? {
        let d: Double
        if let x = v as? Double { d = x } else if let i = v as? Int { d = Double(i) } else if let n = v as? NSNumber { d = n.doubleValue } else { return nil }
        guard d.isFinite, abs(d) < 1e12 else { return nil }
        return CGFloat(d)
    }

    private static func int(_ v: Any?) -> Int? { num(v).flatMap { Int(exactly: $0.rounded(.towardZero)) } }

    /// A place and a size on a screen: within a hundred thousand points of
    /// the main display, and no bigger than twenty thousand a side.
    private static func place(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect? {
        guard abs(x) < 100_000, abs(y) < 100_000, w >= 0, h >= 0, w <= 20_000, h <= 20_000 else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private static func parse(_ m: [String: Any], line: Int) -> Said {
        switch m["type"] as? String {
        case "boxes":
            guard let tab = int(m["tab"]), let win = int(m["win"]), let v = m["v"] as? [String: Any],
                  let vw = num(v["w"]), let vh = num(v["h"]) else { return .nothing }
            var p = Page(key: Key(line: line, tab: tab), window: win, host: (m["host"] as? String ?? "").lowercased())
            guard vw >= 1, vh >= 1, vw <= 20_000, vh <= 20_000 else { return .nothing }
            p.zoom = min(max(num(m["zoom"]) ?? 1, 0.2), 6)
            p.view = CGSize(width: vw, height: vh)
            p.outer = CGSize(width: min(max(num(v["ow"]) ?? 0, 0), 20_000), height: min(max(num(v["oh"]) ?? 0, 0), 20_000))
            if let i = v["inset"] as? [Any], i.count == 2, let x = num(i[0]), let y = num(i[1]), abs(x) < 20_000, abs(y) < 20_000 {
                p.inset = CGPoint(x: x, y: y)
            }
            p.why = m["why"] as? String
            var ids = Set<Int>()
            for case let b as [Any] in (m["b"] as? [Any]) ?? [] {
                guard b.count >= 11, let id = int(b[0]), let x = num(b[1]), let y = num(b[2]), let w = num(b[3]), let h = num(b[4]),
                      let flags = int(b[5]), let radius = num(b[6]),
                      let cx = num(b[7]), let cy = num(b[8]), let cw = num(b[9]), let ch = num(b[10]),
                      abs(x) < 1_000_000, abs(y) < 1_000_000, w >= 0, h >= 0, w <= 1_000_000, h <= 1_000_000,
                      let clip = place(cx, cy, cw, ch), ids.insert(id).inserted else { continue }
                // (A box may be far bigger than any screen — a column of a
                // long page, most of it scrolled out of sight — where what
                // it shows in may not.)
                let rect = CGRect(x: x, y: y, width: w, height: h)
                p.boxes.append(Box(id: id, rect: rect, clip: clip, flags: flags, radius: min(max(radius, 0), 1000)))
                if p.boxes.count >= 160 { break }
            }
            return .boxes(p)
        case "state":
            var ws: [Window] = []
            for case let w as [String: Any] in (m["windows"] as? [Any]) ?? [] {
                guard let id = int(w["id"]), let l = num(w["left"]), let t = num(w["top"]),
                      let wd = num(w["width"]), let h = num(w["height"]), let frame = place(l, t, wd, h), ws.count < 64 else { continue }
                ws.append(Window(id: id, frame: frame,
                                 state: w["state"] as? String ?? "normal", focused: w["focused"] as? Bool ?? false))
            }
            func pairs(_ v: Any?) -> [(Int, Int)] {
                ((v as? [Any]) ?? []).compactMap { e in
                    guard let a = e as? [Any], a.count == 2, let t = int(a[0]), let w = int(a[1]) else { return nil }
                    return (t, w)
                }
            }
            return .state(windows: ws, showing: pairs(m["showing"]).map { (tab: $0.0, window: $0.1) },
                          keptOut: pairs(m["keptOut"]).map { $0.1 })
        case "hello":
            return .hello(m["version"] as? String ?? "")
        case "keepOut":
            guard let host = m["host"] as? String, !host.isEmpty, host.count <= PageBridge.longestHost else { return .nothing }
            return .keepOut(host.lowercased(), m["on"] as? Bool ?? true)
        default:
            return .nothing
        }
    }

    private func handle(_ said: Said, line: Int) {
        guard lines.contains(line) else { return }
        switch said {
        case .boxes(let p):
            let was = pages[p.key]
            // (No more pages kept for a browser than it could be showing.)
            if was == nil, pages.keys.filter({ $0.line == line }).count >= PageBridge.mostPages { return }
            pages[p.key] = p
            showing[p.key] = p.window
            if was?.boxes != p.boxes || was?.inset != p.inset || was?.view != p.view || was?.zoom != p.zoom || was?.why != p.why
                || was?.window != p.window {
                onBoxes?(p.key)
            }
            // A page there for the first time, in another window, or gone
            // out of sight or come back into it: which window on the screen
            // is showing which page may want working out afresh.
            if was == nil || was?.window != p.window || was?.why != p.why { onState?() }
        case .state(let ws, let tabs, let kept):
            windows[line] = ws
            keptOut[line] = Set(kept)
            let live = Set(tabs.map { Key(line: line, tab: $0.tab) })
            showing = showing.filter { $0.key.line != line }
            for t in tabs { showing[Key(line: line, tab: t.tab)] = t.window }
            for k in pages.keys where k.line == line && !live.contains(k) { pages[k] = nil }
            for t in tabs { pages[Key(line: line, tab: t.tab)]?.window = t.window }
            onState?()
        case .keepOut(let host, let on):
            keepOutsSaid[line, default: 0] += 1
            guard keepOutsSaid[line]! <= PageBridge.mostKeepOuts else { return }
            onKeepOut?(host, on)
        case .hello(let version):
            onVersion?(line, version)
        case .nothing:
            break
        }
    }
}
