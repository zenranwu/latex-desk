import Cocoa

// Exercise active-window mouse handling without taking focus from other apps.
private final class ProbeApp: NSApplication {
    override var isActive: Bool { true }
}

// Exercise the AppKit delegates without sending a drag to the user's desktop.
private final class LibraryDrag: NSObject, NSDraggingInfo {
    let draggingSource: Any?
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingLocation: NSPoint
    var draggingDestinationWindow: NSWindow? { (draggingSource as? NSView)?.window }
    let draggingSourceOperationMask = NSDragOperation.move
    let draggingSequenceNumber = 1
    let draggedImageLocation = NSPoint.zero
    var draggedImage: NSImage? { nil }
    var draggingFormation = NSDraggingFormation.none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight = NSSpringLoadingHighlight.none
    init(_ source: NSView, _ token: String, at point: NSPoint) {
        draggingSource = source
        draggingLocation = point
        super.init()
        draggingPasteboard.setString(token, forType: DeskApp.projectDragType)
    }
    deinit { draggingPasteboard.releaseGlobally() }
    func resetSpringLoading() {}
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?,
        classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

@main enum LibraryProbe {
    static func check(_ ok: Bool, _ step: String) {
        if !ok {
            fputs("Library probe: \(step)\n", stderr)
            exit(1)
        }
    }
    static func wait(_ step: String, _ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(25)
        while !done() {
            check(Date() < deadline, "Timeout: " + step)
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
        }
    }
    static func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    static func main() throws {
        let root = CommandLine.arguments[1]
        let env = ProcessInfo.processInfo.environment
        check(
            root.hasPrefix("/private/tmp/latex-desk-library.") && env["HOME"] == root
                && env["CFFIXED_USER_HOME"] == root && env["LATEX_DESK_HOME"] == root + "/desk"
                && env["DESK_PROBE_RESOURCES"] == root + "/resources", "Use tests/library-window.sh")
        let library = root + "/LaTeX Projects"
        let main = library + "/Transport/main.tex"
        let supplement = library + "/Transport/supplement.tex"
        let optics = library + "/Optics/main.tex"
        let rootFolders = [library + "/2026", library + "/Drafts"]
        let target = library + "/2026/Papers"
        let moved = target + "/Transport"
        let movedMain = moved + "/main.tex"
        let movedSupplement = moved + "/supplement.tex"
        let nextLibrary = root + "/New Library"
        let nextFolders = rootFolders.map { nextLibrary + $0.dropFirst(library.count) }
        let finalTarget = nextLibrary + "/2026/Papers"
        let finalMain = nextLibrary + "/2026/Papers/Transport/main.tex"
        let finalSupplement = nextLibrary + "/2026/Papers/Transport/supplement.tex"
        let renamedTarget = nextLibrary + "/2026/Manuscripts"
        let renamedTransport = renamedTarget + "/Transport/main.tex"
        let renamedNotes = renamedTarget + "/Transport/supplement.tex"
        let restoredOptics = nextLibrary + "/Optics/main.tex"
        let external = root + "/External/main.tex"
        let fm = FileManager.default
        let externalData = try Data(contentsOf: URL(fileURLWithPath: external))
        try fm.createDirectory(atPath: target + "/Archive", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: library + "/Drafts", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: nextLibrary, withIntermediateDirectories: true)

        let app = ProbeApp.shared
        app.setActivationPolicy(.prohibited)
        UserDefaults.standard.set(library, forKey: "LaTeXDesk.LibraryRoot")
        let desk = DeskApp()
        app.delegate = desk
        desk.createMenu()
        desk.createWindow()
        let browser = desk.window as! ProjectBrowser
        check(browser.section == .all && browser.folder == nil && browser.group == nil, "Start in flat All projects")

        if fm.fileExists(atPath: desk.resources + "/AppIcon.icns") {
            let mark = views(browser.contentView!).first { $0.identifier?.rawValue == "libraryBrand" } as? NSImageView
            let bundled = NSImage(data: try Data(contentsOf: URL(fileURLWithPath: desk.resources + "/AppIcon.icns")))
            check(mark?.image != nil && mark?.image?.tiffRepresentation == bundled?.tiffRepresentation, "Bundled TeX icon")
        }
        let defaults = UserDefaults.standard
        defaults.set(root + "/Offline", forKey: "LaTeXDesk.LibraryRoot")
        desk.refreshRecents()
        desk.reloadProjects(refreshNav: false)
        check(!browser.emptyAction.isHidden && browser.emptyAction.title == "Reconnect Library…", "Missing library")
        try fm.createDirectory(atPath: root + "/Offline", withIntermediateDirectories: true)
        desk.reconnectLibrary()
        wait("reconnected") { browser.libraryIssue == nil && browser.emptyAction.title == "Open Recent…" }
        defaults.set(library, forKey: "LaTeXDesk.LibraryRoot")
        print("Bundled brand and library reconnect passed")
        // Only approve the exact, generated fixture currently being opened.
        var requested = ""
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            guard let content = NSApp.modalWindow?.contentView else { return }
            let labels = views(content).compactMap { ($0 as? NSTextField)?.stringValue }
            check(
                [main, supplement, movedMain, finalMain, renamedTransport, external, optics, restoredOptics].contains(requested)
                    && labels.contains("Trust this project?") && labels.contains { $0.hasPrefix(requested + "\n") },
                "Unexpected modal \(labels)")
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }

