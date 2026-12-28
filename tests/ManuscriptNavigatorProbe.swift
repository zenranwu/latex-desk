// native/swiftc.sh -target arm64-apple-macos12.0 native/ManuscriptNavigator.swift tests/ManuscriptNavigatorProbe.swift -o build/outline-test
import Cocoa

struct Project {
    func read(_ path: String) throws -> String { fatalError("No disk reads in this test") }
}
final class WritingWindow { var window: NSWindow?; let editor = NSTextView() }
final class Manuscript {
    let ui = WritingWindow(), info = Project()
    let current = "main.tex", files = ["main.tex"]
    func selectFile(_ file: String, line: Int, column: Int, length: Int) {}
}

@main
enum NavigatorProbe {
    static func main() {
        let sample = [
            ("main.tex", "% \\section{Skip}\n🚀 \\section[short]{Main \\textit{title}}\r\n\\input{parts/a}\r\n\\section*{Last}"),
            ("parts/a.tex", "\\subsection*{First\nsection} \\input{main}\n\\begin{verbatim}\\chapter{Skip}\\end{verbatim}"),
            ("refs.bib", "📖 AI paper — AI paper")
        ]
        let index = ManuscriptIndex(documents: sample)
        precondition(index.headings.map { $0.title } == ["Main \\textit{title}", "First section", "Last"])
        precondition(index.headings.map { $0.line } == [2, 1, 4])
        precondition(index.headings[0].column == 4)
        precondition(index.results(search: false, query: "parts/").count == 1)
        let matches = index.results(search: true, query: "ai paper")
        precondition(matches.map { $0.file } == ["refs.bib", "refs.bib"])
        precondition(matches.map { $0.column } == [4, 15])
        precondition(index.results(search: true, query: "paper", cancelled: { true }).isEmpty)
        let many = ManuscriptIndex(documents: [("large.tex", String(repeating: "a", count: 200000))])
        precondition(many.results(search: true, query: "a").count == 500)
        print("Navigation, include order, Unicode positions and bounded search passed")
    }
}
