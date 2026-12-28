import Cocoa

// Lightweight test host. Never instantiates the user's real launcher or reads recents.
final class DeskApp {
    let resources = FileManager.default.currentDirectoryPath + "/LaTeX Desk.app/Contents/Resources"
    let code: String? = "/Applications/Visual Studio Code.app"
    var documents = [String: Manuscript]()
    let quitting = true
    func failure(_ message: String) { fatalError(message) }
    func showProjects() {}
}

@main enum Probe {
    static func awaitEvent(timeout: TimeInterval = 25, _ ready: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !ready() {
            precondition(Date() < deadline, "Test timed out")
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
        }
    }

    static func main() throws {
        let folder = "/private/tmp/latex-desk-probe-" + UUID().uuidString
        let manager = FileManager.default
        try manager.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(atPath: folder) }
        setenv("HOME", folder, 1)
        setenv("CFFIXED_USER_HOME", folder, 1)
        setenv("LATEX_DESK_HOME", folder + "/.state", 1)
        NSApplication.shared.setActivationPolicy(.prohibited)
        // A save prompt on a healthy file switch or an autosave error must not hang the probe.
        let modalGuard = Timer(timeInterval: 0.1, repeats: true) { _ in
            precondition(NSApp.modalWindow == nil, "Unexpected modal dialog")
        }
        RunLoop.main.add(modalGuard, forMode: .modalPanel)
        defer { modalGuard.invalidate() }
        let app = DeskApp()
        let root = folder + "/main.tex"
        let chapter = folder + "/chapter.tex"
        let text = "\\documentclass{article}\n\\begin{document}\nFirst draft.\n\\input{chapter}\n\\end{document}\n"
        try text.write(toFile: root, atomically: true, encoding: .utf8)
        try "Chapter.\n".write(toFile: chapter, atomically: true, encoding: .utf8)
        func call(_ args: [String]) -> Payload {
            var result: Payload?
            app.call(args) { result = $0 as? Payload }
            awaitEvent { result != nil }
            return result!
        }
        let fingerprint = call(["inspect", root])["configurationKey"] as! String
        let payload = call(["native-open", root, root, "isolated", app.resources, "approved", fingerprint])
        let paper = try Manuscript(app: app, payload: payload)
        app.documents[root] = paper
        paper.start()
        awaitEvent { !paper.building }
        precondition(paper.state == "success" && !paper.ui.mcpEnabled)
        paper.ui.onMCP?(true)
        let id = paper.documentId
        precondition(!id.isEmpty && manager.fileExists(atPath: paper.info.access.path))
        let source = paper.ui.editor
        // Keep this one edit unsaved for the entire multi-process MCP refusal check,
        // even on machines where starting the three clients takes over a second.
        let onChange = paper.ui.onChange
        paper.ui.onChange = { paper.update() }
        source.insertText("personal ", replacementRange: (text as NSString).range(of: "First "))
        paper.ui.onChange = onChange
        precondition(paper.dirty && paper.state == "unsaved")
        func rpc(_ name: String, _ args: Payload = [:]) throws -> Payload {
            let client = try app.runtime("mcp.cjs", [])
            let input = Pipe()
            let output = Pipe()
            client.standardInput = input
            client.standardOutput = output
            try client.run()
            let params: Payload = ["name": name, "arguments": args]
            let message: Payload = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": params]
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(10)
            try input.fileHandleForWriting.write(contentsOf: data)
            try input.fileHandleForWriting.close()
            awaitEvent { !client.isRunning }
            let response =
                try JSONSerialization.jsonObject(with: output.fileHandleForReading.readDataToEndOfFile())
                as! Payload
            return response["result"] as! Payload
        }
        let doc: Payload = ["documentId": id]
        let live = try rpc("read_source", doc)["structuredContent"] as! Payload
        precondition(live["text"] as? String == source.string && live["unsaved"] as? Bool == true)
        let edit: Payload = [
            "documentId": id, "revision": live["revision"]!, "path": "main.tex",
            "edits": [["oldText": "draft", "newText": "revision"]],
        ]
        let blocked = try rpc("edit_source", edit)
        let build = try rpc("build_pdf", doc)
        let original = try String(contentsOfFile: root, encoding: .utf8)
        precondition(blocked["isError"] as? Bool == true && build["isError"] as? Bool == true && original == text)
        paper.ui.onSave?()
        awaitEvent { !paper.building }
        precondition(!paper.dirty && paper.state == "success")
        let result = try rpc("edit_source", edit)
        precondition(result["isError"] == nil && source.string.contains("personal revision"))
        awaitEvent { !paper.building }
        let final = URL(fileURLWithPath: paper.info.final)
        let revisionPDF = try Data(contentsOf: final)
        precondition(paper.ui.pdfText(page: 1)?.text.contains("personal revision") == true)
        source.undoManager?.undo()
        precondition(source.string.contains("personal draft") && paper.dirty)
        paper.ui.onMCP?(false)
        let revoked = try rpc("read_source", doc)
        precondition(revoked["isError"] as? Bool == true && !manager.fileExists(atPath: paper.info.access.path))

