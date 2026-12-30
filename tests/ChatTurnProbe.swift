import Cocoa

struct WritingAISettings {}

@main enum ChatTurnProbe {
    static func main() throws {
        let root = CommandLine.arguments[1]
        precondition(root.hasPrefix("/private/tmp/desk-chat-turn.") && ProcessInfo.processInfo.environment["HOME"] == root)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let app = DeskApp()
        let project = root + "/Sample"
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        func write(_ name: String, _ text: String) throws {
            try text.write(toFile: project + "/" + name, atomically: true, encoding: .utf8)
        }
        try write("main.tex", (1...90).map { "Line \($0)\n" }.joined())
        try write("extended.tex", (1...24).map { "Fresh \($0)\n" }.joined())
        try write("chapter.tex", "A\nB\nC\nD\nE")
        try write("skipped.tex", "Invisible passage")
        try write("long.tex", String(repeating: "🔭", count: 6500) + " tail\nnext")
        for i in 0..<9 { try write("bulk\(i).tex", String(repeating: "x", count: 11800)) }
        let paper = try Manuscript(app: app, payload: [
            "id": UUID().uuidString, "name": "Sample", "root": project + "/main.tex",
            "project": project, "master": "main.tex", "selected": "main.tex", "manifestFile": root + "/fixture",
            "session": root + "/state", "preview": root + "/preview", "final": root + "/final", "files": ["main.tex"]
        ])
        app.documents[paper.info.root] = paper
        paper.start()
        defer { paper.ui.window?.close() }
        paper.building = false
        let turn = try ManuscriptChatTurn(paper, settings: WritingAISettings(), prompt: "Read", automatic: false, history: [])
        func read(_ path: String, _ line: Int = 1, _ count: Int = 160, column: Int = 1) throws {
            _ = try turn.read(["files":[["path": path, "startLine": line, "maxLines": count, "startColumn": column]]])
        }
        func payload() throws -> Payload {
            let data = Data(try turn.input().utf8)
            precondition(data.count <= 100000)
            return try JSONSerialization.jsonObject(with: data) as! Payload
        }
        func last() throws -> [Payload] { (try payload()["results"] as! [Payload]).last!["files"] as! [Payload] }
        func stale() {
            do { try turn.validateResume(); fatalError("Resumed against stale source") }
            catch { precondition(error is DeskError) }
        }
        precondition(turn.initialReadActivity.contains("1–60"))
        try read("main.tex", 20, 60)
        let tail = try last()
        precondition(tail.first?["startLine"] as? Int == 61 && tail.first?["endLine"] as? Int == 79)
        try read("main.tex", 20, 60)
        try read("main.tex", 1, 30)
        let repeated = try last()
        precondition(repeated.isEmpty && turn.repeatingReads && turn.workspace.snapshotLoads == 1)
        turn.continueBatch()
        precondition(!turn.repeatingReads && turn.remaining == 14)
        do {
            _ = try turn.read(["files":[["path":"skipped.tex"], ["path":"missing.tex"]]])
            fatalError("Unexpected partial read")
        } catch { precondition(error is DeskError) }
        _ = try payload()
        do {
            _ = try turn.workspace.preview([["path":"skipped.tex","oldText":"Invisible","newText":"Hidden"]])
            fatalError("Granted an edit from a failed read batch")
        } catch { precondition(error is DeskError) }
        try read("chapter.tex", 2, 2)
        try read("chapter.tex")
        let missing = try last()
        precondition(missing.compactMap { $0["text"] as? String } == ["A\n","D\nE"])
        for line in 1...24 {
            try read("extended.tex", line, 1)
            _ = try payload()
            precondition(!turn.repeatingReads && turn.remaining > 0)
        }
        try read("long.tex")
        let first = try last()[0]
        try read("long.tex", column: first["nextColumn"] as! Int)
        let rest = try last()[0]
        precondition((first["text"] as! String) + (rest["text"] as! String) == String(repeating: "🔭", count: 6500) + " tail\nnext")
        for i in 0..<9 { try read("bulk\(i).tex") }
        let trimmed = try payload()
        precondition(trimmed["earlierResultsOmitted"] as? Bool == true && trimmed["earlierReads"] != nil)
        let loads = turn.workspace.snapshotLoads
        try read("chapter.tex")
        let recalled = try last()
        precondition(recalled[0]["text"] as? String == "A\nB\nC\nD\nE" && turn.workspace.snapshotLoads == loads)
        while turn.remaining > 0 { _ = try payload() }
        let previous = turn.steps
        turn.continueBatch()
        precondition(turn.remaining == 14 && turn.steps == previous)
        let changed = try turn.workspace.apply([["path":"chapter.tex", "oldText":"B", "newText":"Revised"]])
        turn.record(["action":"edit","applied":changed])
        try turn.validateResume()
        try read("chapter.tex")
        let fresh = try last()
        precondition(fresh[0]["text"] as? String == "A\nRevised\nC\nD\nE")
        paper.ui.editor.string = "Unsaved draft"
        stale()
        paper.ui.editor.string = paper.saved
        try turn.validateResume()
        try write("bulk1.tex", String(repeating: "z", count: 11800))
        stale()
        try read("bulk1.tex")
        let external = try last()
        precondition(external[0]["text"] as? String == String(repeating: "z", count: 11800))
        print("Read reuse, overlap, Unicode continuation, recalled context, batch continuation and stale resume checks passed.")
    }
}
