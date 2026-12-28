import Foundation

@main
enum ArchiveProbe {
    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let destination = root.appendingPathComponent("New Projects")
        try fm.createDirectory(at: destination, withIntermediateDirectories: false)
        func run(_ title: String) throws -> [URL] {
            try ProjectArchive.importZIP(root.appendingPathComponent(title + ".zip"), into: destination)
        }
        func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
            guard try condition() else { throw NSError(domain: "ArchiveProbe", code: 1,
                                                       userInfo: [NSLocalizedDescriptionKey: message]) }
        }
        let original = destination.appendingPathComponent("文章 Draft")
        try fm.createDirectory(at: original, withIntermediateDirectories: false)
        let first = try run("文章 Draft")
        try check(first.map { $0.lastPathComponent } == ["文章 Draft 2"], "Existing project was not preserved")
        try check(try fm.contentsOfDirectory(atPath: original.path).isEmpty, "Wrote into existing folder")
        try check(try String(contentsOf: first[0].appendingPathComponent("parts/标题 a.tex")) == "世界", "Lost Unicode file")
        try check(try String(contentsOf: first[0].appendingPathComponent("files/notes.zip")) == "opaque", "Unexpected recursion")
        try check(try Data(contentsOf: first[0].appendingPathComponent("fig.bin")).count == 262144, "Short write")
        try check(try String(contentsOf: first[0].appendingPathComponent(".latexmkrc")).hasPrefix("die"), "Dropped configuration")
        let wrapped = try run("Wrapper")
        try check(try String(contentsOf: wrapped[0].appendingPathComponent("main.tex")) == "Hello", "Missing wrapped source")
        let multiple = try run("Collection")
        try check(multiple.map { $0.lastPathComponent } == ["Test", "研究", "Test 2"], "Wrong project list")
        for url in multiple {
            try check(fm.fileExists(atPath: url.appendingPathComponent("main.tex").path), "Missing project")
        }
        for name in ["Finder", "InfoZIP"] {
            let imported = try run(name)
            try check(try String(contentsOf: imported[0].appendingPathComponent("论文 1.tex")) == "Mac ZIP\n", name)
        }
        let baseline = try fm.contentsOfDirectory(atPath: destination.path).sorted()
        for name in ["Bad batch", "Too nested", "Missing source", "Too many projects", "Too many entries", "Traversal",
                     "Absolute", "Windows", "Backslash", "Conflict", "Duplicate", "Case collision", "Deep",
                     "Link", "Pipe", "Damaged", "Invalid", "Oversize", "Huge entry", "Total size", "Encrypted"] {
            do {
                _ = try run(name)
                throw NSError(domain: "Accepted unsafe ZIP: " + name, code: 2)
            } catch is ProjectArchive.ImportError {}
            try check(try fm.contentsOfDirectory(atPath: destination.path).sorted() == baseline, "Partial output: " + name)
        }
        try check(!fm.fileExists(atPath: root.appendingPathComponent("bad.tex").path), "Escaped staging directory")
        print("ZIP import, Unicode, batch, collisions, validation, size limits and rollback passed.")
    }
}
