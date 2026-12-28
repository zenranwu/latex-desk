import Foundation
import Darwin

@main
enum RelocationProbe {
    static func main() throws {
        let fm = FileManager.default
        let base = CommandLine.arguments[1]
        let home = base + "/Home", library = home + "/Paper Library"
        let source = home + "/Downloads/Article"
        let folder = library + "/Group 甲"
        let root = source + "/tex/sub/论文 1.tex"
        let target = folder + "/New 项目"
        func directory(_ path: String) throws {
            try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
        func write(_ path: String) throws {
            try directory((path as NSString).deletingLastPathComponent)
            try Data("contents".utf8).write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        func plan(_ parent: String? = nil, _ name: String = "New 项目", file: String? = nil,
                  project: String? = nil, collection: String? = nil) throws -> ProjectRelocation {
            try ProjectRelocation(root: file ?? root, project: project ?? source, destination: parent ?? folder,
                                  library: collection ?? library, name: name)
        }
        func rejects<T>(_ description: String, _ operation: @autoclosure () throws -> T) {
            do { _ = try operation() } catch { return }
            fatalError("Unexpected success: " + description)
        }
        func inode(_ path: String) -> ino_t {
            var info = stat()
            precondition(lstat(path, &info) == 0)
            return info.st_ino
        }
        try directory(folder)
        try write(root)
        try write(source + "/.latexmkrc")
        try write(source + "/figures/a.pdf")
        let oldID = inode(source), rootID = inode(root)
        let p = try plan()
        precondition(p.oldRoot == root && p.oldFolder == source)
        precondition(p.newRoot == target + "/tex/sub/论文 1.tex" && p.newFolder == target)
        precondition(!fm.fileExists(atPath: target) && inode(root) == rootID)
        rejects("rollback before move", try p.rollback())
        for name in ["", " ", ".", "..", ".hidden", "A/B", "A:B", "A\\B", "A\nB", "A\0B", String(repeating: "X", count: 300)] {
            rejects("name: " + name, try plan(nil, name))
        }
        try directory(library + "-second")
        rejects("prefix but outside library", try plan(library + "-second"))
        rejects("nonexistent destination", try plan(library + "/missing"))
        rejects("traversal", try plan(folder + "/.."))
        rejects("non-absolute", try plan("relative/path"))
        rejects("non-TeX", try plan(file: source + "/figures/a.pdf"))
        rejects("outside project", try plan(project: home + "/Downloads/Article/figures"))
        try directory(base + "/Outside")
        rejects("home", try plan(base + "/Outside", project: home, collection: base + "/Outside"))
        try write(base + "/State/main.tex")
        rejects("contains application data", try plan(file: base + "/State/main.tex", project: base + "/State"))
        rejects("inside application data", try plan(base + "/State/Desk", collection: base + "/State"))
        rejects("application name", try plan(nil, "Unsafe.app"))
        rejects("Downloads", try plan(project: home + "/Downloads"))
        for name in ["Desktop", "Documents", "Library"] {
            let location = home + "/" + name
            try write(location + "/main.tex")
            rejects(name, try plan(file: location + "/main.tex", project: location))
        }
        try directory(source + "/inside")
        rejects("nested destination", try plan(source + "/inside", collection: home + "/Downloads"))
        rejects("source equals library", try plan(source, collection: source))
        rejects("library within source", try plan(source + "/inside", collection: source + "/inside"))
        try fm.createSymbolicLink(atPath: library + "/alias", withDestinationPath: folder)
        rejects("inside alias", try plan(library + "/alias"))
        try fm.createSymbolicLink(atPath: library + "/escape", withDestinationPath: home + "/Downloads")
        rejects("outside alias", try plan(library + "/escape"))
        try fm.createSymbolicLink(atPath: home + "/src", withDestinationPath: source)
        rejects("source alias", try plan(project: home + "/src"))
        try fm.createSymbolicLink(atPath: source + "/ref.tex", withDestinationPath: root)
        rejects("root alias", try plan(file: source + "/ref.tex"))
        try fm.linkItem(atPath: root, toPath: source + "/linked.tex")
        rejects("root hardlink", try plan(file: source + "/linked.tex"))
        try fm.removeItem(atPath: source + "/linked.tex")
        try fm.createSymbolicLink(atPath: target, withDestinationPath: folder + "/missing")
        rejects("dangling target", try plan())
        rejects("dangling target after preflight", try p.move())
        try fm.removeItem(atPath: target)
        try directory(target)
        let occupiedID = inode(target)
        rejects("empty existing target", try p.move())
        precondition(inode(target) == occupiedID && inode(source) == oldID)
        try fm.removeItem(atPath: target)
        try fm.moveItem(atPath: root, toPath: root + ".saved")
        try write(root)
        rejects("replaced main file", try p.move())
        try fm.removeItem(atPath: root)
        try fm.moveItem(atPath: root + ".saved", toPath: root)
        try fm.moveItem(atPath: folder, toPath: folder + ".saved")
        try directory(folder)
        rejects("replaced destination parent", try p.move())
        try fm.removeItem(atPath: folder)
        try fm.moveItem(atPath: folder + ".saved", toPath: folder)
        try p.move()
        precondition(!fm.fileExists(atPath: source) && inode(target) == oldID && inode(p.newRoot) == rootID)
        precondition(fm.fileExists(atPath: target + "/.latexmkrc") && fm.fileExists(atPath: target + "/figures/a.pdf"))
        rejects("second move", try p.move())
        try directory(source)
        let replacement = inode(source)
        rejects("occupied original path", try p.rollback())
        precondition(inode(target) == oldID && inode(source) == replacement)
        try fm.removeItem(atPath: source)
        try fm.moveItem(atPath: target, toPath: target + ".saved")
        try directory(target)
        rejects("replaced destination folder", try p.rollback())
        precondition(!fm.fileExists(atPath: source))
        try fm.removeItem(atPath: target)
        try fm.moveItem(atPath: target + ".saved", toPath: target)
        try p.rollback()
        precondition(inode(source) == oldID && inode(root) == rootID)
        let toLibrary = try plan(library)
        try toLibrary.move()
        let rename = try plan(library, "Renamed", file: toLibrary.newRoot, project: toLibrary.newFolder)
        try rename.move()
        precondition(inode(rename.newRoot) == rootID)
        try rename.rollback()
        try toLibrary.rollback()
        print("Relocation preflight, path boundaries, move, collisions, inode checks, rename and rollback passed.")
        rejects("symbolic link within project", try ProjectContents(source))
        try fm.removeItem(atPath: source + "/ref.tex")
        try fm.linkItem(atPath: root, toPath: source + "/another.tex")
        rejects("hard-linked file within project", try ProjectContents(source))
        try fm.removeItem(atPath: source + "/another.tex")
        for name in ["output", "build", "dist", "node_modules", "__MACOSX"] {
            rejects("excluded folder", try plan(nil, name))
        }
        try directory(source + "/Empty")
        let reviewed = try ProjectContents(source)
        let independent = try plan()
        try write(source + "/Unreviewed.txt")
        rejects("project gained files after review", try reviewed.checkScope(source))
        rejects("copy of changed project", try reviewed.duplicate(independent, savedMain: nil))
        precondition(!fm.fileExists(atPath: independent.newFolder))
        try fm.removeItem(atPath: source + "/Unreviewed.txt")
        try directory(target)
        rejects("copy cannot replace an existing directory", try reviewed.duplicate(independent, savedMain: nil))
        try fm.removeItem(atPath: target)
        let pending = Data("pending edits".utf8)
        try pending.write(to: URL(fileURLWithPath: root), options: .atomic)
        rejects("uncoordinated main replacement", try reviewed.duplicate(independent, savedMain: nil))
        let copy = try reviewed.duplicate(independent, savedMain: pending)
        let saved = try Data(contentsOf: URL(fileURLWithPath: independent.newRoot))
        precondition(saved == pending && inode(independent.newRoot) != inode(root))
        for name in ["/Empty", "/.latexmkrc", "/figures/a.pdf"] {
            precondition(inode(copy.folder + name) != inode(source + name))
        }
        let parked = copy.park()
        precondition(parked == copy.staging && fm.fileExists(atPath: parked) && !fm.fileExists(atPath: target))
        let broad = home + "/Shared"
        for n in 0...200 { try write(broad + "/" + String(n)) }
        rejects("large top-level collection", try ProjectContents(broad))
        print("Exclusive whole-folder copy, edits, hidden files, links, changes and shared-folder bounds passed.")
    }
}
