import Cocoa

struct WritingAISettings {}

@main enum ChatTurnProbe {
    static func main() throws {
        let root = CommandLine.arguments[1]
        precondition(root.hasPrefix("/private/tmp/desk-chat-turn.") && ProcessInfo.processInfo.environment["HOME"] == root)
        try checkAnswers()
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
        try write("empty.tex", "")
        try write("short.tex", "First line.\nLast line.\n")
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
        try checkBoundaries(paper)
        try checkBatches(paper)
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

    private static func checkBatches(_ paper: Manuscript) throws {
        let turn = try ManuscriptChatTurn(paper, settings: WritingAISettings(), prompt: "Review", automatic: false, history: [])
        func batch(_ count: Int, lines: Int) throws -> Payload {
            let specs: [Payload] = (0..<count).map { ["path":"bulk\($0).tex", "maxLines":lines] }
            _ = try turn.read(["files":specs])
            let data = Data(try turn.input().utf8)
            precondition(data.count <= 100000)
            let input = try JSONSerialization.jsonObject(with: data) as! Payload
            return (input["results"] as! [Payload]).last!
        }
        do { _ = try batch(7, lines: 1); fatalError("Oversized file batch accepted") } catch is DeskError {}
        let large = try batch(6, lines: 1)
        let sent = large["files"] as! [Payload], pending = large["deferred"] as! [Payload]
        precondition(sent.count + pending.count == 6 && !sent.isEmpty && !pending.isEmpty)
        precondition(pending.allSatisfy { $0["text"] == nil })
        let page = try turn.workspace.read(pending[0]["path"] as! String, deferAccess: true)
        precondition(!turn.workspace.previouslyRead(page))
        let small = try batch(6, lines: 1)
        precondition((small["files"] as! [Payload]).count == pending.count && small["deferred"] == nil)
        precondition(turn.workspace.previouslyRead(page))
        let chapters = ["extended.tex", "chapter.tex", "short.tex", "skipped.tex", "main.tex", "long.tex"]
        _ = try turn.read(["files":chapters.map { ["path":$0, "startLine":$0 == "main.tex" ? 61 : 1] as Payload }])
        let body = try JSONSerialization.jsonObject(with: Data(turn.input().utf8)) as! Payload
        let last = (body["results"] as! [Payload]).last!
        precondition((last["files"] as! [Payload]).count == 6)
        print("Six chapters in one step. Large batches defer unsent text without granting edit access.")
    }

    private static func checkAnswers() throws {
        func encoded(_ value: Payload) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
        }
        for count in [750, 4_500] {
            let review = String(repeating: "核对每张图的误差范围，保留公式 $x = \\alpha$。\n", count: count) + "Review complete."
            precondition(review.utf8.count > 32_000 && (review.utf8.count > 180_000) == (count == 4_500))
            let body = try encoded(["action":"done", "answer":review])
            let parsed = try ManuscriptChatTurn.parse("```json\n" + body + "\n```")
            let shown = try ManuscriptChatTurn.finalAnswer(parsed)
            precondition(shown.utf8.elementsEqual(review.utf8))
        }
        for bad: Payload in [[:], ["answer":""], ["answer":"\n \t"], ["answer":17]] {
            do {
                _ = try ManuscriptChatTurn.finalAnswer(bad)
                fatalError("Missing or malformed answer accepted")
            } catch is ManuscriptChatTurn.MissingAnswer {}
        }
        let large = String(repeating: "a", count: 180_001)
        let readOnly = try ManuscriptChatTurn.parse(encoded(["action":"done", "answer":large, "edits":[["path":"main.tex"]]]))
        precondition(readOnly["edits"] == nil && readOnly["answer"] as? String == large)
        for action in ["read", "search", "build", "edit", "pdf", "done"] {
            let answer = action == "done" ? String(repeating:"b", count: 4 * 1024 * 1024) : large
            let body = try encoded(["action":action, "answer":answer])
            do {
                _ = try ManuscriptChatTurn.parse(body)
                fatalError("Oversized \(action) accepted")
            } catch is DeskError {}
        }
        print("Long multilingual answers are preserved, empty replies rejected and action limits unchanged.")
    }

