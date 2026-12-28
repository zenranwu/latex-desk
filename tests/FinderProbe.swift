import Cocoa

@main enum FinderProbe {
    static func require(_ condition: Bool, _ message: String) {
        if !condition {
            fputs("Show in Finder probe: \(message)\n", stderr)
            exit(1)
        }
    }

    static func waitFor(_ ready: () -> Bool) {
        let deadline = Date().addingTimeInterval(30)
        while !ready() {
            require(Date() < deadline, "Timed out")
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
        }
    }

    static func button(_ id: String, in view: NSView) -> NSButton? {
        if view.identifier?.rawValue == id { return view as? NSButton }
        for child in view.subviews {
            if let match = button(id, in: child) { return match }
        }
        return nil
    }

    static func main() throws {
        let env = ProcessInfo.processInfo.environment
        let scratch = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().path
        require(
            scratch.hasPrefix("/private/tmp/latex-desk-finder.") && env["HOME"] == scratch
                && env["LATEX_DESK_HOME"] == scratch + "/desk", "Run tests/finder.sh")
        let fm = FileManager.default
        let folder = scratch + "/Example article"
        let root = folder + "/article.tex"
        let chapter = "sections/results/long-chapter-name.tex"
        let pdf = folder + "/article.pdf"
        try fm.createDirectory(atPath: folder + "/sections/results", withIntermediateDirectories: true)
        let text = "\\documentclass{article}\n\\begin{document}\n\\input{\(chapter)}\n\\end{document}\n"
        try text.write(toFile: root, atomically: true, encoding: .utf8)
        try "Results.\n".write(toFile: folder + "/" + chapter, atomically: true, encoding: .utf8)

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let desk = DeskApp()
        desk.createMenu()
        func call(_ args: [String]) -> Payload {
            var result: Payload?
            desk.call(args) { result = $0 as? Payload }
            waitFor { result != nil }
            return result!
        }
        let key = call(["inspect", root])["configurationKey"] as! String
        let payload = call(["native-open", root, root, "isolated", desk.resources, "approved", key])
        let paper = try Manuscript(app: desk, payload: payload)
        desk.documents[root] = paper
        paper.start()
        let ui = paper.ui
        require(ui.onShowInFinder != nil, "Missing manuscript callback")
        // All clicks below are intercepted in this window. Never invoke Finder or send system keystrokes.
        var calls: [WritingLocation] = []
        ui.onShowInFinder = { calls.append($0) }
        waitFor { !paper.building }
        require(paper.state == "success", "Failed to build fixture")
        require(try paper.finderURL(.source).path == root, "Main file")
        require(try paper.finderURL(.project).path == folder, "Project directory")
        require(try paper.finderURL(.data).path == scratch + "/desk/projects/" + paper.info.id, "Data directory")
        require(try paper.finderURL(.pdf).path == pdf, "Expected final PDF next to manuscript")
        paper.selectFile(chapter)
        let source = folder + "/" + chapter
        require(try paper.finderURL(.source).path == source, "Nested source")
        require(try paper.finderURL(.pdf).path == pdf, "Chapter must still reveal master PDF")

        let window = ui.window!
        let content = window.contentView!
        window.setContentSize(window.contentMinSize)
        content.layoutSubtreeIfNeeded()
        let fileMenu = app.mainMenu?.items.compactMap(\.submenu).first { $0.title == "File" }
        for (location, id, path, shifted) in [
            (WritingLocation.source, "showSourceInFinder", source, false),
            (.pdf, "showPDFInFinder", pdf, true),
        ] {
            guard let control = button(id, in: content) else {
                require(false, "Missing \(id)")
                return
            }
            require(
                control.isEnabled && !control.isHiddenOrHasHiddenAncestor && control.visibleRect.width >= 16
                    && control.visibleRect.height >= 16, "\(id) clipped at minimum width")
            require(control.toolTip?.contains(path) == true, "Wrong \(id) tooltip")
            calls.removeAll()
            control.performClick(nil)
            require(calls == [location], "Wrong \(id) callback")
            let item = fileMenu?.items.first { $0.action == control.action }
            var flags = item?.keyEquivalentModifierMask ?? []
            if item?.keyEquivalent == "R" { flags.insert(.shift) }
            require(
                item?.keyEquivalent.lowercased() == "r" && flags == (shifted ? [.command, .shift] : [.command]),
                "Missing File menu shortcut for \(id)")
        }

        try fm.moveItem(atPath: pdf, toPath: pdf + ".moved")
        require(fm.fileExists(atPath: folder + "/output/article.pdf"), "Missing preview fixture")
        require((try? paper.finderURL(.pdf)) == nil, "Missing final PDF must not fall back to cached preview")
        desk.quitting = true
        window.close()
        var drained = false
        if DeskHistory.finishPending({ drained = true }) { waitFor { drained } }
        print("Finder paths, nested source, missing PDF, minimum width, button callbacks and shortcuts passed.")
    }
}
