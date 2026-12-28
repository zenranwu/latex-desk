import Cocoa

// No launcher, personal library, real move, Finder or recent-history storage is involved.
typealias Payload = [String: Any]
enum BrowserPalette {
    static let ink = NSColor(srgbRed: 0.125, green: 0.235, blue: 0.33, alpha: 1)
    static let accent = NSColor(srgbRed: 0.09, green: 0.435, blue: 0.435, alpha: 1)
    static let secondary = NSColor(srgbRed: 0.325, green: 0.408, blue: 0.459, alpha: 1)
}
final class DeskApp {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 550),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let libraryRoot = URL(fileURLWithPath: CommandLine.arguments[1] + "/Library", isDirectory: true)
    var busy = false
    var rows = [Payload]()
    var opened: String?
    var added: String?
    func call(_ args: [String], completion: @escaping (Any?) -> Void) {
        if args.first == "forget-recent" {
            let i = rows.firstIndex { $0["root"] as? String == args[1] }!
            rows[i]["opened"] = ""
        } else { precondition(args == ["recents"]) }
        completion(rows)
    }
    func openLibraryItem(_ item: Payload) {
        precondition(window.attachedSheet == nil)
        opened = item["root"] as? String
    }
    func addRecentToLibrary(_ item: Payload) {
        precondition(window.attachedSheet == nil)
        added = item["root"] as? String
    }
}

@main enum RecentProbe {
    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    static func wait(_ step: String, _ done: () -> Bool) {
        let limit = Date().addingTimeInterval(5)
        while !done() {
            if Date() > limit { fputs("Timeout: \(step)\n", stderr); exit(1) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
        }
    }
    static func main() throws {
        let root = CommandLine.arguments[1]
        precondition(root.hasPrefix("/private/tmp/latex-desk-recent.") && ProcessInfo.processInfo.environment["HOME"] == root)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let desk = DeskApp()
        desk.window.isReleasedWhenClosed = false
        defer { desk.window.close() }
        let inside = root + "/Library/Transport/main.tex", outside = root + "/Library Notes/main.tex"
        let fm = FileManager.default
        for (path, name, date) in [
            (outside, "Notes", "2026-12-03T11:11:11Z"),
            (inside, "Conductivity " + String(repeating: "study ", count: 40), "2026-12-04T10:11:12.345Z"),
            (root + "/.Trash/old.tex", "Deleted", "2026-12-09T10:11:12Z"),
            (root + "/.Trashes/501/old.tex", "Removed", "2026-12-09T10:11:12Z"),
            (root + "/unopened.tex", "Imported", ""),
        ] {
            try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try "Sample".write(toFile: path, atomically: true, encoding: .utf8)
            desk.rows.append(["root": path, "name": name, "opened": date, "favorite": true])
        }
        desk.rows.append(["root": root + "/missing.tex", "opened": "2026-12-15T00:00:00Z"])
        func show(_ count: Int) -> NSTableView {
            desk.showRecents()
            let sheet = desk.window.attachedSheet!
            sheet.setFrame(NSRect(origin: sheet.frame.origin, size: sheet.minSize), display: true)
            let table = views(sheet.contentView!).compactMap { $0 as? NSTableView }.first!
            wait("load recent items") { table.numberOfRows == count }
            return table
        }
        func context(_ table: NSTableView, _ row: Int) -> NSMenu {
            let point = table.convert(NSPoint(x: 20, y: table.rect(ofRow: row).midY), to: nil)
            let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: table.window!.windowNumber, context: nil, eventNumber: 1,
                clickCount: 1, pressure: 1)!
            return table.menu(for: event)!
        }
        let table = show(2)
        let first = table.view(atColumn: 0, row: 0, makeIfNecessary: true)!
        precondition(first.toolTip == inside && views(first).contains { ($0 as? NSTextField)?.stringValue == "In Library" })
        precondition(context(table, 0).item(withTitle: "Add to Library") == nil)
        let title = views(first).compactMap { $0 as? NSButton }.first!
        title.performClick(nil)
        wait("title click") { desk.opened == inside }
        let second = show(2)
        let menu = context(second, 1)
        precondition(menu.item(withTitle: "Show in Finder") != nil)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Add to Library"))
        wait("add external paper") { desk.added == outside }
        let third = show(2)
        let forget = context(third, 0)
        forget.performActionForItem(at: forget.indexOfItem(withTitle: "Remove from Recent"))
        precondition(third.numberOfRows == 1 && desk.rows[1]["favorite"] as? Bool == true && fm.fileExists(atPath: inside))
        let search = views(third.window!.contentView!).compactMap { $0 as? NSSearchField }.first!
        for (term, count) in [("missing", 0), ("Notes", 1), (outside, 1), ("   ", 1)] {
            search.stringValue = term
            search.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: search))
            precondition(third.numberOfRows == count)
        }
        _ = search.delegate?.control?(search, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        wait("Return key") { desk.opened == outside }
        let last = show(1)
        let field = views(last.window!.contentView!).compactMap { $0 as? NSSearchField }.first!
        _ = field.delegate?.control?(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        wait("Escape") { desk.window.attachedSheet == nil }
        print("Open Recent filtering, sorting, menu actions, title click, keyboard and forget checks passed.")
    }
}