        func disk(_ file: String) -> String { try! String(contentsOfFile: file, encoding: .utf8) }
        func replace(_ old: String, _ new: String) {
            let range = (source.string as NSString).range(of: old)
            precondition(range.location != NSNotFound)
            source.insertText(new, replacementRange: range)
        }
        func checkAutosave(_ unchangedPDF: Data) throws {
            awaitEvent(timeout: 3) { !paper.dirty }
            precondition(disk(root) == source.string && paper.state == "outdated")
            let actual = try Data(contentsOf: final)
            precondition(actual == unchangedPDF && !paper.building && !paper.pending)
        }
        func saveAndBuild(_ expected: String) {
            paper.ui.onSave?()
            precondition(!paper.dirty && paper.building, "⌘S must start a build immediately")
            awaitEvent { !paper.building }
            precondition(paper.state == "success" && paper.ui.pdfText(page: 1)?.text.contains(expected) == true)
        }

        // Undo is a user edit. It should save the previous text without refreshing the PDF.
        try checkAutosave(revisionPDF)
        saveAndBuild("personal draft")
        let draftPDF = try Data(contentsOf: final)
        let draft = disk(root)
        // Longer in total than the debounce interval, but with no one-second pause.
        replace("personal", "intermediate")
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        replace("intermediate", "updated")
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        precondition(paper.dirty && disk(root) == draft, "Saved an intermediate edit")
        try checkAutosave(draftPDF)
        precondition(paper.ui.pdfText(page: 1)?.text.contains("personal draft") == true)
        saveAndBuild("updated draft")

        // Simulate an input method holding an uncommitted candidate beyond the first timer.
        let beforeComposition = disk(root)
        let beforeCompositionPDF = try Data(contentsOf: final)
        let automatic = NSRange(location: NSNotFound, length: 0)
        source.setSelectedRange(NSRange(location: source.string.utf16.count, length: 0))
        source.insertText("% ", replacementRange: automatic)
        source.setMarkedText("jieguo", selectedRange: NSRange(location: 6, length: 0), replacementRange: automatic)
        RunLoop.main.run(until: Date().addingTimeInterval(1.25))
        precondition(source.hasMarkedText() && paper.dirty && disk(root) == beforeComposition)
        source.insertText("结果", replacementRange: automatic)
        precondition(!source.hasMarkedText() && source.string == beforeComposition + "% 结果")
        try checkAutosave(beforeCompositionPDF)

        // Switching twice within the delay must flush both files to their own paths.
        replace("updated", "switched")
        let switched = source.string
        paper.ui.onFile?("chapter.tex")
        precondition(paper.current == "chapter.tex" && disk(root) == switched)
        replace("Chapter", "Edited chapter")
        paper.ui.onFile?("main.tex")
        precondition(paper.current == "main.tex" && source.string == switched)
        precondition(disk(chapter) == "Edited chapter.\n" && !paper.dirty && paper.state == "outdated")

        // Another application publishes a different version while the user is typing.
        replace("switched", "local")
        let local = source.string
        let external = switched.replacingOccurrences(of: "switched", with: "external")
        try external.write(toFile: root, atomically: true, encoding: .utf8)
        RunLoop.main.run(until: Date().addingTimeInterval(1.6))
        precondition(disk(root) == external && source.string == local && paper.dirty)
        precondition(NSApp.modalWindow == nil && paper.ui.window?.attachedSheet == nil && !paper.building)
        paper.ui.window?.close()
        var drained = false
        if DeskHistory.finishPending({ drained = true }) { awaitEvent { drained } }
        print("MCP refusal, undo, revocation, autosave, IME, manual build, switching and conflict checks passed.")
    }
}
