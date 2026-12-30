import Cocoa
import CryptoKit

private typealias Ink = BrowserPalette
private final class SideDocument: NSView {
    override var isFlipped: Bool { true }
}

// With no scroller AppKit can ignore wheel events. Scroll the flipped clip
// view directly, including trackpad momentum, without flashing an overlay.
private final class SidebarScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        let clip = contentView
        var next = clip.bounds
        let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : verticalLineScroll
        next.origin.y -= event.scrollingDeltaY * step
        clip.scroll(to: clip.constrainBoundsRect(next).origin)
        reflectScrolledClipView(clip)
    }
}

// Folder ranks are scoped to their parent. Tags have a separate, library-wide order.
fileprivate struct SidebarOrder: Equatable {
    let root: String
    let parts: [String]?

    var key: String {
        let scope = [root] + (parts.map { ["folders"] + $0 } ?? ["tags"])
        let data = Data(scope.joined(separator: "\0").precomposedStringWithCanonicalMapping.utf8)
        return "LaTeXDesk.SidebarOrder." + Data(SHA256.hash(data: data)).base64EncodedString()
    }

    func ordered(_ names: [String]) -> [String] {
        guard names.count > 1, let stored = UserDefaults.standard.stringArray(forKey: key) else { return names }
        var rank = [String: Int]()
        for (index, name) in stored.enumerated() { rank[name] = index }
        // Stable sort keeps newly discovered entries in their original alphabetical order.
        return names.sorted { (rank[$0] ?? .max) < (rank[$1] ?? .max) }
    }
}

final class LibraryButton: NSButton, NSDraggingSource {
    var invoke: (() -> Void)?
    var count: Int?
    var active = false
    var level = 0
    var shade: NSColor?
    private var over = false
    private var tracking: NSTrackingArea?
    private static let reorderType = NSPasteboard.PasteboardType("local.latexdesk.sidebar-order")
    private weak var desk: DeskApp?
    fileprivate var order: SidebarOrder?
    private(set) var projectDropURL: URL?
    private enum Drop { case project, before, after }
    private var drop: Drop? { didSet { if oldValue != drop { needsDisplay = true } } }

    fileprivate func enableDragging(in desk: DeskApp, order: SidebarOrder? = nil, projectTarget: URL? = nil) {
        self.desk = desk
        self.order = order
        projectDropURL = projectTarget
        var types = [NSPasteboard.PasteboardType]()
        if order != nil { types.append(Self.reorderType) }
        if projectTarget != nil { types.append(DeskApp.projectDragType) }
        registerForDraggedTypes(types)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, order != nil, let window, !event.modifierFlags.contains(.control) else {
            super.mouseDown(with: event)
            return
        }
        let start = event.locationInWindow
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = next.locationInWindow
            if next.type == .leftMouseUp {
                if bounds.contains(convert(point, from: nil)) { sendAction(action, to: target) }
                return
            }
            guard hypot(point.x - start.x, point.y - start.y) >= 4 else { continue }
            let marker = NSPasteboardItem()
            marker.setString("reorder", forType: Self.reorderType)
            let item = NSDraggingItem(pasteboardWriter: marker)
            guard let image = bitmapImageRepForCachingDisplay(in: bounds) else { return }
            cacheDisplay(in: bounds, to: image)
            let preview = NSImage(size: bounds.size)
            preview.addRepresentation(image)
            item.setDraggingFrame(bounds, contents: preview)
            beginDraggingSession(with: [item], event: next, source: self)
            return
        }
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    private func canReorder(_ source: LibraryButton) -> Bool {
        guard let desk, let order, source !== self, source.desk === desk, source.order == order,
              !desk.busy, let browser = desk.window as? ProjectBrowser, browser.attachedSheet == nil,
              order.root == desk.libraryRoot.path else { return false }
        return source.isDescendant(of: browser.sidebar) && isDescendant(of: browser.sidebar)
    }

