import Cocoa

// Real manuscript, NSTextView, undo, file coordination and storage. No runtime,
// compiler, model, API credentials, launcher or existing manuscript in this host.
typealias Payload = [String: Any]
struct DeskError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
final class DeskApp {
    var documents = [String: Manuscript]()
    let quitting = true
    func failure(_ message: String) { fatalError(message) }
    func showProjects() {}
    func call(_ args: [String], completion: @escaping (Any?) -> Void) { fatalError("Unexpected runtime call.") }
}
final class ManuscriptRuntime {
    var receive: ((Payload) -> Void)?
    var commands = [String]()
    init(app: DeskApp, manifest: String) throws {}
    func send(_ payload: Payload) { commands.append(payload["type"] as! String) }
    func close() {}
}
struct DeskHistory {
    var isPresented = false
    static var captures = [String]()
    static func capture(app: DeskApp, projectPath: String, reason: String, file: String? = nil, data: Data? = nil) {
        captures.append(reason)
    }
    func close() {}
    func findInSource(_ sender: Any?) {}
}
struct ManuscriptAssistant { func dismiss() {} }
struct ManuscriptChat {
    func selectionChanged() {}
    func stop() {}
    func refresh() {}
    func buildFinished() {}
}
struct ManuscriptNavigator {
    init(paper: Manuscript) {}
    func show(search: Bool) {}
    func close() {}
}
extension Manuscript {
    func toggleHistory() {}
    func toggleAssistant() {}
    func toggleChat() {}
    func showWordCount() {}
}

