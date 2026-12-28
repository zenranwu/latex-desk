import Cocoa

private enum BrowserPalette {
    static let ink = NSColor(srgbRed: 0.125, green: 0.235, blue: 0.33, alpha: 1)
    static let accent = NSColor(srgbRed: 0.09, green: 0.435, blue: 0.435, alpha: 1)
    static let secondary = NSColor(srgbRed: 0.325, green: 0.408, blue: 0.459, alpha: 1)
    static let sidebar = NSColor(srgbRed: 0.918, green: 0.953, blue: 0.949, alpha: 1)
}

private final class ProjectBrowser: NSWindow {
    let search = NSSearchField()
    let openButton = NSButton()
    let emptyTitle = NSTextField(labelWithString: "")
    let emptyDetail = NSTextField(labelWithString: "")
    let empty = NSStackView()
    var indices: [Int] = []
    var selection: String?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "f" {
            makeFirstResponder(search)
            search.selectText(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class ProjectCell: NSTableCellView {
    let name = NSTextField(labelWithString: "")
    let path = NSTextField(labelWithString: "")
    let opened = NSTextField(labelWithString: "")
    let icon = NSImageView()

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let selected = backgroundStyle == .emphasized
            icon.contentTintColor = selected ? .white : BrowserPalette.accent
            name.textColor = selected ? .white : BrowserPalette.ink
            path.textColor = selected ? .white : BrowserPalette.secondary
            opened.textColor = path.textColor
        }
    }

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("ProjectCell")
        icon.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 19, weight: .regular)
        name.font = .systemFont(ofSize: 14, weight: .medium)
        path.font = .systemFont(ofSize: 12)
        opened.font = .systemFont(ofSize: 11)
        for view in [name, path, opened, icon] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        for field in [name, path] {
            field.lineBreakMode = .byTruncatingMiddle
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        opened.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            name.bottomAnchor.constraint(equalTo: centerYAnchor, constant: -1),
            name.trailingAnchor.constraint(lessThanOrEqualTo: opened.leadingAnchor, constant: -10),
            path.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            path.topAnchor.constraint(equalTo: centerYAnchor, constant: 3),
            path.trailingAnchor.constraint(lessThanOrEqualTo: opened.trailingAnchor),
            opened.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            opened.lastBaselineAnchor.constraint(equalTo: name.lastBaselineAnchor)
        ])
        backgroundStyle = .normal
    }

    required init?(coder: NSCoder) { fatalError() }
}