        func roots() -> [String] {
            browser.indices.compactMap { desk.recents.indices.contains($0) ? desk.recents[$0]["root"] as? String : nil }
        }
        func expect(_ label: String, _ expected: [String], folders: [String] = []) {
            wait(label) {
                !desk.busy && desk.table.numberOfRows == folders.count + expected.count &&
                    browser.folderRows.count == folders.count && Set(browser.folderRows.map(\.path)) == Set(folders) &&
                    browser.indices.count == expected.count && Set(roots()) == Set(expected)
            }
            check(browser.empty.isHidden == (!expected.isEmpty || !folders.isEmpty), label + " empty state")
            let topLevel = browser.folder == nil || browser.folder?.path == desk.libraryRoot.path
            check(browser.upButton.isHidden == topLevel, label + " parent navigation")
            for row in browser.folderRows.indices {
                check(desk.recentIndex(row) == -1 && desk.projectDragItem(forRow: row) == nil,
                      label + " folder cannot target a manuscript")
            }
            for (offset, index) in browser.indices.enumerated() {
                check(desk.recentIndex(browser.folderRows.count + offset) == index, label + " project row offset")
            }
        }
        func projectRow(_ path: String) -> Int {
            let position = roots().firstIndex(of: path)
            check(position != nil, "Project missing from the current table")
            return browser.folderRows.count + position!
        }
        func enter(_ path: String) {
            let index = browser.folderRows.firstIndex { $0.path == path }
            check(index != nil, "Expected a navigable directory")
            desk.openRow(index!)
            check(browser.folder?.path == path, "Open folder in the same browser")
        }
        func sidebar() -> [LibraryButton] {
            browser.sidebar.arrangedSubviews.compactMap { $0 as? LibraryButton }
        }
        func side(_ title: String) -> LibraryButton {
            let result = sidebar().first { $0.title == title }
            check(result != nil, "Missing sidebar item " + title)
            return result!
        }
        func filter(_ section: LibrarySection = .all, tag: String? = nil, folder: String? = nil, query: String = "") {
            browser.section = section
            browser.revealRoot = nil
            browser.group = tag
            let browseRoot = section == .all && tag == nil && query.isEmpty
            browser.folder = folder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? (browseRoot ? desk.libraryRoot : nil)
            browser.search.stringValue = query
            desk.reloadProjects()
        }
        func item(_ path: String) -> NSMenuItem {
            let item = NSMenuItem()
            item.representedObject = path
            return item
        }
        func indexed(_ path: String) -> Payload? {
            desk.recents.first(where: { $0["root"] as? String == path })
        }
        func event(_ type: NSEvent.EventType, in table: NSTableView, row: Int = 0) -> NSEvent {
            table.window?.contentView?.layoutSubtreeIfNeeded()
            table.scrollRowToVisible(row)
            let rect = table.rect(ofRow: row)
            let point = table.convert(NSPoint(x: rect.minX + 72, y: rect.midY), to: nil)
            return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: table.window!.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        }
        func recentExternal() -> (NSWindow, NSTableView) {
            desk.showRecents()
            wait("recent documents") { browser.attachedSheet != nil }
            let recent = browser.attachedSheet!
            let controls = views(recent.contentView!)
            let search = controls.compactMap { $0 as? NSSearchField }.first!
            let list = controls.compactMap { $0 as? NSTableView }.first!
            wait("recent index") { list.numberOfRows >= 3 }
            search.stringValue = external
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: search)
            wait("external visible in Recent") { list.numberOfRows == 1 }
            return (recent, list)
        }
        func open(_ path: String) -> Manuscript {
            requested = path
            browser.makeKeyAndOrderFront(nil)
            filter(query: path)
            expect("search " + path, [path])
            if path == supplement {
                // NSTableView consumes mouse-up synchronously during mouse-down.
                browser.becomeKey()
                let down = event(.leftMouseDown, in: desk.table)
                app.postEvent(event(.leftMouseUp, in: desk.table), atStart: true)
                browser.makeFirstResponder(desk.table)
                browser.sendEvent(down)
                let t = desk.table
                let p = t.convert(down.locationInWindow, from: nil)
                check(desk.busy || desk.documents[path] != nil,
                    "Click at \(p) row \(t.row(at:p)) selected \(t.selectedRow) clicked \(t.clickedRow) key \(browser.isKeyWindow) active \(app.isActive) hit \(String(describing: browser.contentView?.hitTest(down.locationInWindow)))")
            } else {
                desk.openRow(0)
            }
            wait("open " + path) { !desk.busy && desk.documents[path]?.building == false }
            requested = ""
            let paper = desk.documents[path]!
            check(paper.info.root == path && paper.state == "success", "Wrong master or build failed")
            return paper
        }
        func confirm(_ step: String) {
            wait(step + " confirmation") { browser.attachedSheet != nil }
            browser.endSheet(browser.attachedSheet!, returnCode: .alertFirstButtonReturn)
            wait(step + " dismissal") { browser.attachedSheet == nil }
        }
        desk.importArchives([URL(fileURLWithPath: root + "/Overleaf.zip")], into: desk.libraryRoot)
        let imported = [main, supplement, optics]
        expect("batch import", imported, folders: rootFolders)
        check(browser.folder?.path == library && side("Library root").active && !side("All projects").active,
              "Import selects its physical destination even at the library root")
        check(desk.documents.isEmpty, "Import should not open papers")
        check(browser.sidebar.enclosingScrollView?.hasVerticalScroller == false, "Hide sidebar scroll indicator")
        check(side("Papers").projectDropURL?.path == target && side("Favorites").projectDropURL == nil &&
              side("Library root").projectDropURL?.path == library && side("All projects").projectDropURL == nil,
              "Only navigable directories accept project drops")
        check(side("Library root").menu?.item(withTitle: "Rename Folder…") == nil,
              "The library root has no organization folder rename action")
        desk.table.selectRowIndexes([0], byExtendingSelection: false)
        check(desk.selectedProject(nil) == nil, "Selecting a folder must not target the first manuscript")
        enter(library + "/2026")
        expect("year", [], folders: [target])
        enter(target)
        expect("papers", [], folders: [target + "/Archive"])
        enter(target + "/Archive")
        expect("empty leaf", [])
        browser.upButton.performClick(nil)
        expect("up from archive", [], folders: [target + "/Archive"])
        desk.goUpInLibrary()
        expect("up from papers", [], folders: [target])
        desk.goUpInLibrary()
        expect("back at root", imported, folders: rootFolders)
        check(browser.folder?.path == library && desk.documents.isEmpty, "Directory navigation leaves the editor closed")
        desk.goUpInLibrary()
        check(browser.folder?.path == library, "Up cannot escape the library")
        browser.titleSort.performClick(nil)
        expect("ascending titles", imported, folders: rootFolders)
        check(roots().first == optics && browser.ascending, "Sort titles ascending after the folders")
        browser.titleSort.performClick(nil)
        expect("descending titles", imported, folders: rootFolders)
        check(roots().last == optics && !browser.ascending, "Sort titles descending after the folders")
        browser.dateSort.performClick(nil)
        check(!browser.sortByTitle && !browser.ascending, "Return to newest first")
        browser.contentView?.layoutSubtreeIfNeeded()
        let row = projectRow(supplement)
        desk.table.selectRowIndexes([row], byExtendingSelection: false)
        check(desk.selectedProject(nil)?["root"] as? String == supplement, "Selection accounts for folder rows")
        let cells = (0..<desk.table.numberOfColumns).compactMap {
            desk.table.view(atColumn: $0, row: row, makeIfNecessary: true)
        }
        let star = cells.flatMap(views).compactMap { $0 as? NSButton }.first {
            $0.action == #selector(DeskApp.toggleFavorite(_:))
        }
        check(star != nil, "Favorite button")
        star?.performClick(nil)
        wait("star") { !desk.busy && indexed(supplement)?["favorite"] as? Bool == true }
        check(desk.documents.isEmpty, "Favorite button must not also open a paper")
        filter(.favorites)
        expect("favorite only", [supplement])

