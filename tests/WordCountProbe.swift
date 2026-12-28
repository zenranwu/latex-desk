import Cocoa

final class DeskApp {
    let resources = ""
    let code: String? = nil
    var documents = [String: Manuscript]()
    let quitting = true
    func failure(_ message: String) { fatalError(message) }
    func showProjects() {}
}

@main enum WordCountProbe {
    static func main() throws {
        let folder = CommandLine.arguments[1]
        let root = folder + "/A paper"
        try FileManager.default.createDirectory(atPath: root + "/parts", withIntermediateDirectories: true)
        let files = ["main.tex", "parts/chapter.tex", "parts/part two.tex", "bibliography.bib"]
        let info = Project(id: "test", name: "Article", root: root + "/main.tex", project: root, master: "main.tex",
                           selected: "main.tex", manifestFile: "", session: folder, preview: "", final: "", files: files)
        let main = """
            \\documentclass{article}
            \\title{Short title}
            \\begin{document}
            \\section{An example}
            This text. $x$ \\[y\\]
            \\input{parts/chapter}
            \\input{unrelated}
            \\input{\(folder)/external.tex}
            % \\input{another}
            %TC:insert not included
            \\begin{figure}\\caption{Diagram caption}\\end{figure}
            \\end{document}
            """
        try main.write(toFile: info.root, atomically: true, encoding: .utf8)
        try "Three more words. \\input{part two}".write(toFile: root + "/parts/chapter.tex", atomically: true, encoding: .utf8)
        try "Final paragraph. \\input{main}".write(toFile: root + "/parts/part two.tex", atomically: true, encoding: .utf8)
        for path in [root + "/unrelated.tex", folder + "/external.tex"] {
            try "Never count this text.".write(toFile: path, atomically: true, encoding: .utf8)
        }
        let count = try ManuscriptWordCount.measure(info, files: files)
        precondition(count.values == [7, 4, 2, 2, 1, 1, 1], "Unexpected counts \(count.values)")
        precondition(count.fileCount == 3 && count.omitted == 3)
        print("TeXcount body, headings, captions, math, chapter paths, isolation and cycle checks passed.")
    }
}