    func reorderSidebarItem(_ source: LibraryButton, after: Bool) -> Bool {
        guard canReorder(source), let order, let desk, let browser = desk.window as? ProjectBrowser else { return false }
        var siblings = browser.sidebar.arrangedSubviews.compactMap { $0 as? LibraryButton }.filter { $0.order == order }
        guard let from = siblings.firstIndex(of: source) else { return false }
        siblings.remove(at: from)
        guard let to = siblings.firstIndex(of: self) else { return false }
        let index = to + (after ? 1 : 0)
        if from == index { return true }
        siblings.insert(source, at: index)
        UserDefaults.standard.set(siblings.map(\.title), forKey: order.key)
        desk.reloadProjects()
        return true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let event = NSApp.currentEvent, event.type == .leftMouseDragged, event.window === window {
            autoscroll(with: event)
        }
        if let source = sender.draggingSource as? LibraryButton {
            guard canReorder(source) else { drop = nil; return [] }
            let y = convert(sender.draggingLocation, from: nil).y
            drop = (y >= bounds.midY) == isFlipped ? .after : .before
        } else if let url = projectDropURL, desk?.canDropProject(sender, into: url) == true {
            drop = .project
        } else { drop = nil }
        return drop == nil ? [] : .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { drop = nil }
    override func draggingEnded(_ sender: NSDraggingInfo) { drop = nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { drop = nil }
        guard draggingUpdated(sender) == .move else { return false }
        if drop == .project, let url = projectDropURL { return desk?.dropProject(sender, into: url) == true }
        guard let source = sender.draggingSource as? LibraryButton else { return false }
        return reorderSidebarItem(source, after: drop == .after)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { over = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { over = false; needsDisplay = true }
    @objc func execute() { invoke?() }
    override var intrinsicContentSize: NSSize { NSSize(width: 0, height: 34) }
    override func draw(_ dirtyRect: NSRect) {
        if drop == .project {
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7)
            Ink.selected.setFill()
            outline.fill()
            Ink.accent.setStroke()
            outline.lineWidth = 2
            outline.stroke()
        } else if active || over || isHighlighted {
            (active ? Ink.selected : Ink.panel).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        let color = active || drop == .project ? Ink.accent : Ink.ink
        let x = CGFloat(min(5, level) * 13 + 10)
        if drop == .before || drop == .after {
            let y = (drop == .after) == isFlipped ? bounds.maxY - 3 : bounds.minY
            Ink.accent.setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: y, width: max(0, bounds.width - x - 4), height: 3),
                         xRadius: 1.5, yRadius: 1.5).fill()
        }
        if let image {
            let symbol = image.withSymbolConfiguration(.init(pointSize: 15, weight: .regular)) ?? image
            let rect = NSRect(x: x + (19 - symbol.size.width)/2, y: (bounds.height - symbol.size.height)/2,
                              width: symbol.size.width, height: symbol.size.height)
            let tinted = NSImage(size: symbol.size, flipped: false) { area in
                symbol.draw(in: area)
                (self.shade ?? color).setFill()
                area.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        var right = bounds.width - 10
        if let count {
            let n = NSAttributedString(string: String(count), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: active ? Ink.accent : Ink.secondary])
            right -= ceil(n.size().width)
            n.draw(at: NSPoint(x: right, y: floor((bounds.height - n.size().height)/2)))
            right -= 6
        }
        let text = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13.5, weight: active ? .semibold : .regular),
            .paragraphStyle: style, .foregroundColor: color])
        text.draw(in: NSRect(x: x+27, y: floor((bounds.height - text.size().height)/2),
                             width: max(0, right-x-27), height: ceil(text.size().height)))
    }
}

extension DeskApp {
    func orderedLibraryFolders(_ children: [String], in parts: [String]) -> [String] {
        SidebarOrder(root: libraryRoot.path, parts: parts).ordered(children)
    }

    func renameSidebarFolder(_ old: [String], to name: String) {
        guard let browser = window as? ProjectBrowser, let previous = old.last else { return }
        let base = libraryRoot.path, parent = Array(old.dropLast())
        let defaults = UserDefaults.standard
        let key = SidebarOrder(root: base, parts: parent).key
        if let siblings = defaults.stringArray(forKey: key) {
            defaults.set(siblings.filter { $0 != name }.map { $0 == previous ? name : $0 }, forKey: key)
        }
        // Child orders are keyed by relative path. Carry every displayed branch
        // with the folder, even if it is below the visible scroll position.
        let branches = browser.sidebar.arrangedSubviews.compactMap { ($0 as? LibraryButton)?.order?.parts }
        for parts in Set(branches) where parts.starts(with: old) {
            let next = parent + [name] + parts.dropFirst(old.count)
            let from = SidebarOrder(root: base, parts: parts).key
            let to = SidebarOrder(root: base, parts: next).key
            defaults.set(defaults.stringArray(forKey: from), forKey: to)
            defaults.removeObject(forKey: from)
        }
    }

