import Cocoa

@main enum ProjectFilesProbe {
    static func expect(_ condition: Bool, _ label: String) {
        if !condition {
            fputs("Project Files: \(label)\n", stderr)
            exit(1)
        }
    }
    static func refused<T>(_ action: () throws -> T) {
        do {
            _ = try action()
            expect(false, "Unsafe operation accepted")
        } catch {}
    }
    static func waitFor(_ label: String, _ ready: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !ready() {
            expect(Date() < deadline, label)
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
        }
    }
    static func main() throws {
        let scratch = CommandLine.arguments[1]
        expect(
            scratch.hasPrefix("/private/tmp/latex-desk-files.")
                && ProcessInfo.processInfo.environment["HOME"] == scratch,
            "Use tests/project-files.sh")
        let base = URL(fileURLWithPath: scratch, isDirectory: true)
        let root = base.appendingPathComponent("Example Paper", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        var folder = try ProjectFolder(root.path)
        let main = try folder.newItem("main.tex", folder: false)
        let chapter = try folder.newItem("章节.tex", folder: false)
        let nested = try folder.newItem("Sections", folder: true)
        try "Article".write(to: main, atomically: true, encoding: .utf8)
        try "Results".write(to: chapter, atomically: true, encoding: .utf8)
        expect(
            try folder.newItem("main.tex", folder: false).lastPathComponent == "main copy.tex",
            "New file collision")
        let copied = try folder.paste([main, nested])
        expect(copied.map(\.lastPathComponent) == ["main copy 2.tex", "Sections copy"], "Copy collision")
        expect(try String(contentsOf: main, encoding: .utf8) == "Article", "Source overwritten")
        for name in ["", ".", "../escape", "/outside", "a/b", ".hidden"] {
            refused { try folder.newItem(name, folder: false) }
        }
        refused { try folder.visit(base) }
        refused { try folder.paste([root]) }
        try folder.visit(nested)
        refused { try folder.paste([root]) }
        try folder.visit(root)
        let bad = try folder.newItem("Linked folder", folder: true)
        let link = bad.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: base)
        refused { try folder.visit(link) }
        refused { try folder.paste([link]) }
        refused { try folder.paste([bad]) }
        let replaced = try folder.newItem("Replaced", folder: true)
        try folder.visit(replaced)
        try fm.moveItem(at: replaced, to: root.appendingPathComponent("Original"))
        try fm.createSymbolicLink(at: replaced, withDestinationURL: base)
        refused { try folder.newItem("escaped.tex", folder: false) }
        refused { try folder.paste([chapter]) }
        try folder.visit(root)

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        // Use a private pasteboard and synthetic events sent to this sheet only.
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 490),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        defer { window.close() }
        let panel = try ProjectFiles(directory: root.path, main: main.path, board: board)
        var opened: String?
        panel.show(on: window) { opened = $0 }
        let sheet = window.attachedSheet!
        let table = panel.table
        waitFor("Sheet did not appear") { sheet.isVisible && table.numberOfRows >= 5 }
        func select(_ urls: [URL]) throws {
            let paths = try folder.files().map(\.path)
            let rows = urls.compactMap { paths.firstIndex(of: $0.path) }
            expect(rows.count == urls.count, "Test files missing")
            table.selectRowIndexes(IndexSet(rows), byExtendingSelection: false)
        }
        func shortcut(_ character: String) {
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 0, windowNumber: sheet.windowNumber, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: character == "c" ? 8 : 9)!
            expect(sheet.performKeyEquivalent(with: event), "Shortcut \(character) was ignored")
        }
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        for (title, name) in [("New File", "references.bib"), ("New Folder", "Charts")] {
            let buttons = views(sheet.contentView!).compactMap { $0 as? NSButton }
            guard let button = buttons.first(where: { $0.title == title }) else {
                expect(false, "Missing \(title)")
                return
            }
            let deadline = Date().addingTimeInterval(5)
            let timer = Timer(timeInterval: 0.05, repeats: true) { timer in
                MainActor.assumeIsolated {
                    expect(Date() < deadline, "Naming dialog timed out")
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
            button.performClick(nil)
            timer.invalidate()
            expect(fm.fileExists(atPath: root.appendingPathComponent(name).path), "\(title) failed")
        }
        try select([main, chapter])
        shortcut("c")
        expect(board.pasteboardItems?.count == 2, "Did not copy both file URLs")
        try select([nested])
        panel.openSelected()
        try folder.visit(nested)
        expect(table.numberOfRows == 0, "Failed to enter subfolder")
        shortcut("v")
        waitFor("Multi-file paste failed") { table.numberOfRows == 2 }
        expect(table.numberOfSelectedRows == 2, "Pasted files not selected")
        shortcut("v")
        waitFor("Repeat paste failed") { table.numberOfRows == 4 }
        let duplicate = nested.appendingPathComponent("章节 copy.tex")
        expect(try String(contentsOf: duplicate, encoding: .utf8) == "Results", "Pasted data changed")
        panel.parentFolder()
        try folder.visit(root)
        expect(try table.numberOfRows == folder.files().count, "Up navigation")
        try select([main])
        panel.openSelected()
        waitFor("TeX callback failed") { opened == main.path && window.attachedSheet == nil }
        let bibliography = root.appendingPathComponent("references.bib")
        let again = try ProjectFiles(directory: root.path, main: main.path, board: board)
        again.show(on: window) { opened = $0 }
        let index = try folder.files().firstIndex { $0.path == bibliography.path }!
        again.table.selectRowIndexes([index], byExtendingSelection: false)
        again.openSelected()
        waitFor("BibTeX callback failed") { opened == bibliography.path && window.attachedSheet == nil }
        print("Project Files creation, navigation, copy/paste, collisions, link and recursion checks passed.")
    }
}
