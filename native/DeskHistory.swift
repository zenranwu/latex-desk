import Cocoa

private enum HistoryColor {
    static let ink = NSColor(srgbRed: 0.1, green: 0.14, blue: 0.18, alpha: 1)
    static let secondary = NSColor(srgbRed: 0.29, green: 0.34, blue: 0.42, alpha: 1)
    static let line = NSColor(srgbRed: 0.89, green: 0.91, blue: 0.93, alpha: 1)
    static let active = NSColor(srgbRed: 0.15, green: 0.52, blue: 0.24, alpha: 1)
    static let selected = NSColor(srgbRed: 0.91, green: 0.965, blue: 0.94, alpha: 1)
    static let teal = NSColor(srgbRed: 0.09, green: 0.48, blue: 0.42, alpha: 1)
    static let addition = NSColor(srgbRed: 0.85, green: 0.96, blue: 0.94, alpha: 1)
}

private final class HistoryRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        HistoryColor.selected.setFill()
        bounds.fill()
        HistoryColor.active.setFill()
        NSRect(x: 0, y: 0, width: 4, height: bounds.height).fill()
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

/// A temporary view in the manuscript's tab. History only reads immutable
/// revisions. The editor owns confirmation, conflict checks and restoration.
final class DeskHistory: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private typealias Color = HistoryColor
    private struct Entry: Decodable {
        let file, kind: String
        var verb: String { kind == "Modified" ? "Edited" : kind == "Added" ? "Created" : kind }
    }
    private struct Version: Decodable {
        let id, reason, label, baseId: String
        let created: Date
        let changed: [Entry]
        let children: [Version]?
        var grouped: Bool { (children?.count ?? 0) > 1 }
        var title: String { label.isEmpty ? DeskHistory.time.string(from: created) : label }
    }
    private enum Row {
        case day(String)
        case save(Version, group: String?)
        var version: Version? {
            if case let .save(version, _) = self { return version }
            return nil
        }
    }
    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = format
        return formatter
    }
    private static let day = formatter("EEE, d MMM yyyy")
    private static let time = formatter("d MMMM, h:mm:ss a")
    private static let shortTime = formatter("d MMM, HH:mm:ss")
    private let app: DeskApp
    private let projectPath: String
    private let table = NSTableView()
    private let all = NSButton()
    private let labels = NSButton()
    private let label = NSButton()
    private let compare = NSButton()
    private let restore = NSButton()
    private let previous = NSButton()
    private let next = NSButton()
    private let viewMode = NSSegmentedControl(labels: ["Changes", "Source"], trackingMode: .selectOne,
                                               target: nil, action: nil)
    private let heading = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let message = NSTextField(labelWithString: "")
    private let noVersions = NSTextField(labelWithString: "")
    private let files = NSPopUpButton()
    private let source = NSTextView()
    private let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
    private lazy var gutter = HistoryGutter(scrollView: scroll, orientation: .verticalRuler)
    private var versions = [Version]()
    private var rows = [Row]()
    private var expanded = Set<String>()
    private var labelsOnly = false
    private var anchor: Version?
    private var selection: Version? { rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].version : nil }
    private var plain: Bool { viewMode.selectedSegment == 1 }
    private var listRequest = 0
    private var contentRequest = 0
    private var updating = false
    private var currentFile = ""
    private var restorable: (path: String, text: String)?
    private var ranges = [NSRange]()
    private var activeChange = 0
    private var displaced = [NSView]()
    private weak var previousResponder: NSResponder?
    private var escape: Any?
    var onRestore: ((String, String) -> Void)?
    var isPresented: Bool { superview != nil }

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
        super.init(frame: NSRect(x: 0, y: 0, width: 1050, height: 650))
        configure()
        NotificationCenter.default.addObserver(self, selector: #selector(didCapture), name: Self.updated, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    func present(in window: NSWindow, currentFile: String) {
        guard let parent = window.contentView, !isPresented else { return }
        self.currentFile = currentFile
        previousResponder = window.firstResponder
        displaced = parent.subviews.filter { !$0.isHidden }
        displaced.forEach { $0.isHidden = true }
        frame = parent.bounds
        autoresizingMask = [.width, .height]
        parent.addSubview(self)
        window.makeFirstResponder(source)
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, event.window === self.window,
                  self.window?.attachedSheet == nil, !self.scroll.isFindBarVisible else { return event }
            self.close()
            return nil
        }
        anchor = nil
        labelsOnly = false
        expanded.removeAll()
        viewMode.selectedSegment = 0
        versions = []
        populate(nil)
        noVersions.stringValue = "Loading history…"
        loadVersions()
    }

    @objc func close() {
        guard isPresented else { return }
        if let escape { NSEvent.removeMonitor(escape); self.escape = nil }
        listRequest += 1
        contentRequest += 1
        let host = window
        removeFromSuperview()
        displaced.forEach { $0.isHidden = false }
        displaced.removeAll()
        host?.makeFirstResponder(previousResponder)
        previousResponder = nil
        clearSource()
    }

    deinit { if let escape { NSEvent.removeMonitor(escape) } }

    override func cancelOperation(_ sender: Any?) { close() }

    @objc func findInSource(_ sender: Any?) {
        window?.makeFirstResponder(source)
        let command = NSMenuItem()
        command.tag = NSTextFinder.Action.showFindInterface.rawValue
        source.performTextFinderAction(command)
    }

    // MARK: - History toolbar and sidebar

    private func button(_ title: String, _ action: Selector, _ control: NSButton = NSButton(),
                        icon: String? = nil, help: String? = nil) -> NSButton {
        control.title = title
        control.target = self
        control.action = action
        control.isBordered = false
        control.font = .systemFont(ofSize: 13, weight: .semibold)
        control.contentTintColor = Color.ink
        if let icon {
            control.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            control.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        }
        control.toolTip = help
        control.setAccessibilityLabel(help ?? title)
        return control
    }
    private func pill(_ control: NSButton, width: CGFloat) -> NSButton {
        control.wantsLayer = true
        control.layer?.borderColor = Color.secondary.cgColor
        control.layer?.borderWidth = 1
        control.layer?.cornerRadius = 14
        control.heightAnchor.constraint(equalToConstant: 28).isActive = true
        control.widthAnchor.constraint(equalToConstant: width).isActive = true
        return control
    }
    private func bar(_ views: [NSView], height: CGFloat = 44, margin: CGFloat = 13) -> NSStackView {
        let row = NSStackView(views: views)
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 0, left: margin, bottom: 0, right: margin)
        row.heightAnchor.constraint(equalToConstant: height).isActive = true
        return row
    }
    private func rule(vertical: Bool = false) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = Color.line.cgColor
        (vertical ? view.widthAnchor : view.heightAnchor).constraint(equalToConstant: 1).isActive = true
        return view
    }
    private func fill(_ parent: NSView, _ views: [NSView], horizontal: Bool = false) {
        var last: NSView?
        for view in views {
            parent.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.leadingAnchor.constraint(equalTo: horizontal ? last?.trailingAnchor ?? parent.leadingAnchor : parent.leadingAnchor).isActive = true
            view.topAnchor.constraint(equalTo: horizontal ? parent.topAnchor : last?.bottomAnchor ?? parent.topAnchor).isActive = true
            if horizontal || view === views.last { view.bottomAnchor.constraint(equalTo: parent.bottomAnchor).isActive = true }
            if !horizontal || view === views.last { view.trailingAnchor.constraint(equalTo: parent.trailingAnchor).isActive = true }
            last = view
        }
    }
    private func center(_ label: NSTextField, in view: NSView) {
        label.textColor = Color.secondary
        label.font = .systemFont(ofSize: 14)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -26)
        ])
    }

    private func configure() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
        let back = pill(button("←   Back to editor", #selector(close), help: "Back to editor"), width: 146)
        let title = NSTextField(labelWithString: "")
        if let data = try? Data(contentsOf: URL(fileURLWithPath: projectPath)),
           let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            title.stringValue = manifest["name"] as? String ?? (manifest["project"] as? NSString)?.lastPathComponent ?? ""
        }
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.textColor = Color.ink
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.toolTip = title.stringValue
        viewMode.target = self
        viewMode.action = #selector(switchMode)
        viewMode.toolTip = "View changes or read all saved source files"
        let tools = bar([back, NSView(), title, NSView(), viewMode,
                         button("", #selector(refresh), icon: "arrow.clockwise", help: "Refresh saved source")])
        title.centerXAnchor.constraint(equalTo: tools.centerXAnchor).isActive = true
        let body = NSView(), reading = NSView(), sidebar = NSView()
        fill(self, [tools, rule(), body])
        fill(body, [reading, rule(vertical: true), sidebar], horizontal: true)
        sidebar.widthAnchor.constraint(greaterThanOrEqualToConstant: 282).isActive = true
        sidebar.widthAnchor.constraint(lessThanOrEqualToConstant: 340).isActive = true
        let scaled = sidebar.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.235)
        scaled.priority = .init(240)
        scaled.isActive = true
        configureReading(reading)
        configureSidebar(sidebar)
    }

    private func configureSidebar(_ sidebar: NSView) {
        let tabs = bar([button("All history", #selector(filter(_:)), all),
                        button("Labels", #selector(filter(_:)), labels)], height: 28, margin: 2)
        tabs.spacing = 0
        tabs.distribution = .fillEqually
        tabs.wantsLayer = true
        tabs.layer?.backgroundColor = Color.line.cgColor
        tabs.layer?.cornerRadius = 14
        for tab in [all, labels] {
            tab.wantsLayer = true
            tab.layer?.cornerRadius = 12
            tab.heightAnchor.constraint(equalToConstant: 24).isActive = true
            tab.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        all.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
        let switches = bar([tabs])
        tabs.widthAnchor.constraint(equalTo: switches.widthAnchor, constant: -26).isActive = true
        let column = NSTableColumn(identifier: .init("version"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = .zero
        table.rowHeight = 98
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Saved versions")
        let list = NSScrollView()
        list.documentView = table
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.borderType = .noBorder
        let buttons = bar([button(" Label…", #selector(editLabel), label, icon: "tag"), NSView(),
                           button(" Compare…", #selector(toggleCompare), compare, icon: "arrow.left.arrow.right")])
        fill(sidebar, [switches, list, rule(), buttons])
        center(noVersions, in: sidebar)
    }

    private func configureReading(_ reading: NSView) {
        heading.font = .systemFont(ofSize: 13, weight: .medium)
        heading.textColor = Color.ink
        heading.lineBreakMode = .byTruncatingMiddle
        heading.setContentCompressionResistancePriority(.init(220), for: .horizontal)
        count.font = .systemFont(ofSize: 13)
        count.textColor = Color.ink
        files.isBordered = false
        files.font = .systemFont(ofSize: 13, weight: .semibold)
        files.target = self
        files.action = #selector(openFile)
        files.cell?.lineBreakMode = .byTruncatingMiddle
        files.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        files.setAccessibilityLabel("Snapshot file")
        files.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        files.widthAnchor.constraint(lessThanOrEqualToConstant: 245).isActive = true
        let controls = bar([heading, NSView(),
            button("", #selector(previousChange), previous, icon: "chevron.up", help: "Previous change"),
            button("", #selector(nextChange), next, icon: "chevron.down", help: "Next change"), count, files,
            pill(button("Restore file…", #selector(restoreFile), restore), width: 112)])
        for control in [previous, next] {
            control.widthAnchor.constraint(equalToConstant: 22).isActive = true
            control.heightAnchor.constraint(equalToConstant: 25).isActive = true
        }
        source.isEditable = false
        source.isSelectable = true
        source.allowsUndo = false
        source.importsGraphics = false
        source.usesFindBar = true
        source.isIncrementalSearchingEnabled = true
        source.isVerticallyResizable = true
        source.isHorizontallyResizable = false
        source.autoresizingMask = [.width]
        source.minSize = NSSize(width: 0, height: 1)
        source.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        source.textContainerInset = NSSize(width: 4, height: 8)
        source.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        source.textContainer?.widthTracksTextView = true
        source.setAccessibilityLabel("Read-only source history")
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.clipsToBounds = true
        source.frame = NSRect(origin: .zero, size: scroll.contentSize)
        scroll.documentView = source
        scroll.hasVerticalRuler = true
        gutter.ruleThickness = 52
        gutter.clientView = source
        scroll.verticalRulerView = gutter
        scroll.rulersVisible = true
        fill(reading, [controls, rule(), scroll])
        center(message, in: reading)
    }

    // MARK: - Versions

    @objc private func didCapture(_ note: Notification) {
        guard isPresented, note.object as? String == projectPath else { return }
        loadVersions()
    }
    @objc private func refresh() {
        Self.capture(app: app, projectPath: projectPath, reason: "Refreshed saved source")
    }
    private func loadVersions() {
        listRequest += 1
        let ticket = listRequest
        app.call(["native-tool", projectPath, "timeline"]) { [weak self] value in
            guard let self, ticket == self.listRequest else { return }
            let decoder = JSONDecoder()
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            decoder.dateDecodingStrategy = .custom { decoder in
                let data = try decoder.singleValueContainer()
                let stamp = try data.decode(String.self)
                guard let date = iso.date(from: stamp) else {
                    throw DecodingError.dataCorruptedError(in: data, debugDescription: "Invalid history date.")
                }
                return date
            }
            guard let rows = value as? [[String: Any]], let data = try? JSONSerialization.data(withJSONObject: rows),
                  let items = try? decoder.decode([Version].self, from: data) else {
                self.noVersions.stringValue = "History unavailable"
                return
            }
            let selected = self.selection?.id
            let preferred = self.anchor == nil && selected == self.versions.first?.id ? nil : selected
            self.versions = items
            self.populate(preferred)
        }
    }

    @objc private func filter(_ sender: NSButton) {
        let next = sender === labels
        guard next != labelsOnly else { return }
        labelsOnly = next
        anchor = nil
        populate(selection?.id)
    }

    private func populate(_ preferred: String?) {
        updating = true
        for tab in [labels, all] {
            let active = (tab === labels) == labelsOnly
            tab.contentTintColor = active ? .white : Color.secondary
            tab.layer?.backgroundColor = active ? Color.active.cgColor : nil
            tab.setAccessibilityValue(active ? "Selected" : "")
        }
        rows.removeAll(keepingCapacity: true)
        var day: String?
        for item in versions where !labelsOnly || !item.label.isEmpty {
            let date = Self.day.string(from: item.created)
            if date != day { rows.append(.day(date)); day = date }
            if expanded.contains(item.id), item.grouped, let children = item.children {
                rows += children.map { .save($0, group: item.id) }
            } else {
                rows.append(.save(item, group: nil))
            }
        }
        noVersions.isHidden = !rows.isEmpty
        noVersions.stringValue = labelsOnly ? "No labels yet" : "No saved versions"
        table.deselectAll(nil)
        table.reloadData()
        if let first = rows.firstIndex(where: { $0.version != nil }) {
            let index = rows.firstIndex { $0.version?.id == preferred && preferred != nil } ?? first
            table.selectRowIndexes([index], byExtendingSelection: false)
            table.scrollRowToVisible(index)
        }
        updating = false
        showSelection()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].version != nil }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { HistoryRow() }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let item = rows[row].version else { return 34 }
        return 59 + CGFloat(max(1, min(item.changed.count, 3))) * 41 + (item.changed.count > 3 ? 20 : 0)
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: tableView.bounds.width,
                                                height: self.tableView(tableView, heightOfRow: row)))
        var left: CGFloat = 17
        func field(_ text: String, y: CGFloat, tone: NSColor = Color.ink, bold: Bool = false, end: CGFloat = 16) {
            let name = NSTextField(labelWithString: text)
            name.font = .systemFont(ofSize: bold ? 14 : 13, weight: bold ? .semibold : .regular)
            name.textColor = tone
            name.lineBreakMode = .byTruncatingMiddle
            name.frame = NSRect(x: left, y: cell.bounds.height - y - 18,
                                width: max(1, cell.bounds.width - left - end), height: 18)
            name.autoresizingMask = [.width, .minYMargin]
            cell.addSubview(name)
        }
        switch rows[row] {
        case .day(let text):
            field(text, y: 10, tone: Color.secondary)
        case .save(let item, let group):
            if group != nil { left += 17 }
            let isAnchor = anchor?.id == item.id
            let disclosure = item.grouped || group == item.id
            let timestamp = Self.time.string(from: item.created)
            let title = item.label.isEmpty ? timestamp : item.label
            field((isAnchor ? "↔  " : "") + title, y: 9, tone: isAnchor ? Color.active : Color.ink,
                  bold: true, end: disclosure ? 68 : 39)
            cell.toolTip = timestamp + "\n" + item.reason
            var y: CGFloat = 33
            for entry in item.changed.prefix(3) {
                field(entry.verb, y: y, tone: Color.secondary)
                field(entry.file, y: y + 17)
                y += 41
            }
            if item.changed.isEmpty {
                field("No source changes", y: y + 4, tone: Color.secondary)
                y += 41
            } else if item.changed.count > 3 {
                field("+ \(item.changed.count - 3) more files", y: y, tone: Color.secondary)
                y += 20
            }
            let marker = NSView(frame: NSRect(x: left + 2, y: cell.bounds.height - y - 11, width: 8, height: 8))
            marker.wantsLayer = true
            marker.layer?.backgroundColor = Color.teal.cgColor
            marker.layer?.cornerRadius = 2
            marker.autoresizingMask = [.minYMargin]
            cell.addSubview(marker)
            left += 13
            let note = item.grouped ? "\(item.children?.count ?? 0) autosaves"
                : item.reason.hasPrefix("Autosaved ") ? "Autosave" : item.reason.hasPrefix("Saved ") ? "Saved" : item.reason
            field(item.label.isEmpty ? note : timestamp, y: y - 2, tone: Color.secondary)
            func action(_ image: String, _ title: String, _ selector: Selector, inset: CGFloat) {
                let control = button("", selector, icon: image, help: title)
                control.tag = row
                control.frame = NSRect(x: cell.bounds.width - inset, y: cell.bounds.height - 31, width: 23, height: 24)
                control.autoresizingMask = [.minXMargin, .minYMargin]
                cell.addSubview(control)
            }
            action("ellipsis", "Version actions", #selector(actions(_:)), inset: 34)
            if disclosure {
                action(item.grouped ? "chevron.right" : "chevron.down",
                       item.grouped ? "Expand autosaves" : "Collapse autosaves", #selector(disclose(_:)), inset: 61)
            }
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !updating { showSelection() }
    }

    @objc private func disclose(_ sender: NSButton) {
        guard rows.indices.contains(sender.tag), let version = rows[sender.tag].version else { return }
        if version.grouped { expanded.insert(version.id) } else { expanded.remove(version.id) }
        populate(version.id)
    }

    @objc private func actions(_ sender: NSButton) {
        guard rows.indices.contains(sender.tag), let item = rows[sender.tag].version else { return }
        table.selectRowIndexes([sender.tag], byExtendingSelection: false)
        let menu = NSMenu()
        func add(_ text: String, _ selector: Selector) {
            menu.addItem(withTitle: text, action: selector, keyEquivalent: "").target = self
        }
        add(item.label.isEmpty ? "Add label…" : "Edit label…", #selector(editLabel))
        add("View saved source", #selector(viewSource))
        if versions.count > 1 || item.grouped || anchor != nil {
            add(anchor == nil ? "Compare with another version…" : "End comparison", #selector(toggleCompare))
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }

    @objc private func toggleCompare() {
        anchor = anchor == nil ? selection : nil
        viewMode.selectedSegment = 0
        populate(selection?.id)
    }
    @objc private func viewSource() {
        viewMode.selectedSegment = 1
        switchMode()
    }
    @objc private func switchMode() {
        if anchor != nil { anchor = nil; populate(selection?.id) }
        else { showSelection() }
    }

    @objc private func editLabel() {
        guard let window, let item = selection else { return }
        let alert = NSAlert()
        alert.messageText = item.label.isEmpty ? "Label this version" : "Edit label"
        alert.informativeText = Self.time.string(from: item.created)
            + (item.label.isEmpty ? "" : "\nLeave the label empty to remove it.")
        let field = NSTextField(string: item.label)
        field.frame = NSRect(x: 0, y: 0, width: 340, height: 26)
        field.placeholderString = "e.g. Submitted draft"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard let self, answer == .alertFirstButtonReturn else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            Self.enqueue(self.app, self.projectPath, ["name", name, item.id])
        }
    }

    // MARK: - Immutable content and change navigation

    private func clearSource() {
        restorable = nil
        restore.isHidden = true
        previous.isHidden = true
        next.isHidden = true
        count.stringValue = ""
        ranges = []
        activeChange = 0
        gutter.index("", ranges: [])
        source.string = ""
        message.stringValue = ""
    }

    private func showSelection() {
        contentRequest += 1
        let ticket = contentRequest
        clearSource()
        files.removeAllItems()
        files.isHidden = true
        label.isEnabled = selection != nil
        compare.isEnabled = anchor != nil || rows.lazy.compactMap(\.version).prefix(2).count > 1 || selection?.grouped == true
        compare.title = anchor == nil ? " Compare…" : " End comparison"
        guard let item = selection else {
            heading.stringValue = ""
            message.stringValue = labelsOnly ? "Choose a version in All history to add a label." : ""
            return
        }
        heading.stringValue = "Viewing  " + item.title
        heading.toolTip = Self.time.string(from: item.created)
        var ids = [item.id]
        if let anchor {
            guard anchor.id != item.id else {
                heading.stringValue = "Comparing from  " + item.title
                message.stringValue = "Choose another version in the timeline."
                return
            }
            let pair = [anchor, item].sorted { $0.id < $1.id }
            heading.stringValue = pair.map { Self.shortTime.string(from: $0.created) }.joined(separator: "  →  ")
            heading.toolTip = heading.stringValue
            ids.append(anchor.id)
        } else if !plain && !item.changed.isEmpty {
            setFiles(item.changed)
            return
        }
        message.stringValue = "Loading…"
        app.call(["native-tool", projectPath, "files"] + ids) { [weak self] value in
            guard let self, ticket == self.contentRequest else { return }
            guard let entries = value as? [[String: String]] else {
                self.message.stringValue = "Version unavailable."
                return
            }
            self.setFiles(entries.compactMap { row in
                guard let file = row["file"] else { return nil }
                return Entry(file: file, kind: row["kind"] ?? "")
            })
        }
    }

    private func setFiles(_ entries: [Entry]) {
        guard !entries.isEmpty else {
            message.stringValue = anchor == nil ? "No source files in this version." : "These versions have identical source."
            return
        }
        for entry in entries {
            files.addItem(withTitle: entry.file)
            files.lastItem?.representedObject = entry.file
            files.lastItem?.toolTip = entry.kind
        }
        files.selectItem(withTitle: currentFile)
        if files.indexOfSelectedItem < 0 { files.selectItem(at: 0) }
        files.isHidden = false
        openFile()
    }

    @objc private func openFile() {
        guard let item = selection, let path = files.selectedItem?.representedObject as? String else { return }
        contentRequest += 1
        let ticket = contentRequest
        clearSource()
        files.toolTip = path
        message.stringValue = "Loading…"
        var args = ["native-tool", projectPath, plain ? "content" : "inline", path, item.id]
        if !plain { args.append(anchor?.id ?? item.baseId) }
        app.call(args) { [weak self] value in
            guard let self, ticket == self.contentRequest else { return }
            guard let result = value as? [String: Any], let text = result["text"] as? String else {
                self.message.stringValue = "Source unavailable."
                return
            }
            self.render(text, spans: result["spans"] as? [[String: Any]] ?? [])
            if self.anchor == nil, path == self.currentFile, self.onRestore != nil,
               self.plain || result["exists"] as? Bool == true,
               let clean = self.plain ? text : result["source"] as? String {
                self.restorable = (path, clean)
                self.restore.isHidden = false
            }
        }
    }

    @objc private func restoreFile() {
        guard let value = restorable, value.path == currentFile, anchor == nil else { return }
        onRestore?(value.path, value.text)
    }

    private func render(_ text: String, spans: [[String: Any]]) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        let rendered = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            .foregroundColor: Color.ink, .paragraphStyle: paragraph
        ])
        for span in spans {
            guard let start = span["start"] as? Int, let length = span["length"] as? Int,
                  let kind = span["kind"] as? String, start >= 0, length > 0, start <= rendered.length - length else { continue }
            let range = NSRange(location: start, length: length)
            if kind == "removed" {
                rendered.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .strikethroughColor: Color.teal, .foregroundColor: Color.teal], range: range)
            } else {
                rendered.addAttribute(.backgroundColor, value: Color.addition, range: range)
            }
            if let last = ranges.last, NSMaxRange(last) == start {
                ranges[ranges.count - 1] = NSUnionRange(last, range)
            } else { ranges.append(range) }
        }
        message.stringValue = text.isEmpty ? "Empty file" : ""
        source.textStorage?.setAttributedString(rendered)
        source.setSelectedRange(NSRange(location: 0, length: 0))
        gutter.index(text, ranges: ranges)
        count.stringValue = plain ? "Source" : ranges.isEmpty ? (selection?.baseId == "" && anchor == nil ? "Created" : "No changes")
            : "\(ranges.count) \(ranges.count == 1 ? "change" : "changes") in"
        next.isHidden = ranges.count < 2
        previous.isHidden = next.isHidden
        layoutSubtreeIfNeeded()
        source.scrollToBeginningOfDocument(nil)
        if !ranges.isEmpty { jump(0) }
    }

    @objc private func previousChange() { jump(-1) }
    @objc private func nextChange() { jump(1) }
    private func jump(_ delta: Int) {
        guard !ranges.isEmpty, let manager = source.layoutManager, let container = source.textContainer else { return }
        activeChange = (activeChange + delta + ranges.count) % ranges.count
        let range = ranges[activeChange]
        let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: range.location, length: 1),
                                        actualCharacterRange: nil)
        let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
        source.scroll(NSPoint(x: 0, y: max(0, rect.minY + source.textContainerOrigin.y - source.visibleRect.height * 0.36)))
        count.toolTip = "Change \(activeChange + 1) of \(ranges.count)"
        if delta != 0 { source.showFindIndicator(for: range) }
    }
}

/// Number logical source lines, independent of wrapping. A narrow teal stripe
/// marks every visible line fragment intersecting an inline edit.
private final class HistoryGutter: NSRulerView {
    private var starts = [0]
    private var changes = IndexSet()
    func index(_ text: String, ranges: [NSRange]) {
        starts = [0]
        changes = []
        let string = text as NSString
        var end = 0
        while end < string.length {
            string.getLineStart(nil, end: &end, contentsEnd: nil, for: NSRange(location: end, length: 0))
            starts.append(end)
        }
        for range in ranges { changes.insert(integersIn: range.location..<NSMaxRange(range)) }
        needsDisplay = true
    }
    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor(white: 0.967, alpha: 1).setFill()
        bounds.fill()
        guard let source = clientView as? NSTextView, let manager = source.layoutManager,
              let container = source.textContainer else { return }
        let origin = source.textContainerOrigin
        let glyphs = manager.glyphRange(forBoundingRect: source.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y),
                                        in: container)
        manager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, glyph, _ in
            let range = manager.characterRange(forGlyphRange: glyph, actualGlyphRange: nil)
            let changed = self.changes.intersects(integersIn: range.location..<NSMaxRange(range))
            let point = self.convert(NSPoint(x: 0, y: origin.y + fragment.minY), from: source)
            if changed {
                HistoryColor.teal.setFill()
                NSRect(x: self.bounds.maxX - 2, y: point.y, width: 2, height: fragment.height).fill()
            }
            var low = 0, high = self.starts.count
            while low < high {
                let middle = (low + high) / 2
                if self.starts[middle] < range.location { low = middle + 1 } else { high = middle }
            }
            guard low < self.starts.count, self.starts[low] == range.location else { return }
            let line = String(low + 1) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: changed ? HistoryColor.teal : NSColor.secondaryLabelColor
            ]
            line.draw(at: NSPoint(x: self.bounds.maxX - 8 - line.size(withAttributes: attributes).width, y: point.y + 1),
                      withAttributes: attributes)
        }
    }
}
