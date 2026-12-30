import Cocoa

enum BrowserPalette {
    static let ink = NSColor(srgbRed: 0.105, green: 0.15, blue: 0.20, alpha: 1)
    static let accent = NSColor(srgbRed: 0.045, green: 0.46, blue: 0.29, alpha: 1)
    static let secondary = NSColor(srgbRed: 0.32, green: 0.38, blue: 0.46, alpha: 1)
    static let panel = NSColor(srgbRed: 0.952, green: 0.961, blue: 0.969, alpha: 1)
    static let line = NSColor(srgbRed: 0.877, green: 0.897, blue: 0.92, alpha: 1)
    static let selected = NSColor(srgbRed: 0.9, green: 0.96, blue: 0.93, alpha: 1)
    static func tag(_ name: String) -> NSColor {
        let colors: [NSColor] = [.systemBlue, .systemPurple, .systemTeal, .systemOrange, .systemPink, .systemIndigo]
        return colors[name.utf8.reduce(0) { ($0 * 37 + Int($1)) % 991 } % colors.count]
    }
}

enum LibrarySection { case all, favorites, trash }
final class ProjectBrowser: NSWindow {
    let openPapers = LibraryTabBar()
    var papersHeight: NSLayoutConstraint!
    var paperRoots = [String]()
    let search = NSSearchField()
    var section = LibrarySection.all
    // nil means a flat collection. The folder browser uses an explicit URL,
    // even for the top level of the library.
    var folder: URL?
    var group: String?
    var sortByTitle = false
    var ascending = false
    let titleLabel = NSTextField(labelWithString: "")
    let emptyTitle = NSTextField(labelWithString: "")
    let emptyDetail = NSTextField(labelWithString: "")
    let empty = NSStackView()
    let emptyIcon = NSImageView()
    let emptyAction = NSButton()
    let newButton = NSButton()
    let importButton = NSButton()
    let titleSort = NSButton()
    let dateSort = NSButton()
    let sidebar = NSStackView()
    let trash = LibraryButton()
    let tagActions = NSButton()
    let upButton = NSButton()
    var folderRows: [URL] = []
    var folderCounts: [URL: Int] = [:]
    var dragProject: (token: String, root: String, project: String)?
    var indices: [Int] = []
    var indexReady = false
    var revealRoot: String?
    var libraryIssue: String?
    var openSelection: (() -> Void)?

