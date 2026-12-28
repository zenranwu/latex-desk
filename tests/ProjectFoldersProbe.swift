import Cocoa

@main enum ProjectFoldersProbe {
    static func check(_ ok: Bool, _ message: String) {
        if !ok {
            fputs("Library Folders: \(message)\n", stderr)
            exit(1)
        }
    }
    static func refuse<T>(_ action: () throws -> T) {
        do {
            _ = try action()
            check(false, "Expected rejection")
        } catch {}
    }
    static func wait(_ condition: () -> Bool) {
        let limit = Date().addingTimeInterval(5)
        while !condition() {
            check(Date() < limit, "Timed out")
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
        }
    }
    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    static func main() throws {
        let scratch = CommandLine.arguments[1]
        check(
            scratch.hasPrefix("/private/tmp/latex-desk-folders.")
                && ProcessInfo.processInfo.environment["HOME"] == scratch,
            "Use tests/project-folders.sh")
        let fm = FileManager.default
        let root = URL(fileURLWithPath: scratch + "/LaTeX Projects", isDirectory: true)
        let article = root.appendingPathComponent("Research/2026")
        let other = root.appendingPathComponent("Research/2027")
        for folder in [
            root.appendingPathComponent(".hidden"), article, other, root.appendingPathComponent("Archive"),
        ] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let link = root.appendingPathComponent("linked")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: scratch)
        try "keep".write(to: root.appendingPathComponent("file"), atomically: true, encoding: .utf8)
        let projects = [article.path, article.path, other.path, root.path + "/Researcher/unrelated"]
        let tree = try LibraryFolderTree(root: root, projects: projects)
        check(try tree.children([]) == ["Archive", "Research"], "Hidden, link or file visible")
        check(tree.count(["Research"]) == 2, "Wrong subtree count")
        for name in [".", "..", "nested/name", ".hidden", "Research", "linked", "file", "", "/escape"] {
            refuse { try tree.create(name, in: []) }
        }
        for name in ["linked", ".hidden", "file", "..", "../LaTeX Projects"] {
            refuse { try tree.children([name]) }
            refuse { try tree.create("escape", in: [name]) }
        }
        refuse {
            try LibraryFolderTree(root: link.appendingPathComponent("LaTeX Projects"), projects: []).children([])
        }
        check(!fm.fileExists(atPath: scratch + "/escape"), "Escape created")
        check(try String(contentsOf: root.appendingPathComponent("file"), encoding: .utf8) == "keep", "Overwrite")

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 500),
            styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.orderBack(nil)
        defer { host.close() }
        var chosen: URL?
        func show() -> NSTableView {
            chosen = nil
            ProjectFolders.present(on: host, root: root, projects: projects) { chosen = $0 }
            wait { host.attachedSheet?.isVisible == true }
            return views(host.attachedSheet!.contentView!).compactMap { $0 as? NSTableView }.first!
        }
        func button(_ title: String) -> NSButton {
            views(host.attachedSheet!.contentView!).compactMap { $0 as? NSButton }.first { $0.title == title }!
        }
        func create(_ name: String) {
            let deadline = Date().addingTimeInterval(5)
            let timer = Timer(timeInterval: 0.05, repeats: true) { timer in
                MainActor.assumeIsolated {
                    check(Date() < deadline, "New Folder prompt timed out")
                    guard let prompt = app.modalWindow, let content = prompt.contentView,
                        let field = views(content).compactMap({ $0 as? NSTextField }).first(where: {
                            $0.isEditable
                        })
                    else { return }
                    prompt.makeFirstResponder(nil)
                    field.stringValue = name
                    timer.invalidate()
                    app.stopModal(withCode: .alertFirstButtonReturn)
                }
            }
            RunLoop.main.add(timer, forMode: .modalPanel)
            button("New Folder…").performClick(nil)
            timer.invalidate()
        }
        let table = show()
        check(table.numberOfRows == 2 && !button("Up").isEnabled, "Incorrect root")
        let research = table.view(atColumn: 0, row: 1, makeIfNecessary: true)!
        check(views(research).contains { ($0 as? NSTextField)?.stringValue == "2 projects" }, "Project count")
        table.selectRowIndexes([1], byExtendingSelection: false)
        app.sendAction(table.doubleAction!, to: table.target, from: table)
        check(button("Up").isEnabled && table.numberOfRows == 2, "Double-click navigation")
        create("2026")
        check(table.numberOfRows == 2, "Duplicate entered")
        create("理论")
        create("Drafts")
        check(button("Use This Folder").toolTip == root.path + "/Research/理论/Drafts", "Nested path")
        check(
            views(host.attachedSheet!.contentView!).contains {
                ($0 as? NSTextField)?.stringValue == "LaTeX Projects  ›  Research  ›  理论  ›  Drafts"
            }, "Relative breadcrumb")
        button("Up").performClick(nil)
        check(table.numberOfRows == 1, "Up")
        button("Use This Folder").performClick(nil)
        wait { chosen != nil && host.attachedSheet == nil }
        check(chosen?.path == root.path + "/Research/理论", "Current folder selection")
        let next = show()
        next.selectRowIndexes([0], byExtendingSelection: false)
        button("Use Selected Folder").performClick(nil)
        wait { chosen != nil && host.attachedSheet == nil }
        check(chosen?.path == root.path + "/Archive", "Child selection")
        _ = show()
        button("Cancel").performClick(nil)
        wait { host.attachedSheet == nil }
        check(chosen == nil, "Cancel changed library filter")
        print("Library folder navigation, creation, duplicate, link, scope and selection checks passed.")
    }
}
