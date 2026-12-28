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
    static func awaitEvent(_ ready: () -> Bool) {
        let deadline = Date().addingTimeInterval(25)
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
        setenv("LATEX_DESK_HOME", folder + "/.state", 1)
        _ = NSApplication.shared
        let app = DeskApp()
        let root = folder + "/main.tex"
        let text = "\\documentclass{article}\n\\begin{document}\nFirst draft.\n\\end{document}\n"
        try text.write(toFile: root, atomically: true, encoding: .utf8)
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
        source.insertText("personal ", replacementRange: (text as NSString).range(of: "First "))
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
        source.undoManager?.undo()
        precondition(source.string.contains("personal draft") && paper.dirty)
        paper.ui.onMCP?(false)
        let revoked = try rpc("read_source", doc)
        precondition(revoked["isError"] as? Bool == true && !manager.fileExists(atPath: paper.info.access.path))
        paper.ui.window?.close()
        var drained = false
        if DeskHistory.finishPending({ drained = true }) { awaitEvent { drained } }
        print("Native unsaved buffer, refusal to overwrite, save, MCP undo and revocation passed.")
    }
}
