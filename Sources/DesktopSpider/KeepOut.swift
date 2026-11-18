import AppKit

// MARK: - Apps and sites to keep out of
//
// Climbing inside apps is for the windows you don't mind it wandering
// about in. The ones you do mind go on this list: apps, whose windows it
// then treats as it always did (their edges, nothing in them — and nothing
// in them is asked about), and web sites, whose pages the browser
// extension is told never to report on.

final class KeepOutController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate, NSTextFieldDelegate {
    /// Kept out of from the start: where passwords live.
    static let appsAtFirst = [
        "com.apple.keychainaccess", "com.apple.Passwords", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal",
    ]

    /// What those are called, for the list, where one is not on this Mac
    /// to say for itself.
    private static let names = [
        "com.apple.keychainaccess": "Keychain Access", "com.apple.Passwords": "Passwords", "com.1password.1password": "1Password",
        "com.agilebits.onepassword7": "1Password 7", "com.bitwarden.desktop": "Bitwarden", "com.lastpass.LastPass": "LastPass",
        "com.dashlane.dashlanephonefinal": "Dashlane",
    ]

    /// The lists were changed here.
    var onChange: ((_ apps: [String], _ sites: [String]) -> Void)?

    private var apps: [String] = []
    private var sites: [String] = []
    private var window: NSWindow?
    private let appTable = NSTableView()
    private let siteTable = NSTableView()
    private let siteField = NSTextField()
    private let addApp = NSPopUpButton(frame: .zero, pullsDown: true)
    private let removeApp = NSButton(title: "Remove", target: nil, action: nil)
    private let removeSite = NSButton(title: "Remove", target: nil, action: nil)

    /// A site as it is kept: the bare name, whatever was typed or pasted
    /// ("https://www.Example.com/inbox" is "example.com"). Nil if there is
    /// no name in it.
    static func site(from typed: String) -> String? {
        var s = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if let end = s.firstIndex(where: { "/?#".contains($0) }) { s = String(s[..<end]) }
        if let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        if let colon = s.firstIndex(of: ":") { s = String(s[..<colon]) }
        if s.hasPrefix("www.") { s = String(s.dropFirst(4)) }
        while s.hasSuffix(".") { s.removeLast() }
        while s.hasPrefix("*.") || s.hasPrefix(".") { s = String(s.drop(while: { $0 == "*" || $0 == "." })) }
        // (A name with letters outside the plain ones is kept the way a
        // browser has it: "bücher.de" is "xn--bcher-kva.de" to the page.)
        if !s.allSatisfy(\.isASCII), let host = URL(string: "https://\(s)")?.host, host.allSatisfy(\.isASCII) { s = host.lowercased() }
        // (Still not in plain letters — an older macOS, which leaves such a
        // name as typed: no entry is better than one that can never match.)
        guard !s.isEmpty, s.count <= 253, s.allSatisfy(\.isASCII), !s.contains(" "),
              s.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return s
    }

    /// The lists as they stand (set from outside as well: the menu's own
    /// "Keep Out of…" buttons, the extension's tick box).
    func show(apps: [String], sites: [String]) {
        self.apps = apps
        self.sites = sites
        appTable.reloadData()
        siteTable.reloadData()
        sync()
    }