        func tag(_ path: String, _ name: String, all: Bool = false) {
            desk.assignGroup(item(path))
            wait("tag sheet") { browser.attachedSheet != nil }
            let sheet = browser.attachedSheet!
            let controls = views(sheet.contentView!)
            sheet.makeFirstResponder(nil)
            controls.compactMap { $0 as? NSComboBox }.first!.stringValue = name
            if all {
                controls.compactMap { $0 as? NSButton }.first { $0.title.hasPrefix("Apply to all") }!.state = .on
            }
            confirm("tag")
            wait("apply tag") { !desk.busy && indexed(path)?["group"] as? String == name }
        }
        tag(supplement, "Experiments", all: true)
        check(indexed(main)?["group"] as? String == "Experiments", "Tag all manuscripts in the project")
        filter(tag: "Experiments")
        expect("folder tag", [main, supplement])
        filter(tag: "Experiments", query: "supplement")
        expect("search within tag", [supplement])
        filter(tag: "")
        expect("untagged", [optics])
        tag(optics, "Calibration")
        filter()
        func order(_ names: [String]) -> [String] {
            sidebar().map(\.title).filter { names.contains($0) }
        }
        let folderOrder = ["Drafts", "2026", "Papers", "Archive"]
        let tagOrder = ["Experiments", "Calibration"]
        check(order(folderOrder) == ["2026", "Papers", "Archive", "Drafts"] && order(tagOrder) == Array(tagOrder.reversed()),
              "Fresh sidebar follows the directory hierarchy and tag names")
        check(!side("2026").reorderSidebarItem(side("Papers"), after: true) &&
              !side("Experiments").reorderSidebarItem(side("Drafts"), after: false) &&
              side("Experiments").projectDropURL == nil, "Reject cross-level and cross-type drops")
        check(side("Drafts").reorderSidebarItem(side("2026"), after: true), "Move a folder after its sibling")
        check(side("Calibration").reorderSidebarItem(side("Experiments"), after: false), "Move a tag before its peer")
        desk.reloadProjects()
        check(order(folderOrder) == folderOrder && order(tagOrder) == tagOrder,
              "Reload preserves sidebar orders and keeps descendants with their parent")
        check(browser.folderRows.map(\.lastPathComponent) == ["Drafts", "2026"], "Table uses the sidebar folder order")
        expect("reorder keeps project paths", imported, folders: rootFolders)
        let fullFrame = browser.frame
        var shortFrame = fullFrame
        shortFrame.size.height = browser.minSize.height
        browser.setFrame(shortFrame, display: true)
        browser.contentView!.layoutSubtreeIfNeeded()
        let scroll = browser.sidebar.enclosingScrollView!
        let clip = scroll.contentView
        check(scroll.documentView!.frame.height > clip.bounds.height, "Short library window must overflow the sidebar")
        func wheel(_ delta: Int32) {
            let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                             wheel1: delta, wheel2: 0, wheel3: 0)!
            // Deliver only to this test window. Never post a system event.
            let event = NSEvent(cgEvent: cg)!
            scroll.scrollWheel(with: event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            check(!scroll.hasVerticalScroller, "Sidebar scroll indicator stays hidden while scrolling")
        }
        let top = clip.bounds.minY
        wheel(-70)
        let down = clip.bounds.minY
        check(down > top, "A downward wheel event must scroll the sidebar")
        wheel(70)
        check(clip.bounds.minY < down, "An upward wheel event must scroll back")
        browser.setFrame(fullFrame, display: true)
        print("Directory navigation, folder offsets, table sorting, sidebar reordering and wheel scrolling passed.")
        filter(query: "Experiments")
        expect("search by tag", [main, supplement])
        for path in [supplement, main] {
            let paper = open(path)
            let name = (path as NSString).lastPathComponent
            check(paper.current == name, "Wrong source")
            let expected = "Transport " + (name as NSString).deletingPathExtension
            check(paper.ui.pdfText(page: 1)?.text.contains(expected) == true, "Wrong PDF")
        }
        check(desk.documents.count == 2 && desk.documents[main]?.info.session != desk.documents[supplement]?.info.session,
              "Independent manuscript sessions")
        let activeMain = desk.documents[main]!
        let activeSupplement = desk.documents[supplement]!
        let mainView = activeMain.ui.window!, supplementView = activeSupplement.ui.window!
        let originalOrder = [supplementView, mainView]
        func homeButton(_ editor: NSWindow) -> NSButton {
            let home = editor.titlebarAccessoryViewControllers.compactMap { $0.view as? NSButton }
                .first { $0.identifier?.rawValue == "libraryHome" }
            check(home != nil && home!.frame.width == 32, "Fixed Home button")
            return home!
        }
        func capture(_ window: NSWindow, _ name: String) throws {
            guard env["DESK_TAB_PREVIEW"] == "1" else { return }
            let content = window.contentView!.superview!
            content.layoutSubtreeIfNeeded()
            let bounds = NSRect(x:0,y:content.isFlipped ? 0 : content.bounds.height - 170,
                                width:content.bounds.width, height:170)
            let rep = content.bitmapImageRepForCachingDisplay(in: bounds)!
            content.cacheDisplay(in: bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath:"build/" + name + ".png"))
        }
        check(mainView.tabGroup?.windows == originalOrder && mainView.tabGroup?.selectedWindow === mainView,
              "Only manuscripts in the native tab group")
        check(mainView.frame == mainView.screen?.visibleFrame && !browser.isVisible, "Maximized editor")
        check(mainView.tabGroup?.isTabBarVisible == true && mainView.tab.title.contains("main.tex") &&
              supplementView.tab.title.contains("supplement.tex"), "Native tab labels")
        let home = homeButton(mainView)
        check(home.frame.width == homeButton(supplementView).frame.width, "Constant Home width")
        try capture(mainView,"workspace-editor")
        activeMain.ui.editor.setSelectedRange(NSRange(location: 3, length: 4))
        activeMain.ui.onAssistant?()
        let chat = activeMain.chat!
        chat.view.setDraft("Keep this note in the main paper.")
        _ = desk.applicationShouldHandleReopen(app, hasVisibleWindows: true)
        check(!browser.isVisible && mainView.tabGroup?.selectedWindow === mainView && chat.visible,
              "Dock activation must preserve the selected tab and chat")
        _ = desk.applicationShouldHandleReopen(app, hasVisibleWindows: false)
        check(!browser.isVisible && mainView.tabGroup?.selectedWindow === mainView,
              "Restoring a hidden document must not navigate Home")
        home.performClick(nil)
        wait("Home") { browser.isVisible && !browser.openPapers.isHidden }
        _ = desk.applicationShouldHandleReopen(app, hasVisibleWindows: true)
        browser.contentView!.layoutSubtreeIfNeeded()
        let tabs = browser.openPapers.tabs
        check(browser.isVisible && browser.paperRoots == [supplement, main] && tabs.count == 2 &&
              tabs[0].editor === supplementView && tabs[1].editor === mainView &&
              abs(tabs[0].frame.width - tabs[1].frame.width - 28) <= 1 && tabs[0].frame.height == 28 &&
              tabs[1].selected && tabs[1].title.title == mainView.tab.title, "Native tab order, matching selection and widths on Home")
        check(!browser.titlebarAccessoryViewControllers.contains { $0.view.identifier?.rawValue == "libraryHome" },
              "No redundant Home button")
        try capture(browser,"workspace-home")
        func rename(_ file: String, _ name: String, all: Bool = false) {
            desk.renameRecent(item(file))
            wait("manuscript title") { browser.attachedSheet != nil }
            let prompt = browser.attachedSheet!
            let form = views(prompt.contentView!)
            let field = form.compactMap { $0 as? NSTextField }.first { $0.isEditable }!
            let shared = form.compactMap { $0 as? NSButton }.first { $0.title.hasPrefix("Apply to all 2 manuscripts") }!
            check(shared.state == .off, "Changing all titles is always opt-in")
            prompt.makeFirstResponder(nil)
            field.stringValue = name
            if all { shared.state = .on }
            browser.endSheet(prompt, returnCode: name.isEmpty ? .alertThirdButtonReturn : .alertFirstButtonReturn)
            wait("renamed manuscript") {
                !desk.busy && indexed(file)?["name"] as? String == (name.isEmpty ? "Transport" : name)
                && indexed(file)?["hasDisplayName"] as? Bool == !name.isEmpty
            }
        }
        rename(main, "Transport")
        check(mainView.tab.title == "Transport" && supplementView.tab.title.contains("supplement.tex"),
              "Even a custom title matching the folder shows alone")
        rename(supplement, "Shared draft", all: true)
        check(mainView.tab.title == "Shared draft" && supplementView.tab.title == "Shared draft", "Rename together")
        rename(main, "", all: true)
        check(mainView.tab.title.contains("main.tex") && supplementView.tab.title.contains("supplement.tex"), "Reset titles")
        rename(supplement, "Supplementary notes")
        rename(main, "Transport study")
        check(mainView.title == "Transport study" && mainView.tab.title == mainView.title &&
              supplementView.tab.title == "Supplementary notes" && mainView.tab.toolTip == main &&
              browser.openPapers.tabs.map { $0.title.title } == ["Supplementary notes", "Transport study"] &&
              activeMain.info.name == mainView.title && activeSupplement.info.name == supplementView.title,
              "Independent titles on Home, native tabs and open manuscripts")
        print("Single-title, batch rename, reset and live identity updates passed.")
        func captureLibrary(_ name: String) throws {
            guard env["DESK_LIBRARY_PREVIEW"] == "1" else { return }
            browser.makeFirstResponder(nil)
            let content = browser.contentView!
            content.layoutSubtreeIfNeeded()
            browser.displayIfNeeded()
            let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)!
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/" + name + ".png"))
        }
        if env["DESK_LIBRARY_PREVIEW"] == "1" {
            filter()
            try captureLibrary("library-folders")
            filter(query: main)
        }
        func choosePaper(_ index: Int) {
            browser.openPapers.tabs[index].title.performClick(nil)
            check(!browser.isVisible, "Hide library on paper selection")
            check(mainView.tabGroup?.selectedWindow === originalOrder[index], "Selected the right tab")
        }
        choosePaper(0)
        wait("Home to supplement") { !browser.isVisible && mainView.tabGroup?.selectedWindow === supplementView }
        homeButton(supplementView).performClick(nil)
        wait("Return home") { browser.isVisible }
        choosePaper(1)
        wait("Back to first editor") { !browser.isVisible && mainView.tabGroup?.selectedWindow === mainView }
        check(activeMain.chat === chat && chat.visible &&
            views(chat.view).compactMap { $0 as? NSTextView }.contains { $0.string == "Keep this note in the main paper." },
              "Chat draft survives Home and a second editor")
        activeMain.ui.onAssistant?()
        desk.newWindowForTab(nil)
        wait("plus opens Home") { browser.isVisible }
        browser.openPapers.plus.performClick(nil)
        check(browser.search.stringValue == main, "Preserve Home search")
        check(mainView.tabGroup?.windows == originalOrder && desk.documents.count == 2, "No extra Home tab")
        desk.openRow(0)
        wait("reopen existing tab") { !desk.busy && mainView.tabGroup?.selectedWindow === mainView }
        check(activeMain.ui.editor.selectedRange() == NSRange(location: 3, length: 4), "Preserve selection across tabs")
        check(desk.documents[main] === activeMain && mainView.tabGroup?.windows == originalOrder,
              "A repeated click must reuse the editor and preserve tab order")
        desk.showProjects()
        wait("Home before moving") { browser.isVisible }
        print("Native manuscript tabs, fixed Home button, open papers, preserved selection and draft passed.")
        let stable = desk.documents[main]!.info.stableId
        check(stable != nil, "Missing stable identity")
        desk.documents[main]!.ui.onMCP?(true)
        filter()
        expect("before drag", imported, folders: rootFolders)
        func dragToken(_ path: String) -> String {
            let item = desk.tableView(desk.table, pasteboardWriterForRow: projectRow(path)) as? NSPasteboardItem
            let token = item?.string(forType: DeskApp.projectDragType)
            check(token.flatMap(UUID.init(uuidString:)) != nil && item?.types == [DeskApp.projectDragType],
                  "Dragging publishes only an opaque token")
            return token!
        }
        let destination = side("Papers").projectDropURL!
        let canceled = dragToken(supplement)
        check(desk.projectForDrop(canceled, into: destination)?["root"] as? String == supplement,
              "Dragging the supplement uses its own project row")
        check(desk.projectForDrop("invalid", into: destination) == nil &&
              desk.projectForDrop(canceled, into: desk.libraryRoot) == nil &&
              desk.projectForDrop(canceled, into: URL(fileURLWithPath: library + "/Optics")) == nil &&
              desk.projectForDrop(canceled, into: URL(fileURLWithPath: nextLibrary)) == nil,
              "Reject invalid tokens, no-op moves, other manuscripts and non-library destinations")
        let folderRow = browser.folderRows.firstIndex { $0.lastPathComponent == "Drafts" }!
        let rect = desk.table.rect(ofRow: folderRow)
        let point = desk.table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let drag = LibraryDrag(desk.table, canceled, at: point)
        let outside = LibraryDrag(browser.sidebar, canceled, at: point)
        check(desk.tableView(desk.table, validateDrop: outside, proposedRow: folderRow, proposedDropOperation: .on).isEmpty,
              "Reject pasteboard token from a different source")
        check(desk.tableView(desk.table, validateDrop: drag, proposedRow: folderRow, proposedDropOperation: .on) == .move,
              "Accept project over folder in main table")
        check(desk.tableView(desk.table, acceptDrop: drag, row: folderRow, dropOperation: .on), "Review dropped supplement")
        wait("drop confirmation") { browser.attachedSheet != nil }
        let review = views(browser.attachedSheet!.contentView!).compactMap { ($0 as? NSTextField)?.stringValue }
        let previewTarget = library + "/Drafts/Transport"
        check(review.contains("Move Project?") && review.contains { $0.contains(previewTarget) }, "Review destination before moving")
        browser.endSheet(browser.attachedSheet!, returnCode: .alertSecondButtonReturn)
        wait("cancel drop") { browser.attachedSheet == nil && !desk.busy }
        check(desk.documents.count == 2 && fm.fileExists(atPath: supplement) && !fm.fileExists(atPath: previewTarget),
              "Cancel drop keeps the whole project open and in place")
        let token = dragToken(main)
        let move = LibraryDrag(desk.table, token, at: point)
        let sidebarFolder = side("Papers")
        check(sidebarFolder.draggingEntered(move) == .move && sidebarFolder.performDragOperation(move),
              "Review dropped main file on sidebar folder")
        confirm("drop")
        wait("move") { !desk.busy && indexed(movedMain) != nil && indexed(movedSupplement) != nil }
        check(desk.documents.isEmpty && indexed(main) == nil && indexed(supplement) == nil,
              "Confirmed drop moves both files and closes both windows")
        check(desk.projectForDrop(token, into: desk.libraryRoot) == nil, "Reject stale drag after relocation")
        let note = DeskApp.locationNote(indexed(movedMain)!)
        check(note.contains(main) && note.contains(movedMain) && note.contains(stable!), "AI note")
        side("All projects").performClick(nil)
        expect("flat All projects includes nested manuscripts", [optics, movedMain, movedSupplement])
        check(browser.folder == nil && side("All projects").active && !side("Library root").active &&
              browser.titleLabel.stringValue == "All projects", "Flat and folder views have distinct selection")
        try captureLibrary("library-all")
        let toRoot = LibraryDrag(desk.table, dragToken(movedMain), at: point)
        let rootButton = side("Library root")
        check(side("All projects").draggingEntered(toRoot).isEmpty && rootButton.draggingEntered(toRoot) == .move,
              "Nested projects can move to the physical root, not to the flat view")
        rootButton.draggingExited(toRoot)
        browser.dragProject = nil
        rootButton.performClick(nil)
        expect("project no longer at root", [optics], folders: rootFolders)
        enter(library + "/2026")
        expect("parent directory hides deep projects", [], folders: [target])
        filter(folder: library + "/2026", query: "Transport")
        expect("recursive folder search", [movedMain, movedSupplement])
        filter(folder: library + "/2026")
        enter(target)
        expect("folder filter", [movedMain, movedSupplement], folders: [target + "/Archive"])
        filter(.favorites)
        expect("moved favorite", [movedSupplement])
        let reopened = open(movedMain)
        check(reopened.ui.mcpEnabled && reopened.info.previousRoots == [main] && reopened.info.stableId == stable,
              "Moved project and grant")
        check(reopened.ui.window?.tab.title == "Transport study", "Custom title survives moving and reopening")
        let newFile = moved + "/new.tex"
        try "New text".write(toFile: newFile, atomically: true, encoding: .utf8)
        reopened.openProjectSource(newFile)
        check(reopened.current == "new.tex", "Manual chapter selection")

        // Open an actual external manuscript without adding it to the library.
        requested = external
        desk.openPath(external)
        wait("external open") { !desk.busy && desk.documents[external]?.building == false }
        requested = ""
        let outsideWindow = desk.documents[external]!
        check(outsideWindow.state == "success", "External build")
        check(outsideWindow.ui.libraryActionTitle == "Add to Library…", "External tab library button")
        outsideWindow.ui.showInLibrary(nil)
        wait("editor library picker") { browser.attachedSheet?.title == "Library Folders" }
        browser.endSheet(browser.attachedSheet!, returnCode: .cancel)
        wait("picker cancellation") { browser.attachedSheet == nil }
        check(fm.fileExists(atPath: external) && desk.documents[external] === outsideWindow, "Cancel leaves original open")
        browser.makeKeyAndOrderFront(nil)
        filter()
        expect("external excluded", [optics], folders: rootFolders)
        let (recent, _) = recentExternal()
        browser.endSheet(recent, returnCode: .cancel)
        wait("recent dismissal") { browser.attachedSheet == nil }
        print("Import, tags, favorites, external Recent, independent masters, moves and MCP grants passed.")

        let opticsWindow = open(optics)
        let opticsID = opticsWindow.info.stableId
        opticsWindow.ui.onMCP?(true)
        check(opticsWindow.ui.mcpEnabled, "Grant for the disposable optics fixture")
        browser.makeKeyAndOrderFront(nil)
        filter()
        desk.trashProject(item(optics))
        confirm("trash")
        wait("trash index") { !desk.busy && desk.recents.contains { $0["trashed"] as? Bool == true } }
        filter()
        expect("trash hidden", [], folders: rootFolders)
        filter(.trash)
        wait("trash section") { roots().count == 1 && roots()[0].hasPrefix(library + "/.Trash/") }
        let trashRoot = roots()[0]
        expect("trash only", [trashRoot])
        check(desk.projectDragItem(forRow: 0) == nil, "Trash rows cannot be dragged out to bypass restore")
        check(!fm.fileExists(atPath: optics) && fm.fileExists(atPath: trashRoot) && desk.documents[optics] == nil,
              "Physical trash move and close")

        let whole = try ProjectRootMove(source: desk.libraryRoot, selection: URL(fileURLWithPath: nextLibrary))
        desk.moveLibrary(whole, from: desk.libraryRoot)
        let shiftedTrash = nextLibrary + trashRoot.dropFirst(library.count)
        wait("library root migration") {
            !desk.busy && desk.libraryRoot.path == nextLibrary && indexed(finalMain) != nil && indexed(shiftedTrash) != nil
        }
        check(desk.documents[movedMain] == nil && desk.documents[external] === outsideWindow,
              "Only managed windows should close")
        let after = try Data(contentsOf: URL(fileURLWithPath: external))
        check(externalData == after && !fm.fileExists(atPath: library), "External source unchanged and old library gone")
        filter(.trash)
        expect("relocated trash", [shiftedTrash])
        check(indexed(shiftedTrash)?["trashOrigin"] as? String == nextLibrary + "/Optics", "Rebased restore folder")
        desk.restoreProject(item(shiftedTrash))
        confirm("restore")
        wait("restore index") { !desk.busy && indexed(restoredOptics) != nil && !fm.fileExists(atPath: shiftedTrash) }
        filter()
        expect("restored library", [restoredOptics], folders: nextFolders)
        filter(tag: "Experiments")
        expect("retained tag", [finalMain, finalSupplement])
        filter(.favorites)
        expect("retained favorite", [finalSupplement])
        let restored = open(restoredOptics)
        check(restored.info.stableId == opticsID && !restored.ui.mcpEnabled, "Restore must keep MCP disabled")
        let final = open(finalMain)
        check(final.info.previousRoots == [main, movedMain] && final.info.stableId == stable && final.ui.mcpEnabled,
              "Identity, location history and MCP after whole-library move")
        print("Trash, whole-library migration, restore, external isolation, stable identity and reopening passed.")

        browser.makeKeyAndOrderFront(nil)
        filter()
        expect("external still separate", [restoredOptics], folders: nextFolders)
        let added = nextLibrary + "/External/main.tex"
        let (recentSheet, recentList) = recentExternal()
        let menu = recentList.menu(for: event(.rightMouseDown, in: recentList))
        guard let add = menu?.item(withTitle: "Add to Library"), let action = add.action else {
            check(false, "Missing Add to Library in Recent menu")
            return
        }
        check(app.sendAction(action, to: add.target, from: add), "Recent menu action")
        wait("Add to Library sheet") { browser.attachedSheet != nil && browser.attachedSheet !== recentSheet }
        let confirmation = views(browser.attachedSheet!.contentView!).compactMap { ($0 as? NSTextField)?.stringValue }
        check(confirmation.contains("Add to Library?") && confirmation.contains { $0.contains(nextLibrary + "/External") },
              "The move must be confirmed against the new library")
        let edited = String(decoding: externalData, as: UTF8.self) + "% Pending edit\n"
        outsideWindow.ui.editor.string = edited
        check(outsideWindow.dirty && !fm.fileExists(atPath: added), "Nothing moves before confirmation")
        confirm("Add to Library")
        expect("external moved into library", [restoredOptics, added], folders: nextFolders)
        check(browser.folder?.path == nextLibrary && browser.revealRoot == added,
              "Reveal at the library root selects the physical parent")
        let saved = try String(contentsOfFile: added, encoding: .utf8)
        check(saved == edited && desk.documents[external] == nil && !fm.fileExists(atPath: root + "/External"),
              "Save and close the open external manuscript, and move the whole folder")
        check(!fm.fileExists(atPath: library) && indexed(external) == nil
            && indexed(added)?["stableId"] as? String == outsideWindow.info.stableId,
              "No stale library or duplicate external path")
        var recentRoots: [String]?
        desk.call(["recents"]) { result in recentRoots = (result as? [Payload])?.compactMap { $0["root"] as? String } }
        wait("updated Recent paths") { recentRoots != nil }
        check(recentRoots!.filter { $0 == added }.count == 1 && !recentRoots!.contains(external)
            && !recentRoots!.contains { $0.hasPrefix(library + "/") }, "Stale or duplicate Recent records")
        print("Single-click opening and Recent → Add to Library with an unsaved manuscript passed.")
        check(final.ui.libraryActionTitle == "Reveal in Library", "Library tab library button")
        final.ui.window?.makeKeyAndOrderFront(nil)
        filter(.favorites)
        final.ui.showInLibrary(nil)
        wait("Reveal in Library highlights the main file") {
            browser.isVisible && browser.revealRoot == finalMain && browser.folder?.path == finalTarget &&
                roots().contains(finalMain) && desk.table.selectedRow == projectRow(finalMain)
        }
        expect("reveal navigates to the project parent", [finalMain, finalSupplement], folders: [finalTarget + "/Archive"])
        let finalFolder = (finalMain as NSString).deletingLastPathComponent
        let copiedFolder = nextLibrary + "/Copy with edits"
        let copiedMain = copiedFolder + "/main.tex", copiedSupplement = copiedFolder + "/supplement.tex"
        let beforeCopy = final.ui.editor.string + "\n% Latest edit in open tab\n"
        desk.copyProject(item(finalMain))
        wait("copy destination") { browser.attachedSheet?.title == "Library Folders" }
        let folderPicker = browser.attachedSheet!
        let use = views(folderPicker.contentView!).compactMap { $0 as? NSButton }.first { $0.title == "Use This Folder" }!
        use.performClick(nil)
        wait("copy name") { browser.attachedSheet != nil && browser.attachedSheet !== folderPicker }
        let copyDialog = browser.attachedSheet!
        let copyName = views(copyDialog.contentView!).compactMap { $0 as? NSTextField }.first { $0.isEditable }!
        copyDialog.makeFirstResponder(nil)
        copyName.stringValue = "Copy with edits"
        final.ui.editor.string = beforeCopy
        confirm("copy")
        wait("independent copy") { !desk.busy && indexed(copiedMain) != nil && indexed(copiedSupplement) != nil }
        let copiedText = try String(contentsOfFile: copiedMain, encoding: .utf8)
        check(copiedText == beforeCopy && desk.documents[finalMain] === final && final.ui.mcpEnabled, "Save originals and keep sharing")
        check(indexed(copiedMain)?["stableId"] as? String != stable && indexed(copiedMain)?["opened"] as? String == "",
              "Copy has independent identity")
        check(fm.fileExists(atPath: copiedFolder + "/new.tex") && fm.fileExists(atPath: finalFolder + "/new.tex"), "Whole folder copied")
        let beforeRename = indexed(copiedMain)?["stableId"] as? String
        desk.renameProjectFolder(item(copiedMain))
        wait("folder rename") { browser.attachedSheet != nil }
        let renameDialog = browser.attachedSheet!
        let renameName = views(renameDialog.contentView!).compactMap { $0 as? NSTextField }.first { $0.isEditable }!
        renameDialog.makeFirstResponder(nil)
        renameName.stringValue = "Physical name"
        confirm("rename")
        let renamedMain = nextLibrary + "/Physical name/main.tex"
        wait("renamed project") { !desk.busy && indexed(renamedMain) != nil && indexed(copiedMain) == nil }
        check(indexed(renamedMain)?["stableId"] as? String == beforeRename &&
            fm.fileExists(atPath: finalMain) && !fm.fileExists(atPath: copiedMain), "Renamed folder keeps ID and original")
        print("Editor library actions, physical folder rename and independent project copy passed.")
        desk.showProjects()
        wait("Close controls on Home") { browser.openPapers.tabs.count == 2 }
        let uncommitted = restored.ui.editor.string + "\n% last change before closing on Home\n"
        restored.ui.editor.string = uncommitted
        let background = browser.openPapers.tabs.first { $0.editor === restored.ui.window }!
        background.close.performClick(nil)
        wait("Close background paper from Home") {
            desk.documents[restoredOptics] == nil && browser.isVisible && browser.openPapers.tabs.count == 1
        }
        let savedOptics = try String(contentsOfFile: restoredOptics, encoding: .utf8)
        check(savedOptics == uncommitted && desk.documents[finalMain] === final, "Save and close only the intended paper")
        check(homeButton(final.ui.window!).frame.width == 32, "Home stays small on last document")
        check(final.ui.window?.tabGroup?.isTabBarVisible == true, "Native tab remains visible after closing its neighbor")
        try capture(browser,"workspace-last-home")
        let last = browser.openPapers.tabs[0]
        let approve = final.ui.shouldClose
        final.ui.shouldClose = { false }
        browser.performClose(NSMenuItem())
        check(!final.closed && desk.documents.count == 1 && browser.isVisible, "Respect canceled close from Home")
        final.ui.shouldClose = approve
        last.close.performClick(nil)
        wait("Close last tab from Home") {
            desk.documents.isEmpty && browser.isVisible && browser.openPapers.isHidden && browser.papersHeight.constant == 0
        }
        let single = open(finalMain)
        check(single.ui.window?.tabGroup?.isTabBarVisible == true && single.ui.window?.tab.title == "Transport study",
              "A single editor still has its native tab with only the custom title")
        try capture(single.ui.window!, "workspace-last-editor")
        single.ui.window?.performClose(nil)
        wait("Last close returns to library") { desk.documents.isEmpty && browser.isVisible && browser.openPapers.isHidden }
        let supplementID = indexed(finalSupplement)?["stableId"] as? String
        guard let command = side("Papers").menu?.item(withTitle: "Rename Folder…"), let action = command.action,
              (command.representedObject as? URL)?.path == finalTarget else {
            check(false, "Missing sidebar rename action for the selected organization folder")
            return
        }
        check(app.sendAction(action, to: command.target, from: command), "Sidebar rename action")
        wait("organization folder rename") { browser.attachedSheet != nil }
        let prompt = browser.attachedSheet!
        let field = views(prompt.contentView!).compactMap { $0 as? NSTextField }.first { $0.isEditable }
        check(field?.stringValue == "Papers", "Rename starts from the folder name")
        prompt.makeFirstResponder(nil)
        field?.stringValue = "Manuscripts"
        confirm("rename organization folder")
        wait("folder and nested project paths updated") {
            !desk.busy && browser.folder?.path == renamedTarget && indexed(renamedTransport) != nil &&
                indexed(renamedNotes) != nil && indexed(finalMain) == nil && indexed(finalSupplement) == nil
        }
        expect("renamed organization folder", [renamedTransport, renamedNotes], folders: [renamedTarget + "/Archive"])
        check(!fm.fileExists(atPath: finalTarget) && fm.fileExists(atPath: renamedTarget + "/Transport/new.tex") &&
              side("Manuscripts").active && side("Manuscripts").projectDropURL?.path == renamedTarget,
              "Rename moves the complete folder and selects its new location")
        check(indexed(renamedTransport)?["stableId"] as? String == stable && supplementID != nil &&
              indexed(renamedNotes)?["stableId"] as? String == supplementID &&
              indexed(renamedTransport)?["name"] as? String == "Transport study" &&
              indexed(renamedNotes)?["name"] as? String == "Supplementary notes" &&
              indexed(renamedNotes)?["favorite"] as? Bool == true && indexed(renamedNotes)?["group"] as? String == "Experiments",
              "Folder rename keeps manuscript identities, display names, favorites and tags")
        let renamedPaper = open(renamedTransport)
        check(renamedPaper.ui.mcpEnabled && renamedPaper.info.previousRoots?.last == finalMain,
              "MCP grant and previous location follow the renamed folder")
        renamedPaper.ui.window?.performClose(nil)
        wait("close renamed paper") { desk.documents.isEmpty && browser.isVisible }
        print("Sidebar folder rename, descendant paths, titles and MCP continuity passed.")
        browser.orderOut(nil)
        _ = desk.applicationShouldHandleReopen(app, hasVisibleWindows: false)
        check(browser.isVisible && desk.documents.isEmpty, "Dock opens library only when all documents are closed")
        print("Dock activation, closing from Home, cancel, autosave and last tab passed.")
        desk.quitting = true
        for paper in Array(desk.documents.values) { paper.ui.window?.close() }
        browser.close()
        var indexedAll = false
        desk.libraryIndexing.notify(queue: .main) { indexedAll = true }
        wait("index cleanup") { indexedAll }
        var drained = false
        if DeskHistory.finishPending({ drained = true }) { wait("history") { drained } }
    }
}
