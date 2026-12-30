import Cocoa

enum WritingAISettings {
    static func present(on: NSWindow, completion: @escaping () -> Void) { completion() }
}

final class MemoryDefaults: UserDefaults {
    var location: String?
    override func set(_ value: Any?, forKey key: String) {
        precondition(key == "LaTeXDesk.LibraryRoot")
        location = value as? String
    }
}

final class DeskApp {
    var window: NSWindow!
    let libraryRoot: URL
    var busy = false
    var answer: Any?
    var closedUnder: String?
    var calls = [[String]]()
    var finished = 0
    var failures = [String]()

    init(_ url: URL) { libraryRoot = url }
    func withClosedProjects(under path: String, proceed: @escaping () -> Void) {
        closedUnder = path
        busy = true
        proceed()
    }
    func finishMoving() { busy = false; finished += 1 }
    func call(_ args: [String], completion: @escaping (Any?) -> Void) {
        calls.append(args)
        precondition(!FileManager.default.fileExists(atPath: args[1]))
        precondition(FileManager.default.fileExists(atPath: args[2]))
        completion(answer)
    }
    func failure(_ message: String) { failures.append(message) }
}

@main
enum ProjectSettingsProbe {
    static func main() throws {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let home = base.appendingPathComponent("Home", isDirectory: true)
        let source = home.appendingPathComponent("Documents/LaTeX Projects", isDirectory: true)
        let selected = home.appendingPathComponent("New 库", isDirectory: true)
        let external = home.appendingPathComponent("Outside", isDirectory: true)
        let empty = home.appendingPathComponent("Other", isDirectory: true)
        let missing = home.appendingPathComponent("Offline volume", isDirectory: true)
        func make(_ url: URL) throws { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        func write(_ parent: URL, _ path: String) throws {
            let file = parent.appendingPathComponent(path)
            try make(file.deletingLastPathComponent())
            try Data(path.utf8).write(to: file, options: .withoutOverwriting)
        }
        func inode(_ url: URL) -> ino_t {
            var st = stat()
            precondition(lstat(url.path, &st) == 0)
            return st.st_ino
        }
        func rejects<T>(_ title: String, _ operation: @autoclosure () throws -> T) {
            do { _ = try operation() } catch { return }
            fatalError("Should have refused: " + title)
        }
        func at(_ target: URL) throws -> ProjectRootMove {
            try ProjectRootMove(source: source, selection: target)
        }
        try make(selected)
        try make(empty)
        try write(source, "Group/Paper/main.tex")
        try write(source, "Group/Paper/.latexmkrc")
        try write(source, ".Trash/Removed/main.tex")
        try write(external, "main.tex")
        let oldID = inode(source), selectedID = inode(selected)
        let outsideID = inode(external.appendingPathComponent("main.tex"))
        let chapterID = inode(source.appendingPathComponent("Group/Paper/main.tex"))
        let group = source.appendingPathComponent("Group", isDirectory: true)
        let paper = group.appendingPathComponent("Paper", isDirectory: true)
        let tree = try LibraryFolderTree(root: source, projects: [paper.path])
        for bad in ["", "..", "a/b", ".Trash", "build", "Spoof.app"] {
            rejects("invalid folder name", try ProjectRootMove(renaming: group, to: bad, in: tree))
        }
        rejects("root", try ProjectRootMove(renaming: source, to: "Other", in: tree))
        rejects("project", try ProjectRootMove(renaming: paper, to: "Other", in: tree))
        rejects("outside", try ProjectRootMove(renaming: external, to: "Other", in: tree))
        let rename = try ProjectRootMove(renaming: group, to: "组 1", in: tree)
        let destination = source.appendingPathComponent("组 1", isDirectory: true)
        try make(destination)
        rejects("existing folder even if empty", try rename.move())
        try fm.removeItem(at: destination)
        try rename.move()
        precondition(inode(destination.appendingPathComponent("Paper/main.tex")) == chapterID)
        try rename.rollback()
        precondition(inode(paper.appendingPathComponent("main.tex")) == chapterID)
        let trashID = inode(source.appendingPathComponent(".Trash/Removed/main.tex"))
        let app = DeskApp(source)
        let preferences = MemoryDefaults()
        let plan = try at(selected)
        precondition(plan.oldPath == source.path && plan.newPath == selected.path && !plan.usesSubfolder)
        rejects("same", try at(source))
        rejects("nested", try at(source.appendingPathComponent("Group")))
        rejects("offline library", try ProjectRootMove(source: missing, selection: selected))
        precondition(!fm.fileExists(atPath: missing.path))
        rejects("missing target", try at(missing))
        rejects("application support", try at(base.appendingPathComponent("State/Desk")))
        rejects("Documents", try ProjectRootMove(source: source.deletingLastPathComponent(), selection: empty))
        let link = home.appendingPathComponent("Alias")
        try fm.createSymbolicLink(at: link, withDestinationURL: selected)
        rejects("linked folder", try at(link))
        rejects("rollback before moving", try plan.rollback())
        try write(selected, ".DS_Store")
        rejects("new data at empty destination", try plan.move())
        try fm.removeItem(at: selected.appendingPathComponent(".DS_Store"))
        precondition(inode(selected) == selectedID && inode(source) == oldID)
        try plan.move()
        precondition(inode(selected) == oldID)
        try make(source)
        rejects("occupied original", try plan.rollback())
        try fm.removeItem(at: source)
        let alternate = home.appendingPathComponent("Swapped")
        try fm.moveItem(at: selected, to: alternate)
        try make(selected)
        rejects("replaced moved folder", try plan.rollback())
        try fm.removeItem(at: selected)
        try fm.moveItem(at: alternate, to: selected)
        try plan.rollback()
        precondition(inode(source) == oldID && inode(selected) == selectedID)
        let child = try at(external)
        precondition(child.usesSubfolder && child.newPath == external.path + "/LaTeX Projects")
        try make(URL(fileURLWithPath: child.newPath))
        rejects("pre-existing subfolder", try at(external))
        rejects("new subfolder after confirmation", try child.move())
        try fm.removeItem(atPath: child.newPath)
        try child.move()
        precondition(inode(URL(fileURLWithPath: child.newPath)) == oldID)
        try child.rollback()
        precondition(inode(external.appendingPathComponent("main.tex")) == outsideID)
        if CommandLine.arguments.contains("--ui") {
            NSApplication.shared.setActivationPolicy(.accessory)
            func walk(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(walk) }
            let sheets = [LibrarySettingsSheet(current: source), LibrarySettingsSheet(current: source, plan: child),
                          LibrarySettingsSheet(current: missing)]
            for (index, sheet) in sheets.enumerated() {
                sheet.setFrameOrigin(NSPoint(x: -1600, y: 0))
                sheet.orderFront(nil)
                let content = sheet.contentView!
                content.layoutSubtreeIfNeeded()
                let views = walk(content)
                let buttons = views.compactMap { $0 as? NSButton }
                let action = buttons.first { $0.title == (index == 1 ? "Move Library" : "Change…") }
                precondition(action?.isEnabled == (index != 2))
                precondition(views.contains { ($0 as? NSTextField)?.stringValue == (index == 2 ? missing.path : source.path) })
                for button in buttons {
                    let rect = button.convert(button.bounds, to: content)
                    precondition(content.bounds.contains(rect))
                }
                sheet.orderOut(nil)
            }
            print("Settings, confirmation and offline sheet layouts passed.")
        }
        app.moveLibrary(plan, from: source, preferences: preferences)
        precondition(app.closedUnder == source.path && app.finished == 1 && !app.busy)
        precondition(app.calls == [["relocate-library", source.path, selected.path, "1"]])
        precondition(inode(source) == oldID && inode(selected) == selectedID && preferences.location == nil)
        app.answer = [String]()
        app.moveLibrary(try at(selected), from: source, preferences: preferences)
        precondition(app.failures.isEmpty && app.finished == 2 && preferences.location == selected.path)
        precondition(!fm.fileExists(atPath: source.path) && inode(selected) == oldID)
        precondition(inode(selected.appendingPathComponent("Group/Paper/main.tex")) == chapterID)
        precondition(inode(selected.appendingPathComponent(".Trash/Removed/main.tex")) == trashID)
        precondition(fm.fileExists(atPath: selected.appendingPathComponent("Group/Paper/.latexmkrc").path))
        let remaining = try fm.contentsOfDirectory(atPath: home.path)
        precondition(!remaining.contains(where: { $0.hasPrefix(".latex-desk-empty-") }))
        print("Library migration, rollback, protected paths, external files, Trash and settings persistence passed.")
    }
}
