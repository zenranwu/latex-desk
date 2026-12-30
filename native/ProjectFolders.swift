import Cocoa

private struct FolderError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// Reopen the full chain for each operation. Each step is relative to an already
// checked directory descriptor, including the final mkdir, and never follows links.
struct LibraryFolderTree {
    let root: URL
    private let projects: Set<String>
    private static let reserved: Set<String> = ["build", "output", "dist", "node_modules", "__MACOSX"]

    func organizationFolders(_ parts: [String]) throws -> [String] {
        try children(parts).filter { name in
            !Self.reserved.contains(name) && !projects.contains(url(parts + [name]).path)
        }
    }

    init(root: URL, projects: [String]) throws {
        guard root.isFileURL, root.host?.isEmpty != false || root.host == "localhost",
            root.path.hasPrefix("/"), root.path != "/",
            !root.pathComponents.contains(where: { $0.hasPrefix(".") })
        else {
            throw FolderError("Choose a visible local folder for the project library.")
        }
        // Standard macOS aliases used by file panels and temporary directories.
        let path = Self.physicalPath(root.path)
        self.root = URL(fileURLWithPath: path, isDirectory: true)
        self.projects = Set(
            projects.map(Self.physicalPath).filter {
                $0 == path
                    || $0.hasPrefix(path + "/")
                        && !$0.dropFirst(path.count).split(separator: "/").contains { $0.hasPrefix(".") }
            })
    }
    private static func physicalPath(_ path: String) -> String {
        path.hasPrefix("/tmp/") || path.hasPrefix("/var/") ? "/private" + path : path
    }
    private static func valid(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\0")
    }
    func url(_ parts: [String]) -> URL {
        parts.reduce(root) { $0.appendingPathComponent($1, isDirectory: true) }
    }
    func count(_ parts: [String]) -> Int {
        let path = url(parts).path
        return projects.filter { $0 == path || $0.hasPrefix(path + "/") }.count
    }
    private func access<T>(_ parts: [String], _ work: (Int32) throws -> T) throws -> T {
        let unavailable = FolderError("Folder unavailable. Check its location, permissions and links.")
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY
        var fd = Darwin.open(root.path, flags)
        guard fd >= 0 else { throw unavailable }
        defer { Darwin.close(fd) }
        func visible() -> Bool {
            var info = stat()
            return fstat(fd, &info) == 0 && info.st_flags & UInt32(UF_HIDDEN) == 0
        }
        guard visible() else { throw unavailable }
        for part in parts {
            guard Self.valid(part) else { throw unavailable }
            let child = openat(fd, part, flags)
            guard child >= 0 else { throw unavailable }
            Darwin.close(fd)
            fd = child
            guard visible() else { throw unavailable }
        }
        return try work(fd)
    }
    func checked(_ parts: [String]) throws -> URL {
        try access(parts) { _ in url(parts) }
    }
    func children(_ parts: [String]) throws -> [String] {
        try access(parts) { fd in
            let copy = dup(fd)
            guard copy >= 0, let stream = fdopendir(copy) else {
                if copy >= 0 { Darwin.close(copy) }
                throw FolderError("This folder could not be read.")
            }
            defer { closedir(stream) }
            var names: [String] = []
            while true {
                errno = 0
                guard let entry = readdir(stream) else {
                    if errno != 0 { throw FolderError("Reading was interrupted. Reopen the folder.") }
                    break
                }
                let length = Int(entry.pointee.d_namlen) + 1
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: length) { String(validatingUTF8: $0) }
                }
                guard let name, Self.valid(name) else { continue }
                var info = stat()
                if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                    info.st_mode & S_IFMT == S_IFDIR, info.st_flags & UInt32(UF_HIDDEN) == 0
                {
                    names.append(name)
                }
            }
            return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }
    func folderName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Self.reserved.contains(name) else {
            throw FolderError("Choose a name other than a build or output directory.")
        }
        guard Self.valid(name), !name.contains(":"), name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw FolderError("Use a visible folder name without / or :.")
        }
        return name
    }
    func create(_ raw: String, in parts: [String]) throws -> String {
        let name = try folderName(raw)
        return try access(parts) { fd in
            guard mkdirat(fd, name, 0o755) == 0 else {
                if errno == EEXIST { throw FolderError("“\(name)” already exists. Choose another name.") }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            return name
        }
    }
}

