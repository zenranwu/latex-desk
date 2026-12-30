import Cocoa

private typealias Ink = BrowserPalette

// The library index and sort order keep their original ISO timestamps.
enum ProjectModified {
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let seconds = ISO8601DateFormatter()
    private static let absolute: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "MMM d, yyyy"
        return f
    }()

    static func parse(_ raw: String) -> Date? {
        fractional.date(from: raw) ?? seconds.date(from: raw)
    }

    static func label(for date: Date, at now: Date) -> String {
        let age = now.timeIntervalSince(date)
        // Allow slight clock skew. Don't describe future timestamps as past edits.
        guard age > -60, age < 7 * 86_400 else { return absolute.string(from: date) }
        if age < 60 { return "Just now" }
        let (unit, duration) = age < 3600 ? ("minute", 60) : age < 86_400 ? ("hour", 3600) : ("day", 86_400)
        let count = Int(age) / duration
        return "\(count) \(unit)\(count == 1 ? "" : "s") ago"
    }
}

// Share column positions between the header and the recycled table rows.
private struct ProjectColumns {
    let folder, file, modified, titleEnd: CGFloat
    let wide: Bool
    init(_ width: CGFloat) {
        wide = width >= 850
        modified = width - max(170, min(235, floor(width * 0.17)))
        file = modified - max(151, min(285, floor(width * 0.19)))
        folder = file - (wide ? min(290, floor(width * 0.18)) : 0)
        titleEnd = folder - 14
    }
}
final class LibraryHeader: NSView {
    private let title, date: NSButton
    private let file = NSTextField(labelWithString: "Main file")
    private let folder = NSTextField(labelWithString: "Folder")
    private weak var table: NSTableView?
    private var clock: Timer?
    init(_ b: ProjectBrowser, table: NSTableView) {
        self.table = table
        title = b.titleSort
        date = b.dateSort
        super.init(frame: .zero)
        for name in [file, folder] {
            name.font = .systemFont(ofSize: 13, weight: .semibold)
            name.textColor = Ink.ink
        }
        for v in [title, date, file, folder] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { clock?.invalidate() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            center.addObserver(self, selector: #selector(updateClock), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        updateClock()
    }

    @objc private func updateClock() {
        clock?.invalidate()
        clock = nil
        guard window?.occlusionState.contains(.visible) == true else { return }
        refreshModifiedDates(at: Date())
        clock = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            self?.refreshModifiedDates(at: Date())
        }
        clock?.tolerance = 2
    }

    // Only update cells already on screen. A reload would disturb selection and scrolling.
    func refreshModifiedDates(at now: Date) {
        table?.enumerateAvailableRowViews { row, _ in
            (row.view(atColumn: 0) as? LibraryRow)?.refreshModified(at: now)
        }
    }

    override func layout() {
        super.layout()
        let c = ProjectColumns(bounds.width)
        title.frame = NSRect(x: 43, y: 10, width: 100, height: 22)
        date.frame = NSRect(x: c.modified+1, y: 10, width: 128, height: 22)
        file.frame = NSRect(x: c.file, y: 12, width: 100, height: 18)
        folder.frame = NSRect(x: c.folder, y: 12, width: 100, height: 18)
        folder.isHidden = !c.wide
    }
}

private final class LibraryFolderRow: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let arrow = NSImageView()
    private let rule = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = .init("LibraryFolderRow")
        wantsLayer = true
        for view in [icon, title, count, arrow, rule] { addSubview(view) }
        icon.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "Folder")
        icon.symbolConfiguration = .init(pointSize: 16, weight: .regular)
        icon.contentTintColor = Ink.accent
        arrow.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
        arrow.contentTintColor = Ink.secondary
        title.font = .systemFont(ofSize: 14.5, weight: .medium)
        title.lineBreakMode = .byTruncatingMiddle
        title.textColor = Ink.ink
        count.textColor = Ink.secondary
        count.font = .systemFont(ofSize: 13)
        rule.wantsLayer = true
        rule.layer?.backgroundColor = Ink.line.cgColor
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { layer?.backgroundColor = Ink.selected.cgColor }
    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = nil }

    func show(_ url: URL, projects: Int) {
        layer?.backgroundColor = nil
        title.stringValue = url.lastPathComponent
        count.stringValue = projects == 1 ? "1 project" : "\(projects) projects"
        toolTip = "Open \(url.lastPathComponent) or drag a project here to move it."
    }

    override func layout() {
        super.layout()
        let width = bounds.width, x = ProjectColumns(width).modified
        let y = floor(bounds.midY - 10)
        icon.frame = NSRect(x: 6, y: y, width: 24, height: 20)
        title.frame = NSRect(x: 43, y: y, width: max(0, x - 55), height: 20)
        count.frame = NSRect(x: x, y: y + 1, width: max(0, width - x - 40), height: 18)
        arrow.frame = NSRect(x: width - 31, y: y, width: 20, height: 20)
        rule.frame = NSRect(x: 0, y: isFlipped ? bounds.height - 1 : 0, width: width, height: 1)
    }
}

