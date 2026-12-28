import Cocoa

private struct FilePanelError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// Keep a canonical anchor even if a folder in the browser is later replaced by a link.
struct ProjectFolder {
    let root: URL
    private(set) var current: URL
    private let fm = FileManager.default

    init(_ directory: String) throws {
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        guard directory.hasPrefix("/"), try Self.isFolder(url) else {
            throw FilePanelError("The project folder is not available.")
        }
        root = try Self.canonical(url)
        current = root
    }
    private static func canonical(_ url: URL) throws -> URL {
        guard url.isFileURL, let path = realpath(url.path, nil) else {
            throw FilePanelError("The file has moved or is unavailable: " + url.lastPathComponent)
        }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path))
    }
    static func isFolder(_ url: URL) throws -> Bool {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        switch attributes[.type] as? FileAttributeType {
        case .typeDirectory: return true
        case .typeRegular: return false
        default: throw FilePanelError("Links and special files are not supported: " + url.lastPathComponent)
        }
    }
    func checked(_ url: URL) throws -> URL {
        guard url.path == root.path || url.path.hasPrefix(root.path + "/"),
            try Self.canonical(url).path == url.path
        else {
            throw FilePanelError("This location is no longer inside the project.")
        }
        _ = try Self.isFolder(url)
        return url
    }
    mutating func visit(_ url: URL) throws {
        let folder = try checked(url)
        guard try Self.isFolder(folder) else { throw FilePanelError("Choose a folder.") }
        current = folder
    }
    func files() throws -> [URL] {
        let paths = try fm.contentsOfDirectory(
            at: checked(current), includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles)
        return paths.filter { (try? Self.isFolder($0)) != nil }.sorted {
            if $0.hasDirectoryPath != $1.hasDirectoryPath { return $0.hasDirectoryPath }
            return $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }
    private func validate(_ name: String) throws {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
            !name.contains("\0")
        else { throw FilePanelError("Use a visible file name without / or :.") }
    }
    // Never replace a file, even when a different process takes the name after listing.
    private func publish(_ name: String, folder: Bool, create: (String) -> Int32) throws -> URL {
        try validate(name)
        let base = folder ? name : (name as NSString).deletingPathExtension
        let ext = String(name.dropFirst(base.count))
        let parent = try checked(current)
        for i in 0..<10000 {
            let suffix = i == 0 ? "" : (i == 1 ? " copy" : " copy \(i)")
            let target = parent.appendingPathComponent(base + suffix + ext, isDirectory: folder)
            if create(target.path) == 0 { return target }
            let code = errno
            if code != EEXIST { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        }
        throw FilePanelError("Too many files have the same name.")
    }
    func newItem(_ name: String, folder: Bool) throws -> URL {
        try publish(name.trimmingCharacters(in: .whitespacesAndNewlines), folder: folder) { path in
            if folder { return mkdir(path, 0o755) }
            let fd = Darwin.open(path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o644)
            return fd < 0 ? -1 : Darwin.close(fd)
        }
    }
    func paste(_ inputs: [URL]) throws -> [URL] {
        guard !inputs.isEmpty else { throw FilePanelError("Copy files in Finder or Project Files first.") }
        let destination = try checked(current)
        let sources = try inputs.map { url -> (URL, Bool) in
            guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else {
                throw FilePanelError("Paste local files only.")
            }
            let folder = try Self.isFolder(url)
            let source = try Self.canonical(url)
            try validate(source.lastPathComponent)
            if folder {
                var relation = FileManager.URLRelationship.other
                try fm.getRelationship(&relation, ofDirectoryAt: source, toItemAt: destination)
                guard relation == .other else { throw FilePanelError("A folder cannot be copied into itself.") }
                var failure: Error?
                guard
                    let walker = fm.enumerator(
                        at: source, includingPropertiesForKeys: nil,
                        errorHandler: {
                            _, error in
                            failure = error
                            return false
                        })
                else { throw FilePanelError("Cannot read " + source.lastPathComponent) }
                for case let child as URL in walker { _ = try Self.isFolder(child) }
                if let failure { throw failure }
            }
            return (source, folder)
        }
        let staging = try checked(destination).appendingPathComponent(
            ".desk-copy-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(
            at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            if (try? checked(staging)) != nil { try? fm.removeItem(at: staging) }
        }
        for (index, item) in sources.enumerated() {
            let source = item.0
            guard try Self.canonical(source).path == source.path, try Self.isFolder(source) == item.1 else {
                throw FilePanelError("A source changed during the copy. Try again.")
            }
            try fm.copyItem(at: source, to: checked(staging).appendingPathComponent(String(index)))
        }
        return try sources.enumerated().map { index, item in
            let temporary = staging.appendingPathComponent(String(index))
            return try publish(item.0.lastPathComponent, folder: item.1) {
                renamex_np(temporary.path, $0, UInt32(RENAME_EXCL))
            }
        }
    }
}

private final class FilesSheet: NSPanel {
    var shortcut: ((String) -> Void)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !(firstResponder is NSTextView),
            event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
            let key = event.charactersIgnoringModifiers, ["c", "v"].contains(key)
        {
            shortcut?(key)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class ProjectFiles: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let ink = NSColor(srgbRed: 0.125, green: 0.235, blue: 0.33, alpha: 1)
    private let teal = NSColor(srgbRed: 0.09, green: 0.435, blue: 0.435, alpha: 1)
    private let pane = FilesSheet(
        contentRect: NSRect(x: 0, y: 0, width: 710, height: 430),
        styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let path = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let board: NSPasteboard
    private let main: String
    private var folder: ProjectFolder
    private var entries: [URL] = []
    private var chosen: String?
    private var buttons: [NSButton] = []
    private var busy = false
    private func isSource(_ url: URL) -> Bool { ["tex", "bib"].contains(url.pathExtension.lowercased()) }
    private func itemCount(_ count: Int) -> String { count == 1 ? "1 item" : "\(count) items" }
    let table = NSTableView()
    private lazy var up = button("Up", "arrow.up", #selector(parentFolder))
    private lazy var openButton = button("Open", "", #selector(openSelected))
    private lazy var copyButton = button("Copy", "doc.on.doc", #selector(copyFiles))
    private var selection: [URL] {
        table.selectedRowIndexes.compactMap { entries.indices.contains($0) ? entries[$0] : nil }
    }

    static func present(on window: NSWindow, directory: String, main: String, open: @escaping (String) -> Void) {
        do {
            let files = try ProjectFiles(directory: directory, main: main, board: .general)
            files.show(on: window, open: open)
        } catch {
            NSAlert(error: error).beginSheetModal(for: window)
        }
    }
    init(directory: String, main: String, board: NSPasteboard) throws {
        self.folder = try ProjectFolder(directory)
        self.main = main
        self.board = board
        super.init()
        setup()
        try reload()
    }
    func show(on window: NSWindow, open: @escaping (String) -> Void) {
        window.beginSheet(pane) { [self] _ in
            if let chosen { open(chosen) }
        }
    }
    private func button(_ title: String, _ icon: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        if !icon.isEmpty {
            b.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            b.imagePosition = .imageLeading
        }
        buttons.append(b)
        return b
    }
    private func setup() {
        pane.title = "Project Files"
        pane.appearance = NSAppearance(named: .aqua)
        pane.backgroundColor = .white
        pane.minSize = NSSize(width: 660, height: 360)
        pane.hidesOnDeactivate = false
        pane.shortcut = { [weak self] key in
            if key == "c" { self?.copyFiles() } else { self?.pasteFiles() }
        }
        let title = NSTextField(labelWithString: "Project Files")
        title.font = .systemFont(ofSize: 19, weight: .semibold)
        title.textColor = ink
        path.font = .systemFont(ofSize: 13, weight: .medium)
        path.textColor = teal
        for field in [path, status] {
            field.lineBreakMode = .byTruncatingMiddle
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let header = NSStackView(views: [title, NSView(), path, up])
        let tools = NSStackView(views: [
            button("New File", "doc.badge.plus", #selector(createFile)),
            button("New Folder", "folder.badge.plus", #selector(createFolder)),
            NSView(), copyButton, button("Paste", "doc.on.clipboard", #selector(pasteFiles)),
            button("Finder", "folder", #selector(finder)),
        ])
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.delegate = self
        table.dataSource = self
        table.rowHeight = 30
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.target = self
        table.doubleAction = #selector(openSelected)
        table.setAccessibilityLabel("Project files")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        openButton.bezelColor = teal
        openButton.keyEquivalent = "\r"
        openButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 124).isActive = true
        let done = button("Done", "", #selector(dismiss))
        done.keyEquivalent = "\u{1b}"
        status.font = .systemFont(ofSize: 12)
        let footer = NSStackView(views: [status, NSView(), done, openButton])
        let content = pane.contentView!
        var top = content.topAnchor
        for view in [header, tools, scroll, footer] as [NSView] {
            content.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 17),
                view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -17),
                view.topAnchor.constraint(equalTo: top, constant: 12),
            ])
            top = view.bottomAnchor
        }
        top.constraint(equalTo: content.bottomAnchor, constant: -13).isActive = true
        pane.initialFirstResponder = table
    }
    private func report(_ text: String, error: Bool = false) {
        status.stringValue = text
        status.toolTip = text
        status.textColor = error ? .systemRed : .secondaryLabelColor
    }
    private func reload(select targets: [URL] = []) throws {
        entries = try folder.files()
        path.stringValue =
            folder.root.lastPathComponent + String(folder.current.path.dropFirst(folder.root.path.count))
        path.toolTip = folder.current.path
        table.reloadData()
        let paths = Set(targets.map(\.path))
        let indexes = IndexSet(entries.indices.filter { paths.contains(entries[$0].path) })
        table.selectRowIndexes(indexes, byExtendingSelection: false)
        if let first = indexes.first { table.scrollRowToVisible(first) }
        report(entries.isEmpty ? "This folder is empty." : itemCount(entries.count))
        update()
    }
    private func update() {
        up.isEnabled = !busy && folder.current.path != folder.root.path
        copyButton.isEnabled = !busy && !selection.isEmpty
        openButton.isEnabled = !busy && selection.count == 1
        if let file = selection.first, !file.hasDirectoryPath, !isSource(file) {
            openButton.title = "Show in Finder"
        } else {
            openButton.title = "Open"
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }
    func tableViewSelectionDidChange(_ notification: Notification) { update() }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard entries.indices.contains(row) else { return nil }
        let url = entries[row]
        let label = NSTextField(labelWithString: url.lastPathComponent)
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let icon = NSImageView()
        icon.image = NSImage(
            systemSymbolName: url.hasDirectoryPath ? "folder.fill" : "doc", accessibilityDescription: nil)
        icon.contentTintColor = teal
        icon.widthAnchor.constraint(equalToConstant: 21).isActive = true
        let info = NSTextField(labelWithString: url.path == main ? "Main" : "")
        info.font = .systemFont(ofSize: 11, weight: .medium)
        info.textColor = teal
        return NSStackView(views: [icon, label, NSView(), info])
    }
    private func attempt(_ action: () throws -> Void) {
        guard !busy else { return }
        do { try action() } catch { report(error.localizedDescription, error: true) }
    }
    @objc func parentFolder() {
        guard folder.current.path != folder.root.path else { return }
        attempt {
            let old = folder.current
            try folder.visit(old.deletingLastPathComponent())
            try reload(select: [old])
        }
    }
    @objc private func dismiss() { if !busy { pane.sheetParent?.endSheet(pane) } }
    @objc func openSelected() {
        guard let url = selection.first, selection.count == 1 else { return }
        attempt {
            _ = try folder.checked(url)
            if try ProjectFolder.isFolder(url) {
                try folder.visit(url)
                try reload()
            } else if isSource(url) {
                chosen = url.path
                dismiss()
            } else {
                finder()
            }
        }
    }
    @objc private func finder() {
        attempt {
            let files = try selection.map(folder.checked)
            if files.isEmpty {
                let here = try folder.checked(folder.current)
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: here.path)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting(files)
            }
        }
    }
    @objc private func createFile() { create(false) }
    @objc private func createFolder() { create(true) }
    private func create(_ directory: Bool) {
        guard !busy else { return }
        let prompt = NSAlert()
        prompt.messageText = directory ? "New Folder" : "New File"
        prompt.informativeText = "Existing items keep their names. A duplicate will be given a new name."
        let field = NSTextField(string: directory ? "New Folder" : "untitled.tex")
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        prompt.accessoryView = field
        prompt.window.initialFirstResponder = field
        prompt.addButton(withTitle: "Create")
        prompt.addButton(withTitle: "Cancel")
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        attempt {
            let item = try folder.newItem(field.stringValue, folder: directory)
            try reload(select: [item])
            report("Created " + item.lastPathComponent)
        }
    }
    @objc func copyFiles() {
        attempt {
            let urls = try selection.map(folder.checked)
            guard !urls.isEmpty else { return }
            board.clearContents()
            guard board.writeObjects(urls as [NSURL]) else { throw FilePanelError("Could not copy these files.") }
            report("Copied \(itemCount(urls.count)). Paste here or in Finder.")
        }
    }
    @objc func pasteFiles() {
        guard !busy else { return }
        let urls =
            board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        busy = true
        for button in buttons { button.isEnabled = false }
        report("Copying…")
        let target = folder
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try target.paste(urls) }
            DispatchQueue.main.async {
                self.busy = false
                for button in self.buttons { button.isEnabled = true }
                self.update()
                self.attempt {
                    let copied = try result.get()
                    try self.reload(select: copied)
                    self.report("Pasted \(self.itemCount(copied.count)).")
                }
            }
        }
    }
}
