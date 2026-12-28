import Cocoa

extension DeskApp {
    @objc func showRecents() {
        guard !busy, window.attachedSheet == nil else { return }
        window.makeKeyAndOrderFront(nil)
        RecentPapers(self).present()
    }
}

private struct RecentPaper {
    let item: Payload
    let root: String
    let title: String
    let opened: Date
    let inLibrary: Bool

    // A path may be on a slow external volume. Check metadata away from AppKit.
    static func available(_ rows: [Payload], library: String) -> [RecentPaper] {
        let fractional = ISO8601DateFormatter(), seconds = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return rows.compactMap { row -> RecentPaper? in
            guard let raw = row["opened"] as? String, !raw.isEmpty,
                  let opened = fractional.date(from: raw) ?? seconds.date(from: raw),
                  let root = row["root"] as? String, root.hasPrefix("/"),
                  !root.split(separator: "/").contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) else { return nil }
            do {
                let attrs = try FileManager.default.attributesOfItem(atPath: root)
                guard attrs[.type] as? FileAttributeType == .typeRegular else { return nil }
            } catch {
                // A blocked project can be reopened through the system folder picker.
                guard (error as? CocoaError)?.code == .fileReadNoPermission else { return nil }
            }
            let file = (root as NSString).lastPathComponent
            let name = (row["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return RecentPaper(item: row, root: root, title: name.isEmpty || file == name ? file : name + "  ·  " + file,
                               opened: opened, inLibrary: root.hasPrefix(library + "/"))
        }.sorted { $0.opened > $1.opened }
    }
}

private final class RecentTable: NSTableView {
    var menuForRow: ((Int) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        let index = row(at: convert(event.locationInWindow, from: nil))
        guard index >= 0 else { return nil }
        selectRowIndexes([index], byExtendingSelection: false)
        return menuForRow?(index)
    }
}

