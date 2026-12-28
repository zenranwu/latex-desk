import Cocoa

/// Read-only viewer for immutable snapshots shared with the Workshop editor.
final class DeskHistory: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private struct Version {
        let id: String
        let name: String
        let reason: String
        let timestamp: String
        let count: Int
        var title: String { name.isEmpty ? reason : name }
        var subtitle: String { "\(timestamp)   ·   \(count) \(count == 1 ? "file" : "files")" }
    }

    private let app: DeskApp
    private let projectPath: String
    private let table = NSTableView()
    private let named = NSButton(checkboxWithTitle: "Named only", target: nil, action: nil)
    private let rename = NSButton()
    private let compare = NSButton()
    private let heading = NSTextField(labelWithString: "")
    private let footer = NSTextField(labelWithString: "")
    private let files = NSPopUpButton()
    private let source = WritingSource()
    private var versions = [Version]()
    private var visible = [Version]()
    private var anchor: Version?
    private var selection: Version? { visible.indices.contains(table.selectedRow) ? visible[table.selectedRow] : nil }
    private var listRequest = 0
    private var contentRequest = 0
    private var updating = false

    // The helper runs in a new process per invocation. Serialize mutations per
    // project to preserve revision order and prevent concurrent label updates.
    private typealias Job = () -> Void
    private static var queues = [String: [Job]]()
    private static let updated = Notification.Name("DeskHistoryUpdated")
    private static var onDrain: Job?

    static func finishPending(_ completion: @escaping () -> Void) -> Bool {
        guard !queues.isEmpty else { return false }
        onDrain = completion
        return true
    }

    private static func enqueue(_ app: DeskApp, _ path: String, _ args: [String], done: @escaping () -> Void = {}) {
        let work = {
            app.call(["native-tool", path] + args) { value in
                done()
                if let revision = value as? [String: Any], let id = revision["id"] as? String {
                    NotificationCenter.default.post(name: updated, object: path, userInfo: ["id": id])
                }
                queues[path]?.removeFirst()
                if let next = queues[path]?.first {
                    next()
                } else {
                    queues.removeValue(forKey: path)
                    if queues.isEmpty, let completion = onDrain {
                        onDrain = nil
                        completion()
                    }
                }
            }
        }
        queues[path, default: []].append(work)
        if queues[path]?.count == 1 { work() }
    }

    static func capture(app: DeskApp, projectPath: String, reason: String, file: String? = nil, data: Data? = nil) {
        var args = ["capture", reason]
        var staged: URL?
        if let file, let data {
            let temp = URL(fileURLWithPath: projectPath).deletingLastPathComponent()
                .appendingPathComponent("save-\(UUID().uuidString).tmp")
            guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                app.failure("Could not record the saved source in History. Existing versions are unchanged.")
                return
            }
            args += [file, temp.path]
            staged = temp
        }
        enqueue(app, projectPath, args) {
            if let staged { try? FileManager.default.removeItem(at: staged) }
        }
    }

    init(app: DeskApp, projectPath: String) {
        self.app = app
        self.projectPath = projectPath
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1050, height: 670),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Source History"
        if let data = try? Data(contentsOf: URL(fileURLWithPath: projectPath)),
           let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let root = manifest["root"] as? String {
            let url = URL(fileURLWithPath: root)
            window.title += " — \(url.deletingLastPathComponent().lastPathComponent) / \(url.lastPathComponent)"
        }
        window.appearance = NSAppearance(named: .aqua)
        window.minSize = NSSize(width: 810, height: 445)
        window.isReleasedWhenClosed = false
        window.center()
        layout(window.contentView!)
        NotificationCenter.default.addObserver(self, selector: #selector(didCapture), name: Self.updated, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        loadVersions(prefer: nil)
    }

    private func layout(_ view: NSView) {
        func button(_ title: String, _ action: Selector, _ control: NSButton = NSButton()) -> NSButton {
            control.title = title
            control.target = self
            control.action = action
            control.bezelStyle = .rounded
            return control
        }
        func line(_ items: [NSView]) -> NSStackView {
            let row = NSStackView(views: items)
            row.spacing = 10
            row.distribution = .fill
            return row
        }
        let title = NSTextField(labelWithString: "Versions")
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        named.target = self
        named.action = #selector(filter)
        let controls = line([title, named, NSView(), button("Refresh", #selector(refresh)),
                             button("Save named version…", #selector(newName))])
        let column = NSTableColumn(identifier: .init("version"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.style = .inset
        table.intercellSpacing = NSSize(width: 0, height: 3)
        table.rowHeight = 48
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Saved versions")
        let list = NSScrollView()
        list.documentView = table
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.borderType = .noBorder
        list.widthAnchor.constraint(equalToConstant: 265).isActive = true
        let actions = line([button("Name…", #selector(changeName), rename), NSView(),
                            button("Compare…", #selector(toggleCompare), compare)])
        let sidebar = NSStackView(views: [list, actions])
        sidebar.orientation = .vertical
        sidebar.alignment = .leading
        sidebar.spacing = 10

        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.lineBreakMode = .byTruncatingMiddle
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        files.target = self
        files.action = #selector(openFile)
        files.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        files.setAccessibilityLabel("Snapshot file")
        let lock = NSImageView(image: NSImage(systemSymbolName: "lock", accessibilityDescription: "Read only")!)
        lock.contentTintColor = .secondaryLabelColor
        lock.widthAnchor.constraint(equalToConstant: 16).isActive = true
        files.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let picker = line([lock, files])
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 440))
        scroll.autohidesScrollers = true
        source.install(in: scroll)
        source.isEditable = false
        source.isSelectable = true
        source.allowsUndo = false
        source.setAccessibilityLabel("Read-only source history")
        footer.font = .systemFont(ofSize: 12)
        footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail
        footer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let reading = NSStackView(views: [heading, picker, scroll, footer])
        reading.orientation = .vertical
        reading.alignment = .leading
        reading.spacing = 9
        let body = line([sidebar, reading])
        body.alignment = .top
        body.spacing = 18
        let root = NSStackView(views: [controls, body])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 15
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            controls.widthAnchor.constraint(equalTo: root.widthAnchor),
            body.widthAnchor.constraint(equalTo: root.widthAnchor),
            sidebar.widthAnchor.constraint(equalTo: list.widthAnchor),
            sidebar.heightAnchor.constraint(equalTo: body.heightAnchor),
            actions.widthAnchor.constraint(equalTo: sidebar.widthAnchor),
            reading.heightAnchor.constraint(equalTo: body.heightAnchor),
            heading.widthAnchor.constraint(equalTo: reading.widthAnchor),
            picker.widthAnchor.constraint(equalTo: reading.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: reading.widthAnchor),
            footer.widthAnchor.constraint(equalTo: reading.widthAnchor)
        ])
    }

    @objc private func didCapture(_ note: Notification) {
        guard note.object as? String == projectPath, window?.isVisible == true else { return }
        loadVersions(prefer: selection?.id ?? note.userInfo?["id"] as? String)
    }

    @objc private func refresh() {
        Self.capture(app: app, projectPath: projectPath, reason: "Refreshed saved source")
    }

    @objc func findInSource(_ sender: Any?) {
        window?.makeFirstResponder(source)
        let command = NSMenuItem()
        command.tag = NSTextFinder.Action.showFindInterface.rawValue
        source.performTextFinderAction(command)
    }

    private func loadVersions(prefer: String?) {
        listRequest += 1
        let ticket = listRequest
        app.call(["native-tool", projectPath, "versions"]) { [weak self] result in
            guard let self, ticket == self.listRequest, let rows = result as? [[String: Any]] else { return }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            self.versions = rows.compactMap { row in
                guard let id = row["id"] as? String, let created = row["created"] as? String,
                      let date = iso.date(from: created) else { return nil }
                return Version(id: id, name: row["label"] as? String ?? "", reason: row["reason"] as? String ?? "Saved",
                               timestamp: DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .medium),
                               count: row["count"] as? Int ?? 0)
            }
            self.populate(prefer)
        }
    }

    @objc private func filter() {
        anchor = nil
        populate(selection?.id)
    }

    private func populate(_ preferred: String?) {
        updating = true
        visible = named.state == .on ? versions.filter { !$0.name.isEmpty } : versions
        anchor = visible.first { $0.id == anchor?.id }
        table.reloadData()
        if !visible.isEmpty {
            let index = visible.firstIndex { $0.id == preferred } ?? 0
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            table.scrollRowToVisible(index)
        }
        updating = false
        showSelection()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = visible[row]
        let box = NSTableCellView()
        let name = NSTextField(labelWithString: (item.id == anchor?.id ? "↔  " : "") + item.title)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        let detail = NSTextField(labelWithString: item.subtitle)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        for label in [name, detail] {
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(label)
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 6).isActive = true
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -5).isActive = true
        }
        name.topAnchor.constraint(equalTo: box.topAnchor, constant: 6).isActive = true
        detail.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 3).isActive = true
        box.toolTip = item.title + "\n" + item.subtitle
        return box
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !updating { showSelection() }
    }

    @objc private func toggleCompare() {
        anchor = anchor == nil ? selection : nil
        populate(selection?.id)
    }

    private var ids: [String] {
        guard let selected = selection else { return [] }
        if let anchor, anchor.id != selected.id { return [selected.id, anchor.id].sorted() }
        return [selected.id]
    }

    private func showSelection() {
        contentRequest += 1
        let ticket = contentRequest
        let last = files.selectedItem?.representedObject as? String
        files.removeAllItems()
        source.string = ""
        rename.isEnabled = selection != nil
        compare.isEnabled = selection != nil && visible.count > 1
        compare.title = anchor == nil ? "Compare…" : "End comparison"
        guard let selected = selection else {
            heading.stringValue = named.state == .on ? "No named versions" : "No saved versions"
            footer.stringValue = "Save your source files to record a version."
            return
        }
        if let anchor, anchor.id != selected.id {
            heading.stringValue = [anchor, selected].sorted { $0.id < $1.id }.map {
                $0.name.isEmpty ? $0.timestamp : $0.name
            }.joined(separator: "  →  ")
        } else {
            heading.stringValue = anchor == nil ? selected.title + "   ·   " + selected.timestamp : "Choose a second version to compare"
        }
        heading.toolTip = heading.stringValue
        footer.stringValue = "Loading…"
        app.call(["native-tool", projectPath, "files"] + ids) { [weak self] value in
            guard let self, ticket == self.contentRequest else { return }
            guard let entries = value as? [[String: String]] else { self.footer.stringValue = "Version unavailable"; return }
            for entry in entries {
                guard let path = entry["file"], let kind = entry["kind"] else { continue }
                self.files.addItem(withTitle: kind.isEmpty ? path : path + "   ·   " + kind)
                self.files.lastItem?.representedObject = path
                if path == last { self.files.select(self.files.lastItem) }
            }
            self.openFile()
        }
    }

    @objc private func openFile() {
        contentRequest += 1
        let ticket = contentRequest
        let comparing = ids.count == 2
        source.string = ""
        guard let path = files.selectedItem?.representedObject as? String else {
            footer.stringValue = comparing ? "These versions have identical source files." : "No source files in this version."
            return
        }
        files.toolTip = path
        app.call(["native-tool", projectPath, "content", path] + ids) { [weak self] value in
            guard let self, ticket == self.contentRequest else { return }
            guard let result = value as? [String: Any], let text = result["text"] as? String else {
                self.footer.stringValue = "Source unavailable"
                return
            }
            self.source.string = text
            self.source.enclosingScrollView?.rulersVisible = !comparing
            self.source.updateSyntax(all: true)
            if comparing {
                self.shadeChanges(text)
                let added = result["added"] as? Int ?? 0, removed = result["removed"] as? Int ?? 0
                self.footer.stringValue = "+ \(added) added    − \(removed) removed    ·    Older → newer    ·    Read only"
            } else {
                self.footer.stringValue = "Read only    ·    Select Compare to see changes between two versions."
            }
            self.source.scrollToBeginningOfDocument(nil)
        }
    }

    private func shadeChanges(_ text: String) {
        let colors: [(String, NSColor)] = [
            ("+", NSColor.systemGreen.withAlphaComponent(0.16)),
            ("-", NSColor.systemRed.withAlphaComponent(0.13)),
            ("@", NSColor.systemBlue.withAlphaComponent(0.08))
        ]
        for (prefix, color) in colors {
            let pattern = "(?m)(?:^" + NSRegularExpression.escapedPattern(for: prefix) + "[^\\n]*(?:\\n|$))+"
            let re = try! NSRegularExpression(pattern: pattern)
            re.enumerateMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) { match, _, _ in
                guard let match else { return }
                self.source.layoutManager?.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: match.range)
            }
        }
    }

    @objc private func changeName() { prompt(selection) }
    @objc private func newName() { prompt(nil) }
    private func prompt(_ version: Version?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = version == nil ? "Save a named version" : "Name this version"
        alert.informativeText = version == nil ? "This records files already saved to disk. Save edits first with ⌘S." : "Leave the name empty to remove it. The saved source stays in History."
        let field = NSTextField(string: version?.name ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 340, height: 26)
        field.placeholderString = "e.g. Submitted draft"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard let self, answer == .alertFirstButtonReturn else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            Self.enqueue(self.app, self.projectPath, ["name", name] + (version.map { [$0.id] } ?? []))
        }
    }
}