private final class LibraryRow: NSTableCellView {
    let star = NSButton()
    let title = NSTextField(labelWithString: "")
    let tagLabel = NSTextField(labelWithString: "")
    let folder = NSTextField(labelWithString: "")
    let file = NSTextField(labelWithString: "")
    let modified = NSTextField(labelWithString: "")
    let more = NSButton()
    private let rule = NSView()
    private let badge = NSView()
    private var tracking: NSTrackingArea?
    private var revealed = false
    private var modifiedAt: Date?

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = .init("LibraryRow")
        wantsLayer = true
        for view in [star, title, badge, folder, file, modified, more, rule] { addSubview(view) }
        for b in [star, more] {
            b.isBordered = false
            b.title = ""
            b.imagePosition = .imageOnly
            b.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        }
        for field in [title, folder, file, modified, tagLabel] {
            field.textColor = Ink.secondary
            field.font = .systemFont(ofSize: 13)
            field.lineBreakMode = .byTruncatingMiddle
        }
        title.font = .systemFont(ofSize: 14.5, weight: .medium)
        title.textColor = Ink.ink
        tagLabel.font = .systemFont(ofSize: 12, weight: .medium)
        tagLabel.textColor = Ink.ink
        badge.addSubview(tagLabel)
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 5
        badge.layer?.backgroundColor = Ink.panel.cgColor
        rule.wantsLayer = true
        rule.layer?.backgroundColor = Ink.line.cgColor
        more.contentTintColor = Ink.secondary
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = Ink.selected.withAlphaComponent(0.55).cgColor
        title.textColor = Ink.accent
    }
    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = revealed ? Ink.selected.cgColor : nil
        title.textColor = revealed ? Ink.accent : Ink.ink
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        func place(_ v: NSView, _ x: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            v.frame = NSRect(x: x, y: floor((bounds.height-h)/2), width: max(w,0), height: h)
        }
        place(star, 5, 26, 28)
        place(more, width - 36, 30, 28)
        let c = ProjectColumns(width)
        place(modified, c.modified, width - c.modified - 40, 18)
        place(file, c.file, c.modified - c.file - 12, 18)
        folder.isHidden = !c.wide
        place(folder, c.folder, c.file - c.folder - 12, 18)
        let available = c.titleEnd - 44
        let badgeWidth = min(ceil(tagLabel.intrinsicContentSize.width)+16, min(165, available * 0.44))
        badge.isHidden = tagLabel.stringValue.isEmpty || available < 270
        let textWidth = min(ceil(title.intrinsicContentSize.width)+4, available - (badge.isHidden ? 0 : badgeWidth+12))
        place(title, 43, textWidth, 20)
        place(badge, 52 + textWidth, badgeWidth, 23)
        tagLabel.frame = NSRect(x: 6, y: 3, width: max(0, badgeWidth - 12), height: 17)
        rule.frame = NSRect(x: 0, y: isFlipped ? bounds.height-1 : 0, width: width, height: 1)
    }

    func refreshModified(at now: Date) {
        let text = modifiedAt.map { ProjectModified.label(for: $0, at: now) } ?? "—"
        if modified.stringValue != text { modified.stringValue = text }
    }

    func show(_ row: Payload, desk: DeskApp) {
        let root = row["root"] as? String ?? ""
        let group = row["group"] as? String ?? ""
        let trashed = row["trashed"] as? Bool == true
        let favorite = row["favorite"] as? Bool == true
        let hint = favorite ? "Remove from Favorites" : "Add to Favorites"
        revealed = (desk.window as? ProjectBrowser)?.revealRoot == root
        layer?.backgroundColor = revealed ? Ink.selected.cgColor : nil
        title.textColor = revealed ? Ink.accent : Ink.ink
        title.stringValue = row["name"] as? String ?? (root as NSString).deletingLastPathComponent
        file.stringValue = (root as NSString).lastPathComponent
        let project = (row["trashOrigin"] as? String) ?? (row["project"] as? String) ?? ""
        let parent = (project as NSString).deletingLastPathComponent
        folder.stringValue = parent.hasPrefix(desk.libraryRoot.path + "/")
            ? String(parent.dropFirst(desk.libraryRoot.path.count + 1)).replacingOccurrences(of: "/", with: " › ")
            : "—"
        folder.toolTip = folder.stringValue
        toolTip = root
        file.toolTip = root
        title.toolTip = root
        let tag = NSMutableAttributedString(string: group.isEmpty ? "" : "●  " + group)
        if !group.isEmpty { tag.addAttribute(.foregroundColor, value: Ink.tag(group), range: NSRange(location: 0, length: 1)) }
        tagLabel.attributedStringValue = tag
        tagLabel.lineBreakMode = .byTruncatingTail
        modifiedAt = (row["modified"] as? String).flatMap(ProjectModified.parse)
        modified.toolTip = modifiedAt.map { DateFormatter.localizedString(from: $0, dateStyle: .full, timeStyle: .long) }
        refreshModified(at: Date())
        star.image = NSImage(systemSymbolName: trashed ? "arrow.uturn.backward" : favorite ? "star.fill" : "star",
                             accessibilityDescription: trashed ? "Restore" : hint)
        star.toolTip = trashed ? "Restore project" : hint
        star.contentTintColor = trashed ? Ink.accent : favorite ? .systemOrange : .tertiaryLabelColor
        star.target = desk
        star.identifier = .init(root)
        star.action = trashed ? #selector(DeskApp.restoreButton(_:)) : #selector(DeskApp.toggleFavorite(_:))
        more.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Project actions")
        more.identifier = .init(root)
        more.target = desk
        more.action = #selector(DeskApp.projectActions(_:))
        more.toolTip = "Project actions"
        needsLayout = true
    }
}

