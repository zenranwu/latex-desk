import Cocoa

@main enum ProjectDatesProbe {
    static func main() {
        let root = CommandLine.arguments[1]
        let env = ProcessInfo.processInfo.environment
        precondition(root.hasPrefix("/private/tmp/latex-desk-dates.") && env["HOME"] == root && env["CFFIXED_USER_HOME"] == root)
        let date = ProjectModified.parse("2026-12-28T12:34:56.000Z")!
        precondition(ProjectModified.parse("2026-12-28T12:34:56Z") == date)
        precondition(ProjectModified.parse("bad timestamp") == nil)
        for (age, expected) in [
            (-120, "Dec 28, 2026"), (-1, "Just now"), (0, "Just now"), (59, "Just now"),
            (60, "1 minute ago"), (900, "15 minutes ago"), (3599, "59 minutes ago"),
            (3600, "1 hour ago"), (86399, "23 hours ago"), (86400, "1 day ago"),
            (604799, "6 days ago"), (604800, "Dec 28, 2026")
        ] {
            let label = ProjectModified.label(for: date, at: date.addingTimeInterval(Double(age)))
            precondition(label == expected, "At \(age) seconds got \(label), expected \(expected)")
        }

        // A real table in an offscreen window, with in-memory index rows only.
        NSApplication.shared.setActivationPolicy(.prohibited)
        let desk = DeskApp()
        let frame = NSRect(x: 0, y: 0, width: 850, height: 250)
        let browser = ProjectBrowser(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        desk.window = browser
        browser.isReleasedWhenClosed = false
        defer { browser.close() }
        let table = desk.table
        let header = LibraryHeader(browser, table: table)
        let scroll = NSScrollView(frame: frame)
        browser.contentView!.addSubview(scroll)
        browser.contentView!.addSubview(header)
        let column = NSTableColumn(identifier: .init("project"))
        column.width = frame.width
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 45
        table.delegate = desk
        table.dataSource = desk
        scroll.documentView = table
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        desk.recents = (0..<40).reversed().map { n in
            let stamp = iso.string(from: date.addingTimeInterval(-Double(n * 60)))
            return ["root": root + "/Paper \(n)/main.tex", "name": "Paper \(n)", "modified": stamp, "inLibrary": true]
        }
        desk.reloadProjects(refreshNav: false)
        let selected = 15
        table.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false)
        table.scrollRowToVisible(selected)
        browser.contentView!.layoutSubtreeIfNeeded()
        let cell = table.view(atColumn: 0, row: selected, makeIfNecessary: true)!
        let stamp = date.addingTimeInterval(-900)
        let precise = DateFormatter.localizedString(from: stamp, dateStyle: .full, timeStyle: .long)
        let field = cell.subviews.compactMap { $0 as? NSTextField }.first { $0.toolTip == precise }!
        let order = browser.indices
        let origin = table.visibleRect.origin
        precondition(order == Array(desk.recents.indices.reversed()) && origin.y > 0)
        header.refreshModifiedDates(at: date)
        precondition(field.stringValue == "15 minutes ago")
        header.refreshModifiedDates(at: date.addingTimeInterval(2700))
        precondition(field.stringValue == "1 hour ago" && field.toolTip == precise)
        precondition(table.selectedRow == selected && table.visibleRect.origin == origin && order == browser.indices)
        precondition(table.view(atColumn: 0, row: selected, makeIfNecessary: false) === cell)
        print("Relative times, absolute dates, exact tooltips and in-place library refresh passed.")
    }
}