final class ProjectFolders: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let tree: LibraryFolderTree
    private let organizing: Bool
    private var parts = [String]()
    private var names = [String]()
    private var result: URL?
    private let accent = NSColor(srgbRed: 0.09, green: 0.435, blue: 0.435, alpha: 1)
    private let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 670, height: 420),
        styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let table = NSTableView()
    private let path = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let empty = NSTextField(labelWithString: "No subfolders here")
    private lazy var up = button("Up", #selector(goUp), "arrow.up")
    private lazy var choose = button("Use Selected Folder", #selector(chooseSelected))
    private lazy var current = button("Use This Folder", #selector(chooseCurrent))

    static func present(on window: NSWindow, root: URL, projects: [String], organizing: Bool = false, select: @escaping (URL) -> Void) {
        do {
            let browser = try ProjectFolders(root: root, projects: projects, organizing: organizing)
            window.beginSheet(browser.panel) { _ in
                if let url = browser.result { select(url) }
            }
        } catch {
            NSAlert(error: error).beginSheetModal(for: window)
        }
    }

    private init(root: URL, projects: [String], organizing: Bool) throws {
        self.organizing = organizing
        tree = try LibraryFolderTree(root: root, projects: projects)
        super.init()
        setup()
        try browse([])
    }
    private func button(_ title: String, _ action: Selector, _ icon: String? = nil) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        if let icon {
            b.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            b.imagePosition = .imageLeading
        }
        return b
    }
    private func setup() {
        panel.title = "Library Folders"
        panel.minSize = NSSize(width: 595, height: 340)
        panel.appearance = NSAppearance(named: .aqua)
        panel.backgroundColor = .white
        panel.hidesOnDeactivate = false
        let title = NSTextField(labelWithString: "Library Folders")
        title.font = .systemFont(ofSize: 19, weight: .semibold)
        title.textColor = NSColor(srgbRed: 0.125, green: 0.235, blue: 0.33, alpha: 1)
        let header = NSStackView(views: [
            title, NSView(), button("New Folder…", #selector(newFolder), "folder.badge.plus"),
            button("Show in Finder", #selector(showInFinder), "folder"),
        ])
        path.textColor = accent
        path.font = .systemFont(ofSize: 13, weight: .medium)
        path.lineBreakMode = .byTruncatingMiddle
        path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let crumb = NSStackView(views: [up, path, NSView()])
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(enter)
        table.rowHeight = 34
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.setAccessibilityLabel("Subfolders")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let cancel = button("Cancel", #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        current.keyEquivalent = "\r"
        current.bezelColor = accent
        choose.bezelColor = accent
        let footer = NSStackView(views: [cancel, NSView(), current, choose])
        hint.font = .systemFont(ofSize: 12)
        hint.lineBreakMode = .byTruncatingTail
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let content = panel.contentView!
        var top = content.topAnchor
        for view in [header, crumb, scroll, hint, footer] as [NSView] {
            content.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
                view.topAnchor.constraint(equalTo: top, constant: 12),
            ])
            top = view.bottomAnchor
        }
        top.constraint(equalTo: content.bottomAnchor, constant: -14).isActive = true
        empty.textColor = .secondaryLabelColor
        empty.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(empty)
        NSLayoutConstraint.activate([
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        panel.initialFirstResponder = table
    }
    private func browse(_ next: [String]) throws {
        names = try organizing ? tree.organizationFolders(next) : tree.children(next)
        parts = next
        path.stringValue = ([tree.root.lastPathComponent] + parts).joined(separator: "  ›  ")
        path.toolTip = tree.url(parts).path
        current.toolTip = path.toolTip
        up.isEnabled = !parts.isEmpty
        table.deselectAll(nil)
        table.reloadData()
        empty.isHidden = !names.isEmpty
        if !names.isEmpty { table.scrollRowToVisible(0) }
        updateSelection()
    }
    private var selection: [String]? {
        names.indices.contains(table.selectedRow) ? parts + [names[table.selectedRow]] : nil
    }
    private func updateSelection() {
        choose.isEnabled = selection != nil
        choose.toolTip = selection.map { tree.url($0).path }
        current.keyEquivalent = selection == nil ? "\r" : ""
        choose.keyEquivalent = selection == nil ? "" : "\r"
        hint.stringValue =
            names.isEmpty
            ? "Create a subfolder or use this folder."
            : "Double-click to browse. Choose a folder to filter the library."
        hint.textColor = .secondaryLabelColor
        hint.toolTip = nil
    }
    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch {
            hint.stringValue = error.localizedDescription
            hint.toolTip = hint.stringValue
            hint.textColor = .systemRed
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { names.count }
    func tableViewSelectionDidChange(_ notification: Notification) { updateSelection() }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard names.indices.contains(row) else { return nil }
        let name = names[row]
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
        icon.contentTintColor = accent
        let title = NSTextField(labelWithString: name)
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let count = tree.count(parts + [name])
        let summary = NSTextField(
            labelWithString: count == 0 ? "" : count == 1 ? "1 project" : "\(count) projects")
        summary.textColor = accent
        summary.font = .systemFont(ofSize: 12, weight: .medium)
        let arrow = NSImageView()
        arrow.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
        arrow.contentTintColor = .secondaryLabelColor
        let line = NSStackView(views: [icon, title, NSView(), summary, arrow])
        line.spacing = 10
        line.toolTip = tree.url(parts + [name]).path
        return line
    }
    @objc private func enter() {
        guard let selected = selection else { return }
        attempt { try browse(selected) }
    }
    @objc private func goUp() {
        guard !parts.isEmpty else { return }
        attempt { try browse(Array(parts.dropLast())) }
    }
    @objc private func newFolder() {
        let alert = NSAlert()
        alert.messageText = "New Folder"
        alert.informativeText = "Create a folder in “\(path.stringValue)”."
        let field = NSTextField(string: "Untitled Folder")
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        attempt { try browse(parts + [tree.create(field.stringValue, in: parts)]) }
    }
    @objc private func showInFinder() {
        attempt { NSWorkspace.shared.activateFileViewerSelecting([try tree.checked(selection ?? parts)]) }
    }
    @objc private func chooseCurrent() { finish(parts) }
    @objc private func chooseSelected() { if let selection { finish(selection) } }
    private func finish(_ parts: [String]) {
        attempt {
            result = try tree.checked(parts)
            panel.sheetParent?.endSheet(panel)
        }
    }
    @objc private func cancel() { panel.sheetParent?.endSheet(panel) }
}