private final class RecentPapers: NSObject, NSTableViewDelegate, NSTableViewDataSource, NSSearchFieldDelegate {
    private let app: DeskApp
    private let sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 710, height: 480),
                                styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let search = NSSearchField()
    private let table = RecentTable()
    private let empty = NSTextField(labelWithString: "Loading recent documents…")
    private let total = NSTextField(labelWithString: "")
    private let openButton = NSButton()
    private let addButton = NSButton()
    private var papers = [RecentPaper]()
    private var visible = [RecentPaper]()
    private var removing = false
    private var next: (() -> Void)?

    init(_ app: DeskApp) { self.app = app }

    func present() {
        sheet.title = "Open Recent"
        sheet.minSize = NSSize(width: 555, height: 320)
        sheet.appearance = NSAppearance(named: .aqua)
        sheet.backgroundColor = .white
        sheet.hidesOnDeactivate = false
        let title = NSTextField(labelWithString: "Open Recent")
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.textColor = BrowserPalette.ink
        total.textColor = BrowserPalette.secondary
        total.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        search.placeholderString = "Search name or path"
        search.setAccessibilityLabel("Search recent documents")
        search.widthAnchor.constraint(equalToConstant: 225).isActive = true
        search.delegate = self
        let header = NSStackView(views: [title, total, NSView(), search])
        let column = NSTableColumn(identifier: .init("document"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 54
        table.dataSource = self
        table.delegate = self
        table.menuForRow = { [weak self] in self?.menu($0) }
        table.setAccessibilityLabel("Recent documents")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(dismiss))
        cancel.keyEquivalent = "\u{1b}"
        addButton.title = "Add to Library"
        addButton.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: nil)
        addButton.imagePosition = .imageLeading
        addButton.target = self
        addButton.action = #selector(add)
        openButton.title = "Open"
        openButton.bezelColor = BrowserPalette.accent
        openButton.target = self
        openButton.action = #selector(openSelected)
        openButton.keyEquivalent = "\r"
        openButton.widthAnchor.constraint(equalToConstant: 90).isActive = true
        for button in [addButton, cancel, openButton] { button.bezelStyle = .rounded }
        let footer = NSStackView(views: [addButton, NSView(), cancel, openButton])
        let content = sheet.contentView!
        var top = content.topAnchor
        for view in [header, scroll, footer] as [NSView] {
            content.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
                view.topAnchor.constraint(equalTo: top, constant: 15)
            ])
            top = view.bottomAnchor
        }
        top.constraint(equalTo: content.bottomAnchor, constant: -15).isActive = true
        empty.textColor = BrowserPalette.secondary
        empty.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(empty)
        NSLayoutConstraint.activate([
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
        updateButtons()
        sheet.initialFirstResponder = search
        app.window.beginSheet(sheet) { [self] _ in
            // AppKit still reports this sheet as attached during completion.
            if let next { DispatchQueue.main.async { next() } }
        }
        let base = app.libraryRoot.path
        app.call(["recents"]) { [weak self] value in
            guard let rows = value as? [Payload] else { self?.dismiss(); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let result = RecentPaper.available(rows, library: base)
                DispatchQueue.main.async { [weak self] in
                    self?.papers = result
                    self?.filter()
                }
            }
        }
    }

    private var selected: RecentPaper? {
        visible.indices.contains(table.selectedRow) ? visible[table.selectedRow] : nil
    }
    private func updateButtons() {
        openButton.isEnabled = !removing && selected != nil
        addButton.isEnabled = !removing && selected?.inLibrary == false
    }
    private func filter() {
        let old = selected?.root
        let term = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = term.hasPrefix("~/") ? (term as NSString).expandingTildeInPath : term
        visible = papers.filter { query.isEmpty || $0.title.localizedStandardContains(query)
            || $0.root.localizedStandardContains(query) }
        total.stringValue = String(visible.count)
        empty.isHidden = !visible.isEmpty
        empty.stringValue = papers.isEmpty ? "No recent documents" : "No matching documents"
        table.reloadData()
        if !visible.isEmpty {
            let row = visible.firstIndex { $0.root == old } ?? 0
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        } else { table.deselectAll(nil) }
        updateButtons()
    }
    func controlTextDidChange(_ obj: Notification) { filter() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.insertNewline(_:)) { openSelected(); return true }
        if command == #selector(NSResponder.cancelOperation(_:)) { dismiss(); return true }
        if command == #selector(NSResponder.moveDown(_:)), selected != nil {
            sheet.makeFirstResponder(table)
            return true
        }
        return false
    }
    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }
    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard visible.indices.contains(row) else { return nil }
        let paper = visible[row]
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        icon.contentTintColor = BrowserPalette.accent
        let title = NSButton(title: paper.title, target: self, action: #selector(openTitle(_:)))
        title.isBordered = false
        title.alignment = .left
        title.contentTintColor = BrowserPalette.ink
        title.font = .systemFont(ofSize: 14, weight: .medium)
        let path = NSTextField(labelWithString: (paper.root as NSString).abbreviatingWithTildeInPath)
        path.font = .systemFont(ofSize: 12)
        path.textColor = BrowserPalette.secondary
        for field in [title, path] as [NSControl] {
            field.cell?.lineBreakMode = .byTruncatingMiddle
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let details = NSStackView(views: [title, path])
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 2
        let location = NSTextField(labelWithString: paper.inLibrary ? "In Library" : "External")
        location.textColor = paper.inLibrary ? BrowserPalette.accent : BrowserPalette.secondary
        location.font = .systemFont(ofSize: 12, weight: .medium)
        let time = NSTextField(labelWithString: DateFormatter.localizedString(from: paper.opened, dateStyle: .medium, timeStyle: .short))
        time.font = .systemFont(ofSize: 11)
        time.textColor = BrowserPalette.secondary
        time.setContentCompressionResistancePriority(.required, for: .horizontal)
        let meta = NSStackView(views: [location, time])
        meta.orientation = .vertical
        meta.alignment = .trailing
        meta.spacing = 4
        let line = NSStackView(views: [icon, details, NSView(), meta])
        line.spacing = 10
        line.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        line.toolTip = paper.root
        return line
    }

    private func menu(_ row: Int) -> NSMenu? {
        guard !removing, visible.indices.contains(row) else { return nil }
        let menu = NSMenu()
        func item(_ name: String, _ action: Selector) {
            menu.addItem(withTitle: name, action: action, keyEquivalent: "").target = self
        }
        item("Open", #selector(openSelected))
        if !visible[row].inLibrary { item("Add to Library", #selector(add)) }
        item("Show in Finder", #selector(reveal))
        menu.addItem(.separator())
        item("Remove from Recent", #selector(forget))
        return menu
    }
    @objc private func dismiss() { sheet.sheetParent?.endSheet(sheet) }
    @objc private func openTitle(_ sender: NSButton) {
        let row = table.row(for: sender)
        guard visible.indices.contains(row) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        openSelected()
    }
    @objc private func openSelected() {
        guard !removing, let paper = selected else { return }
        next = { [app] in app.openLibraryItem(paper.item) }
        dismiss()
    }
    @objc private func add() {
        guard !removing, let paper = selected, !paper.inLibrary else { return }
        next = { [app] in app.addRecentToLibrary(paper.item) }
        dismiss()
    }
    @objc private func reveal() {
        if let paper = selected { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: paper.root)]) }
    }
    @objc private func forget() {
        guard !removing, let paper = selected else { return }
        removing = true
        updateButtons()
        app.call(["forget-recent", paper.root]) { [weak self] result in
            guard let self else { return }
            if result != nil { self.papers.removeAll { $0.root == paper.root } }
            self.removing = false
            self.filter()
        }
    }
}