    private static func checkBoundaries(_ paper: Manuscript) throws {
        let turn = try ManuscriptChatTurn(paper, settings: WritingAISettings(), prompt: "Read", automatic: false, history: [])
        func result() throws -> Payload {
            let object = try JSONSerialization.jsonObject(with: Data(turn.input().utf8)) as! Payload
            return (object["results"] as! [Payload]).last!
        }
        func denied(_ detail: String = "", line: UInt = #line, _ check: () throws -> Void) {
            do { try check(); fatalError("Expected a strict read or edit rejection at \(line): \(detail)") }
            catch { precondition(error is DeskError) }
        }
        let eof: Payload = ["path":"short.tex", "startLine":3, "startColumn":4]
        let change: Payload = ["path":"short.tex", "oldText":"Last line.", "newText":"Revised."]
        let initial = try result()
        precondition((initial["files"] as! [Payload])[0]["lineCount"] as? Int == 90)
        turn.corrections = 2
        for attempt in 0..<3 {
            let activity = try turn.read(["files":[eof]])
            precondition(activity.contains("End of short.tex") && turn.corrections == 2)
            if attempt == 1 {
                precondition(turn.repeatingReads)
                try turn.validateResume()
                turn.continueBatch()
            }
            precondition(!turn.repeatingReads)
            let action = try result()
            precondition((action["files"] as! [Payload]).isEmpty && action["alreadyVisible"] == nil)
            let info = (action["boundaries"] as! [Payload])[0]
            precondition(info["path"] as? String == "short.tex" && info["startLine"] as? Int == 3)
            precondition(info["startColumn"] as? Int == 4 && info["lineCount"] as? Int == 2)
            precondition(info["endOfFile"] as? Bool == true && info["nextLine"] == nil)
            precondition(info["text"] == nil && info["offset"] == nil && info["revision"] == nil)
            denied { _ = try turn.workspace.preview([change]) }
        }
        let mixed = try ManuscriptChatTurn.parse(#"{"action":"read","files":[{"path":"short.tex","startLine":44},{"path":"chapter.tex","startLine":2,"maxLines":1},{"path":"short.tex","startColumn":999}]}"#)
        _ = try turn.read(mixed)
        let batch = try result(), files = batch["files"] as! [Payload], bounds = batch["boundaries"] as! [Payload]
        precondition(!turn.repeatingReads && turn.corrections == 2 && files.count == 1 && files[0]["text"] as? String == "B\n")
        precondition(bounds.count == 2 && bounds[0]["endOfFile"] as? Bool == true)
        precondition(bounds[1]["endOfLine"] as? Bool == true && bounds[1]["nextLine"] as? Int == 2)
        denied { _ = try turn.workspace.preview([change]) }
        _ = try turn.workspace.preview([["path":"chapter.tex","oldText":"B","newText":"Seen"]])
        _ = try turn.read(["files":[["path":"empty.tex"],["path":"chapter.tex","startLine":5,"startColumn":2]]])
        let ends = try result()
        precondition((ends["files"] as! [Payload]).isEmpty)
        let final = ends["boundaries"] as! [Payload]
        precondition(final.map { $0["lineCount"] as! Int } == [0, 5] && final.allSatisfy { $0["endOfFile"] as? Bool == true })
        denied { _ = try turn.workspace.preview([["path":"chapter.tex","oldText":"E","newText":"Unseen"]]) }
        denied { _ = try turn.workspace.read("short.tex", startLine: 3) }
        denied { _ = try turn.workspace.read("short.tex", startColumn: Int.max) }
        let invalid: [Payload] = [["path":"../other.tex","startLine":99], ["path":"short.tex","startLine":0],
                                  ["path":"short.tex","startColumn":-1], ["path":"short.tex","maxLines":0],
                                  ["path":"short.tex","startLine":"oops"], ["path":"short.tex","startLine":true],
                                  ["path":"long.tex","startColumn":2]]
        for spec in invalid { denied(String(describing: spec)) { _ = try turn.read(["files":[spec]]) } }
        _ = try turn.read(["files":[["path":"short.tex","startLine":2]]])
        let last = try result()
        let page = (last["files"] as! [Payload])[0]
        precondition(page["text"] as? String == "Last line.\n" && page["nextLine"] == nil)
        _ = try turn.workspace.preview([change])
        print("EOF, column bounds, mixed reads, no-progress pause and Continue, strict validation and edit scope passed.")
    }
}