@main enum WorkspaceProbe {
    static func rejects<T>(_ message: String, _ check: () throws -> T) {
        do { _ = try check(); fatalError("Allowed " + message) }
        catch { precondition(error is DeskError, "Raw error \(error)") }
    }
    static func main() throws {
        let base = CommandLine.arguments[1]
        precondition(base.hasPrefix("/private/tmp/desk-workspace.") && ProcessInfo.processInfo.environment["HOME"] == base)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let fm = FileManager.default
        let app = DeskApp()
        let project = base + "/Sample"
        let chapter = "parts/章节.tex"
        func write(_ name: String, _ value: String) throws {
            let url = URL(fileURLWithPath: project + "/" + name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try value.write(to: url, atomically: true, encoding: .utf8)
        }
        func disk(_ name: String) -> String { try! String(contentsOfFile: project + "/" + name, encoding: .utf8) }
        let initial = "% !TeX program = xelatex\nFirst draft.\nLast line. Repeat. Repeat.\n"
        let section = "Sample 熱力學.\nSome more prose.\n"
        try write("main.tex", initial)
        try write(chapter, section)
        try write("notes.md", "Review only.")
        try write("refs.bib", "@article{A, title={Test}}\n")
        try write("figs/plot.pdf", "Not source")
        try write("large.tex", String(repeating: "Z", count: 2 * 1024 * 1024 + 1))
        try write("long.tex", String(repeating: "Z", count: 13_500) + " last")
        try write("notes.txt", "password = FAKEONLY")
        let hidden = [".env", ".git/key.tex", "build/tmp.tex", "credentials.md", "api-keys.txt", "settings/config.tex",
                      "main.cfg", "scripts/task.tex", "papers/secret.tex", "AGENTS.md", "out/old.tex", "cache/note.md"]
        for path in hidden { try write(path, "Ignored") }
        let outside = base + "/other.tex"
        try "Outside".write(toFile: outside, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(atPath: project + "/linked.tex", withDestinationPath: outside)
        try fm.createSymbolicLink(atPath: project + "/redirect", withDestinationPath: base)
        try fm.linkItem(atPath: outside, toPath: project + "/hard.tex")
        func open(_ path: String) throws -> Manuscript {
            let record: Payload = ["id": UUID().uuidString, "name": "Sample", "root": project + "/" + path,
                "project": project, "master": path, "selected": path, "manifestFile": base + "/fake",
                "session": base + "/state", "preview": base + "/preview", "final": base + "/final", "files": [path]]
            let paper = try Manuscript(app: app, payload: record)
            app.documents[paper.info.root] = paper
            paper.start()
            paper.building = false
            paper.buildResult = ["state": "success"]
            paper.update()
            return paper
        }
        let paper = try open("main.tex")
        let other = try open(chapter)
        defer { for open in Array(app.documents.values) { open.ui.window?.close() } }
        let work = ManuscriptWorkspace(paper: paper)
        let names = try work.list()
        precondition(Set(["main.tex", chapter, "refs.bib", "figs/plot.pdf", "notes.md"]).isSubset(of: names))
        for bad in hidden + ["large.tex","linked.tex","redirect/other.tex","hard.tex","MAIN.tex","parts/章节.TEX",
                             outside,"../other.tex","parts/../main.tex","parts//章节.tex"] {
            precondition(!names.contains(bad))
            rejects(bad) { try work.read(bad) }
        }
        rejects("binary resource") { try work.read("figs/plot.pdf") }
        rejects("sensitive content") { try work.read("notes.txt") }
        rejects("out-of-bounds line") { try work.read("main.tex", startLine: Int.max) }
        let one = try work.read("long.tex")
        let two = try work.read("long.tex", startLine: one["nextLine"] as! Int, startColumn: one["nextColumn"] as! Int)
        precondition((one["text"] as! String) + (two["text"] as! String) == disk("long.tex"))
        let a: Payload = ["path": "main.tex", "oldText": "First draft.", "newText": "Edited text."]
        let b: Payload = ["path": chapter, "oldText": "Sample 熱力學.", "newText": "Revised 熱力學."]
        let c: Payload = ["path": "refs.bib", "oldText": "title={Test}", "newText": "title={Example}"]
        let hits = try work.search("熱力學")
        precondition(hits.count == 1 && hits[0]["path"] as? String == chapter)
        rejects("search-only write") { try work.apply([b]) }
        _ = try work.read("main.tex", startLine: 1, maxLines: 1)
        rejects("out-of-range edit") { try work.apply([a]) }
        let info = try work.read("main.tex")
        _ = try work.read(chapter)
        _ = try work.read("refs.bib")
        _ = try work.read("notes.md")
        rejects("read-only source") { try work.apply([["path":"notes.md","oldText":"Review","newText":"Replace"]]) }
        rejects("stale token") { try work.apply([a.merging(["revision":"wrong"]) { _, v in v }]) }
        rejects("duplicate") { try work.apply([["path":"main.tex","oldText":"Repeat.","newText":"Other."]]) }
        rejects("overlap") { try work.apply([a, a]) }
        rejects("magic comment") { try work.apply([["path":"main.tex","oldText":"xelatex","newText":"lualatex"]]) }
        for command in [#"\write18{test}"#, #"\openout1=test"#, #"\directlua{test}"#, #"\input{/etc/test}"#,
                        #"\includegraphics[scale=1]{../other.png}"#, #"\input{parts/../outside}"#] {
            rejects(command) { try work.preview([a.merging(["newText":command]) { _, v in v }]) }
        }
        _ = try work.preview([a.merging(["newText":#"\includegraphics{figs/plot.pdf}"#]) { _, v in v }])
        let edits = [a.merging(["revision":info["revision"]!]) { _, v in v }, b, c]
        let review = try work.preview(edits)
        precondition(review.contains(chapter) && review.contains("- First draft.") && review.contains("+ Edited text."))
        other.ui.editor.string = "unsaved in another tab"
        rejects("conflicting editor") { try work.apply(edits) }
        other.ui.editor.string = section
        paper.building = true
        rejects("concurrent build") { try work.apply(edits) }
        paper.building = false
        let bib = disk("refs.bib")
        try write("refs.bib", "foreign")
        rejects("external change") { try work.apply(edits) }
        precondition(disk("main.tex") == initial && disk(chapter) == section)
        try write("refs.bib", bib)
        var reached = false
        work.beforeSwap = { index in
            if index == 1 {
                reached = true
                precondition(disk("main.tex").contains("Edited text."))
                try write(chapter, "external")
            }
        }
        rejects("mid-commit race") { try work.apply(edits) }
        precondition(reached && disk("main.tex") == initial && disk(chapter) == "external" && !work.canRestore)
        try write(chapter, section)
        work.beforeSwap = nil
        try work.apply(edits)
        precondition(work.changedFiles == ["main.tex",chapter,"refs.bib"] && work.canRestore)
        precondition(paper.state == "outdated" && other.state == "outdated" && !paper.dirty && !other.dirty)
        precondition(paper.buildResult.isEmpty && other.buildResult.isEmpty)
        precondition(paper.ui.editor.string == disk("main.tex") && other.ui.editor.string == disk(chapter))
        precondition(paper.ui.editor.undoManager?.canUndo == true)
        precondition(paper.worker.commands.last == "files" && DeskHistory.captures.last == "AI project edit")
        let fix: Payload = ["path":"main.tex","oldText":"Edited text.","newText":"Final sentence."]
        rejects("second blind edit") { try work.apply([fix]) }
        _ = try work.read("main.tex")
        try work.apply([fix])
        let revised = disk("refs.bib")
        try write("refs.bib", "newer edit")
        rejects("destructive restore") { try work.restore() }
        precondition(disk("main.tex").contains("Final sentence.") && work.canRestore)
        try write("refs.bib", revised)
        try work.restore()
        precondition(!work.canRestore && disk("main.tex") == initial && disk(chapter) == section && disk("refs.bib") == bib)
        precondition(paper.ui.editor.string == initial && other.ui.editor.string == section)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        _ = try work.read("main.tex")
        try work.apply([a])
        paper.ui.editor.undoManager?.undo()
        precondition(paper.dirty && paper.ui.editor.string == initial && paper.save(automatically: true))
        precondition(disk("main.tex") == initial)
        let residue = fm.enumerator(atPath: project)!.allObjects.compactMap { $0 as? String }.filter { $0.contains(".desk-backup-") }
        precondition(residue.isEmpty)
        print("Workspace limits, exact read coverage, safety checks, rollback, tabs, undo and whole-turn restore passed.")
    }
}