    func iconButton(_ button: NSButton, _ symbol: String, _ hint: String, _ selector: Selector) {
        button.title = ""
        button.target = self
        button.action = selector
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: hint)
        button.contentTintColor = Ink.secondary
        button.toolTip = hint
        button.setAccessibilityLabel(hint)
        button.widthAnchor.constraint(equalToConstant: 26).isActive = true
        button.heightAnchor.constraint(equalToConstant: 26).isActive = true
    }

    private func sideButton(_ title: String, _ icon: String, count: Int? = nil, active: Bool = false,
                            click: @escaping () -> Void) -> LibraryButton {
        let row = LibraryButton()
        row.isBordered = false
        row.title = title
        row.setAccessibilityLabel(title)
        row.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        row.count = count
        row.active = active
        row.target = row
        row.action = #selector(LibraryButton.execute)
        row.invoke = click
        row.toolTip = title
        return row
    }
    private func separator() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = Ink.line.cgColor
        v.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return v
    }
    func makeSidebar(_ browser: ProjectBrowser) -> NSView {
        let side = NSView()
        let title = label("LaTeX Desk", 19, .bold)
        title.textColor = Ink.ink
        // Read this build’s artwork, even when Launch Services still caches
        // the previous stationery icon for our unchanged bundle identifier.
        let art = URL(fileURLWithPath: resources).appendingPathComponent("AppIcon.icns")
        let image = (try? Data(contentsOf: art)).flatMap { NSImage(data: $0) }
        if let image { NSApp.applicationIconImage = image }
        let mark = NSImageView(image: image ?? NSApp.applicationIconImage)
        mark.identifier = .init("libraryBrand")
        mark.setAccessibilityLabel("LaTeX Desk")
        mark.imageScaling = .scaleProportionallyUpOrDown
        mark.widthAnchor.constraint(equalToConstant: 41).isActive = true
        mark.heightAnchor.constraint(equalToConstant: 41).isActive = true
        let brand = NSStackView(views: [mark, title])
        brand.spacing = 6
        let nav = browser.sidebar
        nav.orientation = .vertical
        nav.alignment = .leading
        nav.spacing = 2
        let scroll = SidebarScrollView()
        scroll.verticalLineScroll = 24
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        let doc = SideDocument()
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc
        nav.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(nav)
        let open = sideButton("Open .tex…", "folder") { [weak self] in self?.openTex() }
        open.toolTip = "Open a .tex file (⌘O)"
        let recent = sideButton("Recent…", "clock") { [weak self] in self?.showRecents() }
        let trash = browser.trash
        trash.title = "Trash"
        trash.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        trash.isBordered = false
        trash.target = trash
        trash.action = #selector(LibraryButton.execute)
        trash.invoke = { [weak self] in self?.navigate(.trash) }
        let settings = sideButton("Settings", "gearshape") { [weak self] in self?.showSettings() }
        let help = NSButton()
        iconButton(help, "questionmark.circle", "User Guide", #selector(guide))
        let controls = NSView()
        for view in [settings, help] {
            view.translatesAutoresizingMaskIntoConstraints = false
            controls.addSubview(view)
        }
        NSLayoutConstraint.activate([
            controls.heightAnchor.constraint(equalToConstant: 34),
            settings.leadingAnchor.constraint(equalTo: controls.leadingAnchor),
            settings.topAnchor.constraint(equalTo: controls.topAnchor),
            settings.bottomAnchor.constraint(equalTo: controls.bottomAnchor),
            settings.trailingAnchor.constraint(equalTo: help.leadingAnchor, constant: -6),
            help.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
            help.trailingAnchor.constraint(equalTo: controls.trailingAnchor, constant: -6)
        ])
        codexButton.title = " Connect Codex"
        codexButton.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil)
        codexButton.imagePosition = .imageLeading
        codexButton.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        codexButton.isBordered = false
        codexButton.contentTintColor = Ink.accent
        codexButton.font = .systemFont(ofSize: 13, weight: .medium)
        codexButton.alignment = .left
        codexButton.target = self
        codexButton.action = #selector(connectCodex)
        codexButton.toolTip = "Set up MCP in Codex. No manuscripts are shared automatically."
        codexButton.heightAnchor.constraint(equalToConstant: 30).isActive = true
        let connect = NSStackView(views: [codexButton, NSView()])
        connect.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 0)
        let footer = NSStackView(views: [separator(), trash, recent, open, separator(), connect, controls])
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 3
        for view in footer.arrangedSubviews { view.widthAnchor.constraint(equalTo: footer.widthAnchor).isActive = true }
        for view in [brand, scroll, footer] {
            view.translatesAutoresizingMaskIntoConstraints = false
            side.addSubview(view)
        }
        NSLayoutConstraint.activate([
            brand.topAnchor.constraint(equalTo: side.topAnchor, constant: 11),
            brand.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 14),
            scroll.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 16),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -6),
            scroll.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -10),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            nav.topAnchor.constraint(equalTo: doc.topAnchor),
            nav.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            nav.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            nav.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            footer.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: side.bottomAnchor, constant: -10)
        ])
        return side
    }

    func navigate(_ section: LibrarySection = .all, folder: URL? = nil, group: String? = nil) {
        guard let browser = window as? ProjectBrowser else { return }
        browser.section = section
        browser.revealRoot = nil
        browser.folder = folder
        browser.group = group
        browser.search.stringValue = ""
        reloadProjects()
        table.scrollToBeginningOfDocument(nil)
    }

    func refreshSidebar(_ b: ProjectBrowser, rows: [Payload]) {
        let stack = b.sidebar
        for old in stack.arrangedSubviews { old.removeFromSuperview() }
        func add(_ v: NSView, gap: CGFloat = 2) {
            stack.addArrangedSubview(v)
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            stack.setCustomSpacing(gap, after: v)
        }
        let all = b.section == .all && b.folder == nil && b.group == nil
        add(sideButton("All projects", "doc.on.doc", count: rows.count, active: all) { [weak self] in self?.navigate() })
        add(sideButton("Favorites", "star", count: rows.filter { $0["favorite"] as? Bool == true }.count,
                       active: b.section == .favorites) { [weak self] in self?.navigate(.favorites) }, gap: 11)
        b.trash.active = b.section == .trash
        let trashCount = recents.filter { $0["trashed"] as? Bool == true }.count
        b.trash.count = trashCount == 0 ? nil : trashCount
        b.trash.needsDisplay = true
        func header(_ text: String, action: Selector? = nil) {
            let name = label(text, 12, .semibold)
            name.textColor = Ink.secondary
            let row = NSStackView(views: [name, NSView()])
            row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 5)
            row.heightAnchor.constraint(equalToConstant: 26).isActive = true
            if let action {
                let plus = NSButton()
                iconButton(plus, "plus", "New folder", action)
                row.addArrangedSubview(plus)
            }
            add(row)
        }
        add(separator(), gap: 10)
        header("Folders", action: #selector(newLibraryFolder))
        let base = libraryRoot
        let root = sideButton("Library root", "folder", active: b.folder?.path == base.path) { [weak self] in
            self?.navigate(folder: base)
        }
        root.enableDragging(in: self, projectTarget: base)
        root.toolTip = "Browse top-level folders and projects"
        add(root)
        if b.indexReady, b.libraryIssue == nil, let tree = try? libraryTree() {
            func branch(_ parts: [String]) {
                guard parts.count < 13, let children = try? tree.organizationFolders(parts) else { return }
                let order = SidebarOrder(root: libraryRoot.path, parts: parts)
                for name in order.ordered(children) {
                    let path = parts + [name], url = tree.url(path)
                    let button = sideButton(name, "folder", count: tree.count(path), active: b.folder?.path == url.path) {
                        [weak self] in self?.navigate(folder: url)
                    }
                    button.level = parts.count + 1
                    button.toolTip = path.joined(separator: " / ")
                    button.shade = Ink.accent
                    button.enableDragging(in: self, order: order, projectTarget: url)
                    let menu = NSMenu()
                    addFolderActions(to: menu, for: url)
                    button.menu = menu
                    add(button)
                    branch(path)
                }
            }
            branch([])
        }
        let groups = Dictionary(grouping: rows) { ($0["group"] as? String) ?? "" }
        let tags = groups.keys.filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if !tags.isEmpty {
            stack.setCustomSpacing(12, after: stack.arrangedSubviews.last!)
            add(separator(), gap: 10)
            header("Project tags")
            let order = SidebarOrder(root: libraryRoot.path, parts: nil)
            for name in order.ordered(tags) {
                let button = sideButton(name, "tag.fill", count: groups[name]?.count, active: b.group == name) {
                    [weak self] in self?.navigate(group: name)
                }
                button.shade = Ink.tag(name)
                button.enableDragging(in: self, order: order)
                add(button)
            }
            if let untagged = groups[""] {
                add(sideButton("Untagged", "tag", count: untagged.count, active: b.group == "") {
                    [weak self] in self?.navigate(group: "")
                })
            }
        }
    }

    @objc func editTagMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Rename Tag…", action: #selector(renameGroup), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Remove Tag…", action: #selector(dissolveGroup), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }
}