extension DeskApp: NSSearchFieldDelegate, NSMenuDelegate {
    func createWindow() {
        let browser = ProjectBrowser(
            contentRect: NSRect(x: 0, y: 0, width: 854, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window = browser
        browser.title = "LaTeX Desk"
        browser.titleVisibility = .hidden
        browser.titlebarAppearsTransparent = true
        browser.isReleasedWhenClosed = false
        browser.appearance = NSAppearance(named: .aqua)
        browser.backgroundColor = .white
        browser.minSize = NSSize(width: 724, height: 465)
        browser.center()
        browser.setFrameAutosaveName("LaTeX Desk Launcher")
        let content = browser.contentView!
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.white.cgColor
        let sidebar = makeSidebar()
        let projects = makeProjectList(browser)
        for view in [sidebar, projects] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: content.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 224),
            projects.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: 22),
            projects.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            projects.topAnchor.constraint(equalTo: content.topAnchor, constant: 44),
            projects.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -15)
        ])
        browser.initialFirstResponder = table
        reloadProjects()
        browser.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeSidebar() -> NSView {
        let sidebar = NSView()
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = BrowserPalette.sidebar.cgColor
        let logo = NSImageView(image: NSApp.applicationIconImage)
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.widthAnchor.constraint(equalToConstant: 36).isActive = true
        logo.heightAnchor.constraint(equalToConstant: 36).isActive = true
        let title = label("LaTeX Desk", 21, .semibold)
        title.textColor = BrowserPalette.ink
        let brand = NSStackView(views: [logo, title])
        brand.spacing = 9

        func action(_ text: String, _ symbol: String, _ selector: Selector,
                    _ shortcut: String = "", button item: NSButton = NSButton()) -> NSView {
            item.title = " " + text
            item.target = self
            item.action = selector
            item.setAccessibilityLabel(text)
            item.bezelStyle = .inline
            item.isBordered = false
            item.alignment = .left
            item.font = .systemFont(ofSize: 14, weight: .medium)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.imagePosition = .imageLeading
            item.contentTintColor = BrowserPalette.ink
            let keys = label(shortcut, 12)
            keys.textColor = BrowserPalette.secondary
            let row = NSStackView(views: [item, NSView(), keys])
            row.spacing = 3
            row.heightAnchor.constraint(equalToConstant: 31).isActive = true
            return row
        }
        let rule = NSBox()
        rule.boxType = .separator
        legacyMode.font = .systemFont(ofSize: 12)
        legacyMode.controlSize = .small
        legacyMode.toolTip = "Open the next project in the separate VS Code editor with LaTeX Workshop. MCP is available in the native editor."
        let actions = NSStackView(views: [
            action("Open .tex…", "doc.text", #selector(openTex), "⌘O"),
            action("Open Project…", "folder", #selector(openProject), "⇧⌘O"),
            rule,
            action("New .tex…", "doc.badge.plus", #selector(newTex), "⌘N"),
            action("New Project…", "folder.badge.plus", #selector(newProject), "⇧⌘N")
        ])
        let support = NSStackView(views: [
            action("Connect Codex", "link", #selector(connectCodex), button: codexButton),
            action("User Guide", "book", #selector(guide), "⌘?"),
            legacyMode
        ])
        codexButton.toolTip = "Set up the LaTeX Desk MCP server in Codex. No manuscripts are shared automatically."
        codexButton.contentTintColor = BrowserPalette.accent
        for group in [actions, support] {
            group.orientation = .vertical
            group.alignment = .leading
            group.spacing = 7
            for row in group.arrangedSubviews {
                row.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
            }
        }
        support.setCustomSpacing(18, after: support.arrangedSubviews[1])
        for view in [brand, actions, support] {
            view.translatesAutoresizingMaskIntoConstraints = false
            sidebar.addSubview(view)
            view.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 20).isActive = true
        }
        NSLayoutConstraint.activate([
            brand.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 42),
            actions.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 29),
            actions.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -20),
            support.topAnchor.constraint(greaterThanOrEqualTo: actions.bottomAnchor, constant: 15),
            support.trailingAnchor.constraint(equalTo: actions.trailingAnchor),
            support.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -19)
        ])
        return sidebar
    }

    private func makeProjectList(_ browser: ProjectBrowser) -> NSView {
        let title = label("Recent Projects", 21, .semibold)
        title.textColor = BrowserPalette.ink
        let search = browser.search
        search.placeholderString = "Search name or path"
        search.setAccessibilityLabel("Search recent projects")
        search.delegate = self
        search.toolTip = "Search recent projects (⌘F)"
        search.widthAnchor.constraint(equalToConstant: 198).isActive = true
        let header = NSStackView(views: [title, NSView(), search])

        removeRecentButton = NSButton(title: "Remove", target: self, action: #selector(removeRecent(_:)))
        renameRecentButton = NSButton(title: "Rename…", target: self, action: #selector(renameRecent(_:)))
        removeRecentButton.toolTip = "Remove this entry from Recents. Project files and settings are kept."
        renameRecentButton.toolTip = "Change the display name without renaming files or folders."
        browser.openButton.title = "Open"
        browser.openButton.target = self
        browser.openButton.action = #selector(openSelectedProject)
        browser.openButton.keyEquivalent = "\r"
        browser.openButton.bezelColor = BrowserPalette.accent
        browser.openButton.widthAnchor.constraint(equalToConstant: 90).isActive = true
        browser.openButton.controlSize = .large
        for button in [removeRecentButton!, renameRecentButton!, browser.openButton] {
            button.bezelStyle = .rounded
        }
        let controls = NSStackView(views: [renameRecentButton!, removeRecentButton!, NSView(), browser.openButton])
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        status.font = .systemFont(ofSize: 12)
        status.textColor = BrowserPalette.secondary
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [status, progress, NSView()])
        footer.spacing = 6

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("project"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 54
        table.intercellSpacing = NSSize(width: 0, height: 3)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(openRecent)
        table.setAccessibilityLabel("Recent projects")
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        menu.addItem(withTitle: "Open", action: #selector(openRecent), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Copy Main File Path", action: #selector(copyMainPath), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Show in Finder", action: #selector(revealMainFile), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Rename…", action: #selector(renameRecent(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Remove from Recents", action: #selector(removeRecent(_:)), keyEquivalent: "").target = self
        table.menu = menu
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        let empty = browser.empty
        empty.orientation = .vertical
        empty.spacing = 8
        let symbol = NSImageView()
        symbol.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        symbol.contentTintColor = BrowserPalette.accent
        symbol.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 32, weight: .light)
        empty.addArrangedSubview(symbol)
        empty.setCustomSpacing(16, after: symbol)
        browser.emptyTitle.font = .systemFont(ofSize: 16, weight: .semibold)
        browser.emptyTitle.textColor = BrowserPalette.ink
        browser.emptyDetail.textColor = BrowserPalette.secondary
        empty.addArrangedSubview(browser.emptyTitle)
        empty.addArrangedSubview(browser.emptyDetail)

        let panel = NSView()
        for view in [header, scroll, controls, footer, empty] {
            view.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(view)
            if view !== empty {
                let inset: CGFloat = view === scroll ? -10 : 0
                view.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: inset).isActive = true
                view.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -inset).isActive = true
            }
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: panel.topAnchor),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 18),
            scroll.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -12),
            controls.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
        return panel
    }

    func controlTextDidChange(_ obj: Notification) { reloadProjects() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.insertNewline(_:)) {
            openSelectedProject()
            return true
        }
        if command == #selector(NSResponder.moveDown(_:)), table.numberOfRows > 0 {
            window.makeFirstResponder(table)
            if table.selectedRow < 0 { table.selectRowIndexes([0], byExtendingSelection: false) }
            return true
        }
        return false
    }

    // Keep the canonical root as selection identity across asynchronous refreshes and filter changes.
    func reloadProjects(selecting root: String? = nil) {
        guard let browser = window as? ProjectBrowser else { return }
        let previous = root ?? browser.selection
        let text = browser.search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = text.hasPrefix("~/") ? (text as NSString).expandingTildeInPath : text
        browser.indices = recents.indices.filter { index in
            query.isEmpty || ["name", "root", "input"].contains { key in
                (recents[index][key] as? String)?.localizedStandardContains(query) == true
            }
        }
        browser.empty.isHidden = !browser.indices.isEmpty
        browser.emptyTitle.stringValue = recents.isEmpty ? "No recent projects" : "No matching projects"
        browser.emptyDetail.stringValue = recents.isEmpty
            ? "Open a .tex file or create a project to get started."
            : "Try another file name or folder."
        table.reloadData()
        if !browser.indices.isEmpty {
            let row = browser.indices.firstIndex { recents[$0]["root"] as? String == previous } ?? 0
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        } else {
            table.deselectAll(nil)
        }
        updateProjectSelection(browser)
    }

    func recentIndex(_ row: Int) -> Int {
        guard let browser = window as? ProjectBrowser, browser.indices.indices.contains(row) else { return -1 }
        return browser.indices[row]
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        (window as? ProjectBrowser)?.indices.count ?? 0
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if let browser = window as? ProjectBrowser { updateProjectSelection(browser) }
    }

    private func updateProjectSelection(_ browser: ProjectBrowser) {
        let index = recentIndex(table.selectedRow)
        browser.openButton.isEnabled = recents.indices.contains(index)
        browser.selection = browser.openButton.isEnabled ? recents[index]["root"] as? String : nil
        updateRecentActions()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let index = recentIndex(row)
        guard recents.indices.contains(index) else { return nil }
        let recent = recents[index]
        let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("ProjectCell"), owner: self)
            as? ProjectCell ?? ProjectCell()
        cell.name.stringValue = recent["name"] as? String ?? "Untitled"
        let root = recent["root"] as? String ?? ""
        cell.path.stringValue = (root as NSString).abbreviatingWithTildeInPath
        cell.toolTip = root
        cell.opened.stringValue = ""
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let raw = recent["opened"] as? String, let date = formatter.date(from: raw) {
            let today = Calendar.current.isDateInToday(date)
            cell.opened.stringValue = DateFormatter.localizedString(from: date,
                dateStyle: today ? .none : .medium, timeStyle: today ? .short : .none)
        }
        return cell
    }

    @objc private func openSelectedProject() { openProjectRow(table.selectedRow) }
    @objc func openRecent() { openProjectRow(table.clickedRow) }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === table.menu else { return }
        let enabled = !busy && clickedRoot != nil
        for item in menu.items { item.isEnabled = enabled }
    }

    private var clickedRoot: String? {
        let index = recentIndex(table.clickedRow)
        guard recents.indices.contains(index) else { return nil }
        return recents[index]["root"] as? String
    }

    @objc private func copyMainPath() {
        guard let root = clickedRoot else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(root, forType: .string)
    }

    @objc private func revealMainFile() {
        guard let root = clickedRoot else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: root)])
    }

    private func openProjectRow(_ row: Int) {
        let index = recentIndex(row)
        guard !busy, recents.indices.contains(index), let root = recents[index]["root"] as? String else { return }
        let recent = recents[index]
        openPath(recent["input"] as? String ?? root, preferredRoot: root,
                 rememberedMode: recent["mode"] as? String,
                 rememberedConfig: recent["configurationKey"] as? String)
    }
}
