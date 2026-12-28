import Cocoa
final class DeskApp {
    let root: String
    init(_ root: String) { self.root = root }
    func failure(_ message: String) { fatalError(message) }
    func call(_ args: [String], completion: @escaping (Any?) -> Void) {
        precondition(args[0] == "native-tool" && args[1].hasPrefix(root + "/"))
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["node", "runtime/cli.cjs"] + args
        process.standardOutput = pipe
        try! process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
        let value = (try! JSONSerialization.jsonObject(with: data) as! [String: Any])["result"]
        DispatchQueue.main.async { completion(value) }
    }
}

@main enum HistoryViewProbe {
    private static func views(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views)
    }
    private static func wait(_ name: String, _ ready: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 8)
        while !ready() {
            precondition(Date() < deadline, name)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
        }
    }
    static func main() throws {
        let root = CommandLine.arguments[1]
        let env = ProcessInfo.processInfo.environment
        precondition(root.hasPrefix("/private/tmp/latex-desk-history-view.") && env["HOME"] == root + "/home"
            && env["CFFIXED_USER_HOME"] == root + "/home" && env["LATEX_DESK_HOME"] == root + "/desk")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let host = DeskApp(root)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1270, height: 804),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let editor = NSTextView(frame: window.contentView!.bounds)
        window.contentView!.addSubview(editor)
        window.makeFirstResponder(editor)
        let history = DeskHistory(app: host, projectPath: root + "/desk/project.json")
        var restored: (String, String)?
        history.onRestore = { restored = ($0, $1) }
        history.present(in: window, currentFile: "main.tex")
        window.contentView!.layoutSubtreeIfNeeded()
        precondition(history.isPresented && editor.isHidden)
        let controls = views(history)
        let table = controls.compactMap { $0 as? NSTableView }.first!
        let source = controls.compactMap { $0 as? NSTextView }.first!
        let mode = controls.compactMap { $0 as? NSSegmentedControl }.first!
        let files = controls.compactMap { $0 as? NSPopUpButton }.first!
        func button(_ name: String) -> NSButton {
            history.layoutSubtreeIfNeeded()
            guard let button = views(history).compactMap({ $0 as? NSButton }).first(where: {
                $0.title.trimmingCharacters(in: .whitespaces) == name || $0.toolTip == name
            }) else { fatalError("Missing " + name) }
            return button
        }
        func click(_ name: String) {
            let control = button(name)
            precondition(!control.isHidden && control.isEnabled, "Inactive " + name)
            control.performClick(nil)
        }
        func select(_ row: Int) {
            table.selectRowIndexes([row], byExtendingSelection: false)
        }
        func changeMode(_ index: Int) {
            mode.selectedSegment = index
            precondition(mode.sendAction(mode.action, to: mode.target))
        }
        let latest = try String(contentsOfFile: root + "/project/main.tex")
        wait("grouped autosaves") { table.numberOfRows == 5 && !source.string.isEmpty }
        history.layoutSubtreeIfNeeded()
        precondition(!source.isEditable && source.string != latest && source.string.contains("optical thickness"))
        var additions = 0, removals = 0
        source.textStorage?.enumerateAttributes(in: NSRange(location: 0, length: source.string.utf16.count)) { attrs, _, _ in
            if attrs[.backgroundColor] != nil { additions += 1 }
            if attrs[.strikethroughStyle] != nil { removals += 1 }
        }
        precondition(additions >= 2 && removals > 0)
        let bitmap = history.bitmapImageRepForCachingDisplay(in: history.bounds)!
        history.cacheDisplay(in: history.bounds, to: bitmap)
        let image = bitmap.representation(using: .png, properties: [:])!
        try image.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        click("Next change")
        click("Previous change")
        click("Restore file…")
        precondition(restored?.0 == "main.tex" && restored?.1 == latest)
        click("Expand autosaves")
        wait("individual saves") { table.numberOfRows == 6 && !source.string.isEmpty }
        select(2)
        wait("earlier autosave") { !source.string.isEmpty && !source.string.contains("optical thickness") }
        click("Collapse autosaves")
        wait("grouped again") { table.numberOfRows == 5 && !source.string.isEmpty }
        select(2)
        wait("deleted file") { files.title == "works.bib" && !source.string.isEmpty }
        precondition(button("Restore file…").isHidden)
        click("Labels")
        wait("labels") { table.numberOfRows == 2 && files.title == "main.tex" && !source.string.isEmpty }
        changeMode(1)
        wait("all saved files") { files.numberOfItems == 2 && !source.string.isEmpty }
        precondition(!source.string.contains("coherent"))
        files.selectItem(withTitle: "works.bib")
        precondition(files.sendAction(files.action, to: files.target))
        wait("saved bibliography") { source.string == "% Revised bibliography\n" }
        precondition(button("Restore file…").isHidden)
        click("All history")
        wait("all history") { table.numberOfRows == 5 && !source.string.isEmpty }
        click("Compare…")
        select(1)
        wait("manual comparison") { source.string.contains("optical thickness") && files.numberOfItems == 2 }
        precondition(button("Restore file…").isHidden)
        click("End comparison")
        wait("automatic comparison") { !source.string.isEmpty && files.numberOfItems == 1 }
        window.setContentSize(NSSize(width: 850, height: 440))
        window.contentView!.layoutSubtreeIfNeeded()
        precondition(history.bounds.width == 850 && source.bounds.width > 350,
            "History size \(history.bounds) and source \(source.bounds) in \(window.contentView!.bounds)")
        click("Label…")
        wait("label sheet") { window.attachedSheet != nil }
        let sheet = window.attachedSheet!
        let field = views(sheet.contentView!).compactMap { $0 as? NSTextField }.first { $0.isEditable }!
        field.stringValue = "Revised abstract"
        window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
        wait("relabel split group") { table.numberOfRows == 6 && window.attachedSheet == nil }
        click("Back to editor")
        precondition(!history.isPresented && !editor.isHidden && window.firstResponder === editor)
        history.present(in: window, currentFile: "works.bib")
        wait("reopened") { table.numberOfRows == 6 && !source.string.isEmpty }
        select(3)
        wait("deleted bibliography") { files.title == "works.bib" && !source.string.isEmpty }
        precondition(button("Restore file…").isHidden)
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        app.sendEvent(escape)
        precondition(!history.isPresented && window.firstResponder === editor, "Escape must restore editor focus")
        window.close()
        print("History overlay, inline edits, grouping, labels, comparisons, clean restoration and focus passed.")
    }
}