extension DeskApp {
    func controlTextDidChange(_ obj: Notification) {
        (window as? ProjectBrowser)?.revealRoot = nil
        reloadProjects(refreshNav: false)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.insertNewline(_:)) {
            openRow(max(0, table.selectedRow))
            return true
        }
        if command == #selector(NSResponder.moveDown(_:)), table.numberOfRows > 0 {
            window.makeFirstResponder(table)
            table.selectRowIndexes([0], byExtendingSelection: false)
            return true
        }
        return false
    }

    @objc func sortLibrary(_ sender: NSButton) {
        guard let b = window as? ProjectBrowser else { return }
        let title = sender === b.titleSort
        b.ascending = b.sortByTitle == title ? !b.ascending : title
        b.sortByTitle = title
        reloadProjects(refreshNav: false)
    }

    func reloadProjects(refreshNav: Bool = true) {
        guard let b = window as? ProjectBrowser else { return }
        let available = recents.filter { $0["inLibrary"] as? Bool == true && $0["trashed"] as? Bool != true }
        let base = libraryRoot
        if let root = b.revealRoot,
           let project = available.first(where: { $0["root"] as? String == root })?["project"] as? String {
            let parent = URL(fileURLWithPath: project, isDirectory: true).deletingLastPathComponent()
            b.folder = parent.path.hasPrefix(base.path + "/") ? parent : base
        }
        if let group = b.group, !available.contains(where: { $0["group"] as? String ?? "" == group }) { b.group = nil }
        if refreshNav { refreshSidebar(b, rows: available) }
        let search = b.search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let trash = b.section == .trash
        let query = search.split(whereSeparator: \.isWhitespace)
        // Only the explicit folder browser inserts directories. All projects,
        // searches and collections span every level without grouping papers.
        b.folderRows = []
        b.folderCounts = [:]
        let directory = b.folder ?? base
        if b.folder != nil, b.indexReady, b.libraryIssue == nil, b.section == .all, b.group == nil, query.isEmpty,
           let tree = try? libraryTree() {
            let parts = Array(directory.pathComponents.dropFirst(base.pathComponents.count))
            if let names = try? tree.organizationFolders(parts) {
                for name in orderedLibraryFolders(names, in: parts) {
                    let url = tree.url(parts + [name])
                    b.folderRows.append(url)
                    b.folderCounts[url] = tree.count(parts + [name])
                }
            }
        }
        let children = Set(b.folderRows.map(\.lastPathComponent))
        b.indices = recents.indices.filter { n in
            let row = recents[n]
            guard row["inLibrary"] as? Bool == true, (row["trashed"] as? Bool == true) == trash,
                  let root = row["root"] as? String else { return false }
            if b.section == .favorites && row["favorite"] as? Bool != true { return false }
            if let folder = b.folder, !root.hasPrefix(folder.path + "/") { return false }
            if !children.isEmpty, let project = row["project"] as? String,
               project.hasPrefix(directory.path + "/"),
               let child = project.dropFirst(directory.path.count + 1).split(separator: "/", maxSplits: 1).first,
               children.contains(String(child)) { return false }
            let group = row["group"] as? String ?? ""
            if let tag = b.group, group != tag { return false }
            let name = row["name"] as? String ?? ""
            let text = [name, group, root].joined(separator: " ")
            return query.allSatisfy { text.localizedStandardContains(String($0)) }
        }.sorted {
            let a = recents[$0], z = recents[$1]
            let key = b.sortByTitle ? "name" : "modified"
            let value = (a[key] as? String ?? "").localizedStandardCompare(z[key] as? String ?? "")
            if value == .orderedSame { return (a["root"] as? String ?? "") < (z["root"] as? String ?? "") }
            return value == (b.ascending ? .orderedAscending : .orderedDescending)
        }
        let arrow = b.ascending ? " ↑" : " ↓"
        b.titleSort.title = "Title" + (b.sortByTitle ? arrow : "")
        b.dateSort.title = "Last modified" + (b.sortByTitle ? "" : arrow)
        var title = trash ? "Trash" : b.section == .favorites ? "Favorites" : "All projects"
        if let folder = b.folder {
            title = folder.path == base.path ? "Library root" :
                folder.pathComponents.dropFirst(base.pathComponents.count).joined(separator: "  /  ")
        }
        if let tag = b.group { title = tag.isEmpty ? "Untagged" : tag }
        b.titleLabel.stringValue = title
        b.upButton.isHidden = b.folder == nil || b.folder?.path == base.path
        b.search.placeholderString = "Search in " + (title == "All projects" ? "all projects" : title) + "…"
        b.tagActions.isHidden = b.group?.isEmpty != false
        b.importButton.isHidden = trash
        b.newButton.isHidden = trash
        b.empty.isHidden = !b.indices.isEmpty || !b.folderRows.isEmpty
        let initial = available.isEmpty && !trash && b.section == .all && b.folder == nil && search.isEmpty
        b.emptyIcon.image = NSImage(systemSymbolName: !search.isEmpty ? "magnifyingglass" : trash ? "trash" :
            b.section == .favorites ? "star" : "folder", accessibilityDescription: nil)
        b.emptyTitle.stringValue = !search.isEmpty ? "No matching projects" : trash ? "Trash is empty" :
            b.section == .favorites ? "No favorites yet" : initial ? "Your library is empty" : "This folder is empty"
        b.emptyDetail.stringValue = !search.isEmpty ? "Try a different title, file name or tag." : trash ?
            "You can restore projects here." : b.section == .favorites ? "Click the star beside a title to keep it here." :
            initial ? "Create a project, import a ZIP, or choose Add to Library in Recent." :
            "Create a new project here or move one into this folder."
        b.emptyAction.isHidden = !initial
        b.emptyAction.title = "Open Recent…"
        b.emptyAction.action = #selector(showRecents)
        b.emptyAction.toolTip = nil
        if let problem = b.libraryIssue {
            b.emptyIcon.image = NSImage(systemSymbolName: "folder.badge.questionmark", accessibilityDescription: nil)
            b.emptyTitle.stringValue = problem
            b.emptyDetail.stringValue = "Reopen the existing folder to access your projects."
            b.emptyAction.title = "Reconnect Library…"
            b.emptyAction.action = #selector(reconnectLibrary)
            b.emptyAction.toolTip = libraryRoot.path
            b.emptyAction.isHidden = false
        }
        table.deselectAll(nil)
        table.reloadData()
    }

    @objc func goUpInLibrary() {
        guard let folder = (window as? ProjectBrowser)?.folder, folder.path.hasPrefix(libraryRoot.path + "/") else { return }
        let parent = folder.deletingLastPathComponent()
        navigate(folder: parent)
    }

    func recentIndex(_ row: Int) -> Int {
        guard let b = window as? ProjectBrowser, row >= b.folderRows.count,
              b.indices.indices.contains(row - b.folderRows.count) else { return -1 }
        return b.indices[row - b.folderRows.count]
    }
    func numberOfRows(in tableView: NSTableView) -> Int {
        guard let b = window as? ProjectBrowser else { return 0 }
        return b.folderRows.count + b.indices.count
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if let b = window as? ProjectBrowser, b.folderRows.indices.contains(row) {
            let url = b.folderRows[row]
            let cell = table.makeView(withIdentifier: .init("LibraryFolderRow"), owner: self) as? LibraryFolderRow
                ?? LibraryFolderRow(frame: .zero)
            cell.show(url, projects: b.folderCounts[url] ?? 0)
            return cell
        }
        let index = recentIndex(row)
        guard recents.indices.contains(index) else { return nil }
        let cell = table.makeView(withIdentifier: .init("LibraryRow"), owner: self) as? LibraryRow ?? LibraryRow(frame: .zero)
        cell.show(recents[index], desk: self)
        return cell
    }
    @objc func openRecent() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true { return }
        openRow(table.clickedRow)
    }
    func openRow(_ row: Int) {
        if !busy, let b = window as? ProjectBrowser, b.folderRows.indices.contains(row) {
            navigate(folder: b.folderRows[row])
            return
        }
        let index = recentIndex(row)
        guard !busy, recents.indices.contains(index), recents[index]["trashed"] as? Bool != true else { return }
        openLibraryItem(recents[index])
    }
    @objc private func openFromMenu(_ sender: NSMenuItem) {
        if let row = selectedProject(sender) { openLibraryItem(row) }
    }
    @objc func projectActions(_ sender: NSButton) {
        guard let root = sender.identifier?.rawValue else { return }
        let menu = NSMenu()
        fillProjectMenu(menu, root: root)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        if let item = menu.items.first(where: { $0.action == #selector(WritingWindow.showInLibrary(_:)) }) {
            item.title = documents.values.first { $0.ui.window === NSApp.keyWindow }?.ui.libraryActionTitle ?? "Add to Library…"
            return
        }
        guard menu === table.menu else { return }
        menu.removeAllItems()
        if let browser = window as? ProjectBrowser, browser.folderRows.indices.contains(table.clickedRow) {
            addFolderActions(to: menu, for: browser.folderRows[table.clickedRow])
            return
        }
        let index = recentIndex(table.clickedRow)
        guard recents.indices.contains(index), let root = recents[index]["root"] as? String else { return }
        fillProjectMenu(menu, root: root)
    }
    private func fillProjectMenu(_ menu: NSMenu, root: String) {
        guard !busy, let row = recents.first(where: { $0["root"] as? String == root }) else { return }
        func action(_ title: String, _ selector: Selector) {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = self
            item.representedObject = root
        }
        if row["trashed"] as? Bool == true {
            action("Restore Project…", #selector(restoreProject(_:)))
            return
        }
        action("Open", #selector(openFromMenu(_:)))
        action("Project Files…", #selector(libraryFiles(_:)))
        action("Show in Finder", #selector(revealMainFile(_:)))
        menu.addItem(.separator())
        action("Rename Manuscript…", #selector(renameRecent(_:)))
        action("Rename Folder…", #selector(renameProjectFolder(_:)))
        action("Move Project…", #selector(moveProject(_:)))
        action("Copy Project…", #selector(copyProject(_:)))
        menu.addItem(.separator())
        action("Set Tag…", #selector(assignGroup(_:)))
        menu.addItem(.separator())
        action("Copy Main File Path", #selector(copyMainPath(_:)))
        action("Copy Location for AI", #selector(copyLocationForAI(_:)))
        menu.addItem(.separator())
        action("Move to Trash…", #selector(trashProject(_:)))
    }
    @objc private func copyMainPath(_ sender: NSMenuItem) {
        guard let root = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(root, forType: .string)
    }
    @objc private func revealMainFile(_ sender: NSMenuItem) {
        guard let root = sender.representedObject as? String else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: root)])
    }
}