    func present() {
        if window == nil { build() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func changed() {
        appTable.reloadData()
        siteTable.reloadData()
        sync()
        onChange?(apps, sites)
    }

    private func sync() {
        removeApp.isEnabled = appTable.selectedRow >= 0
        removeSite.isEnabled = siteTable.selectedRow >= 0
    }

    // MARK: The window

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 520),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Keep Out"
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.minSize = NSSize(width: 380, height: 420)
        w.center()

        func heading(_ s: String) -> NSTextField {
            let l = NSTextField(labelWithString: s)
            l.font = .systemFont(ofSize: 13, weight: .semibold)
            return l
        }
        func note(_ s: String) -> NSTextField {
            let l = NSTextField(wrappingLabelWithString: s)
            l.font = .systemFont(ofSize: 11)
            l.textColor = .secondaryLabelColor
            return l
        }
        func scroll(_ table: NSTableView, row: CGFloat) -> NSScrollView {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c"))
            col.resizingMask = .autoresizingMask
            table.addTableColumn(col)
            table.headerView = nil
            table.rowHeight = row
            table.dataSource = self
            table.delegate = self
            table.style = .inset
            table.usesAlternatingRowBackgroundColors = false
            let sv = NSScrollView()
            sv.documentView = table
            sv.hasVerticalScroller = true
            sv.borderType = .bezelBorder
            sv.translatesAutoresizingMaskIntoConstraints = false
            sv.heightAnchor.constraint(greaterThanOrEqualToConstant: 110).isActive = true
            return sv
        }

        addApp.target = self
        addApp.action = #selector(pickedApp(_:))
        (addApp.cell as? NSPopUpButtonCell)?.arrowPosition = .arrowAtBottom
        addApp.menu?.delegate = nil
        NotificationCenter.default.addObserver(self, selector: #selector(fillApps), name: NSPopUpButton.willPopUpNotification, object: addApp)
        fillApps()
        removeApp.target = self
        removeApp.action = #selector(removeSelectedApp)
        removeSite.target = self
        removeSite.action = #selector(removeSelectedSite)
        siteField.placeholderString = "example.com"
        siteField.target = self
        siteField.action = #selector(addSite)
        siteField.delegate = self
        let addSiteButton = NSButton(title: "Add", target: self, action: #selector(addSite))

        let appButtons = NSStackView(views: [addApp, removeApp, NSView()])
        let siteButtons = NSStackView(views: [siteField, addSiteButton, removeSite])
        siteField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [
            heading("Apps"),
            note("Nothing inside these apps' windows is climbed on, or asked about. Their windows are still furniture: it walks their edges as ever."),
            scroll(appTable, row: 26), appButtons,
            heading("Web Sites"),
            note("Pages on these sites — and everything under them: \"example.com\" covers \"mail.example.com\" too — are never reported on by the browser extension."),
            scroll(siteTable, row: 22), siteButtons,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(18, after: appButtons)
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for v in stack.arrangedSubviews where !(v is NSTextField) || v === siteField {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36).isActive = true
        }
        for v in stack.arrangedSubviews { if let l = v as? NSTextField, l !== siteField { l.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -36).isActive = true } }
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        w.contentView = content
        window = w
        appTable.reloadData()
        siteTable.reloadData()
        sync()
    }

    /// The apps that are open now (and not on the list already), to pick
    /// one from — and "Choose…", for any other.
    @objc private func fillApps() {
        addApp.removeAllItems()
        addApp.addItem(withTitle: "Add an App…")
        let own = Bundle.main.bundleIdentifier
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != own && !apps.contains($0.bundleIdentifier!) }
            .sorted { ($0.localizedName ?? "") .localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
        var seen = Set<String>()
        for a in running where seen.insert(a.bundleIdentifier!).inserted {
            let item = NSMenuItem(title: a.localizedName ?? a.bundleIdentifier!, action: nil, keyEquivalent: "")
            item.representedObject = a.bundleIdentifier
            if let icon = a.icon?.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
            addApp.menu?.addItem(item)
        }
        addApp.menu?.addItem(.separator())
        addApp.menu?.addItem(NSMenuItem(title: "Choose…", action: nil, keyEquivalent: ""))
    }

    @objc private func pickedApp(_ sender: NSPopUpButton) {
        guard let item = sender.selectedItem else { return }
        if let id = item.representedObject as? String {
            if !apps.contains(id) { apps.append(id); changed() }
            return
        }
        guard item.title == "Choose…" else { return }
        let open = NSOpenPanel()
        open.allowedContentTypes = [.application]
        open.directoryURL = URL(fileURLWithPath: "/Applications")
        open.allowsMultipleSelection = true
        open.prompt = "Keep Out"
        guard open.runModal() == .OK else { return }
        for url in open.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !apps.contains(id) { apps.append(id) }
        }
        changed()
    }

    @objc private func removeSelectedApp() {
        let rows = appTable.selectedRowIndexes
        guard !rows.isEmpty else { return }
        apps = apps.enumerated().filter { !rows.contains($0.offset) }.map(\.element)
        changed()
    }

    @objc private func addSite() {
        guard let host = KeepOutController.site(from: siteField.stringValue) else {
            if !siteField.stringValue.isEmpty { NSSound.beep() }
            return
        }
        siteField.stringValue = ""
        if !sites.contains(host) { sites.append(host); changed() }
    }

    @objc private func removeSelectedSite() {
        let rows = siteTable.selectedRowIndexes
        guard !rows.isEmpty else { return }
        sites = sites.enumerated().filter { !rows.contains($0.offset) }.map(\.element)
        changed()
    }

    // MARK: The lists

    func numberOfRows(in tableView: NSTableView) -> Int { tableView === appTable ? apps.count : sites.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        cell.textField = text
        var leading = cell.leadingAnchor
        var gap: CGFloat = 2
        if tableView === appTable, row < apps.count {
            let id = apps[row]
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            text.stringValue = url.map { ($0.lastPathComponent as NSString).deletingPathExtension } ?? KeepOutController.names[id] ?? id
            // (Not on this Mac: its identifier, greyed.)
            if url == nil { text.textColor = .secondaryLabelColor }
            let image = NSImageView()
            image.image = url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 18), image.heightAnchor.constraint(equalToConstant: 18),
            ])
            leading = image.trailingAnchor
            gap = 7
        } else if row < sites.count {
            text.stringValue = sites[row]
        }
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leading, constant: gap), text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { sync() }
}