    override func performClose(_ sender: Any?) {
        if sender is NSMenuItem, attachedSheet == nil,
           let tab = openPapers.tabs.first(where: { $0.selected }) {
            tab.dismiss()
            return
        }
        super.performClose(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers == "f" {
            makeFirstResponder(search)
            search.selectText(nil)
            return true
        }
        if flags.isEmpty, event.keyCode == 36, firstResponder is NSTableView {
            openSelection?()
            return true
        }
        if flags.intersection([.command, .shift, .option, .control]) == .command,
           event.keyCode == 126, !upButton.isHidden, firstResponder is NSTableView {
            upButton.performClick(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private typealias Ink = BrowserPalette
extension DeskApp: NSSearchFieldDelegate, NSMenuDelegate {
    func createWindow() {
        let browser = ProjectBrowser(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 696),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window = browser
        configureHome(browser)
        browser.title = "LaTeX Desk"
        browser.titleVisibility = .hidden
        browser.titlebarAppearsTransparent = true
        browser.isReleasedWhenClosed = false
        browser.appearance = NSAppearance(named: .aqua)
        browser.backgroundColor = .white
        browser.minSize = NSSize(width: 854, height: 576)
        browser.center()
        if let frame = (NSScreen.main ?? browser.screen)?.visibleFrame {
            browser.setFrame(frame, display: false)
        }
        let content = browser.contentView!
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.white.cgColor
        let sidebar = makeSidebar(browser)
        let projects = makeProjectList(browser)
        for view in [sidebar, projects] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: browser.openPapers.bottomAnchor),
            sidebar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 209),
            projects.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            projects.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: 1),
            projects.topAnchor.constraint(equalTo: browser.openPapers.bottomAnchor, constant: 8),
            projects.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: 1)
        ])
        if UserDefaults.standard.string(forKey: "LaTeXDesk.LibraryRoot") == nil {
            try? FileManager.default.createDirectory(at: libraryRoot, withIntermediateDirectories: true)
        }
        browser.initialFirstResponder = table
        browser.openSelection = { [weak self] in
            guard let self else { return }
            self.openRow(self.table.selectedRow)
        }
        reloadProjects()
        browser.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeProjectList(_ browser: ProjectBrowser) -> NSView {
        let panel = NSView()
        panel.wantsLayer = true
        panel.layer?.backgroundColor = Ink.panel.cgColor
        panel.layer?.cornerRadius = 15
        panel.layer?.maskedCorners = [.layerMinXMaxYCorner]
        panel.layer?.borderColor = Ink.line.cgColor
        panel.layer?.borderWidth = 1
        let title = browser.titleLabel
        title.font = .systemFont(ofSize: 23, weight: .semibold)
        title.textColor = Ink.ink
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let tag = browser.tagActions
        iconButton(tag, "ellipsis.circle", "Manage tag", #selector(editTagMenu(_:)))
        iconButton(browser.upButton, "chevron.left.circle", "Up one folder (⌘↑)", #selector(goUpInLibrary))
        let heading = NSStackView(views: [browser.upButton, title, tag, NSView()])
        heading.spacing = 10

        let search = browser.search
        search.delegate = self
        search.controlSize = .large
        search.font = .systemFont(ofSize: 14)
        search.focusRingType = .none
        search.setAccessibilityLabel("Search library")
        search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let field = NSView()
        field.wantsLayer = true
        field.layer?.backgroundColor = NSColor.white.cgColor
        field.layer?.borderWidth = 1
        field.layer?.borderColor = NSColor(srgbRed: 0.60, green: 0.66, blue: 0.72, alpha: 1).cgColor
        field.layer?.cornerRadius = 6
        field.addSubview(search)
        search.isBezeled = false
        search.drawsBackground = false
        search.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            field.heightAnchor.constraint(equalToConstant: 34),
            search.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 6),
            search.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -6),
            search.centerYAnchor.constraint(equalTo: field.centerYAnchor)
        ])
        func action(_ button: NSButton, _ text: String, _ selector: Selector, primary: Bool) {
            button.target = self
            button.action = selector
            button.title = text
            button.isBordered = false
            button.font = .systemFont(ofSize: 14, weight: .semibold)
            button.contentTintColor = primary ? .white : Ink.ink
            button.wantsLayer = true
            button.layer?.backgroundColor = (primary ? Ink.accent : NSColor.white).cgColor
            button.layer?.cornerRadius = 17
            button.layer?.borderColor = Ink.line.cgColor
            button.layer?.borderWidth = primary ? 0 : 1
            button.heightAnchor.constraint(equalToConstant: 34).isActive = true
            button.widthAnchor.constraint(equalToConstant: primary ? 128 : 108).isActive = true
        }
        action(browser.newButton, "New project", #selector(newProject), primary: true)
        action(browser.importButton, "Import ZIP", #selector(importZIP), primary: false)
        browser.importButton.toolTip = "Import one or more Overleaf projects"
        let tools = NSStackView(views: [field, browser.importButton, browser.newButton])
        tools.spacing = 12
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tools.insertArrangedSubview(spacer, at: 1)
        let desired = field.widthAnchor.constraint(equalTo: panel.widthAnchor, multiplier: 0.57)
        desired.priority = .defaultHigh

        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor.white.cgColor
        card.layer?.borderColor = Ink.line.cgColor
        card.layer?.borderWidth = 1
        card.layer?.cornerRadius = 8
        let columns = LibraryHeader(browser, table: table)
        for button in [browser.titleSort, browser.dateSort] {
            button.isBordered = false
            button.font = .systemFont(ofSize: 13, weight: .semibold)
            button.contentTintColor = Ink.ink
            button.target = self
            button.action = #selector(sortLibrary(_:))
            button.alignment = .left
        }
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = Ink.line.cgColor
        let column = NSTableColumn(identifier: .init("project"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 45
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(openRecent)
        table.registerForDraggedTypes([Self.projectDragType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        table.draggingDestinationFeedbackStyle = .regular
        table.setAccessibilityLabel("Project Library")
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.scrollerStyle = .overlay
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let empty = browser.empty
        empty.orientation = .vertical
        empty.spacing = 8
        browser.emptyIcon.contentTintColor = Ink.accent
        browser.emptyIcon.symbolConfiguration = .init(pointSize: 36, weight: .light)
        empty.addArrangedSubview(browser.emptyIcon)
        empty.setCustomSpacing(12, after: browser.emptyIcon)
        browser.emptyTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        browser.emptyTitle.textColor = Ink.ink
        browser.emptyDetail.textColor = Ink.secondary
        empty.addArrangedSubview(browser.emptyTitle)
        empty.addArrangedSubview(browser.emptyDetail)
        let link = browser.emptyAction
        link.isBordered = false
        link.target = self
        link.action = #selector(showRecents)
        link.title = "Open Recent…"
        link.contentTintColor = Ink.accent
        link.font = .systemFont(ofSize: 13, weight: .medium)
        empty.addArrangedSubview(link)
        empty.setCustomSpacing(14, after: browser.emptyDetail)

        for view in [columns, line, scroll, empty] {
            view.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(view)
        }
        status.font = .systemFont(ofSize: 11)
        status.textColor = Ink.secondary
        status.lineBreakMode = .byTruncatingMiddle
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        let footer = NSStackView(views: [progress, status, NSView()])
        for view in [heading, tools, card, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(view)
            view.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 22).isActive = true
            view.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -22).isActive = true
        }
        NSLayoutConstraint.activate([
            desired,
            heading.topAnchor.constraint(equalTo: panel.topAnchor, constant: 20),
            tools.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 16),
            card.topAnchor.constraint(equalTo: tools.bottomAnchor, constant: 16),
            card.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -32),
            footer.centerYAnchor.constraint(equalTo: card.bottomAnchor, constant: 15),
            columns.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            columns.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            columns.topAnchor.constraint(equalTo: card.topAnchor),
            columns.heightAnchor.constraint(equalToConstant: 42),
            line.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            line.topAnchor.constraint(equalTo: card.topAnchor, constant: 42),
            line.heightAnchor.constraint(equalToConstant: 1),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: line.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -7),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
        return panel
    }
}
