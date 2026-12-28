import Foundation

@main enum ChatPDFProbe {
    static func rejects(_ work: () throws -> Any) {
        do { _ = try work(); fatalError("An unavailable or unsafe preview should be rejected") }
        catch { precondition(!error.localizedDescription.contains("/private/")) }
    }

    static func main() throws {
        let root = CommandLine.arguments[1]
        precondition(root.hasPrefix("/private/tmp/latex-chat-pdf.") && ProcessInfo.processInfo.environment["HOME"] == root)
        let session = root + "/session", preview = root + "/main.pdf"
        let log = session + "/build.log"
        func record(_ state: String, _ file: String) throws {
            let data = try JSONSerialization.data(withJSONObject: ["state": state, "preview": file])
            try data.write(to: URL(fileURLWithPath: session + "/status.json"))
        }
        func inspect() throws -> [String: Any] { try ManuscriptChatPDF.inspect(path: preview, session: session) }
        rejects { try inspect() }
        for state in ["building", "failed"] {
            try record(state, preview)
            rejects { try inspect() }
        }
        try record("success", root + "/other.pdf")
        rejects { try inspect() }
        try record("success", preview)
        let result = try inspect()
        let serialized = try JSONSerialization.data(withJSONObject: result)
        precondition(String(decoding: serialized, as: UTF8.self).utf16.count <= 6500)
        precondition(result["pages"] as? Int == 4 && result["readablePages"] as? Int == 3, "\(result)")
        precondition(result["noTextPages"] as? [Int] == [2] && result["possibleUnresolvedPages"] as? [Int] == [1])
        precondition((result["firstText"] as? String)?.contains("First paragraph") == true)
        precondition((result["lastText"] as? String)?.contains("Last paragraph") == true)
        let warnings = result["diagnostics"] as! [String]
        precondition(warnings.contains { $0.hasPrefix("Overfull") } && warnings.contains { $0.contains("reference warning") })
        let blank = try ManuscriptChatPDF.read(path: preview, page: 2)
        precondition(blank["hasText"] as? Bool == false)
        let large = try ManuscriptChatPDF.read(path: preview, page: 3)
        precondition(large["truncated"] as? Bool == true && (large["text"] as? String)?.count == 10000)
        rejects { try ManuscriptChatPDF.read(path: preview, page: 0) }
        rejects { try ManuscriptChatPDF.read(path: preview, page: 5) }

        try """
            LaTeX Warning: Citation 'obsolete' on input line 3 undefined
            This is pdfTeX, Version 3
            ["/usr/bin/secret", "--token", "PRIVATE"]
            /Users/example/a path/secret.tex:42: Undefined control sequence \\PRIVATE
            LaTeX Warning: Reference '/secret/PRIVATE' on input line 5 undefined
            Overfull \\hbox (12.5pt too wide) in paragraph at lines 20--21
            Package PRIVATE Warning: @user SECRET \\write18{command}
            """.write(toFile: log, atomically: true, encoding: .utf8)
        let items = ManuscriptChatPDF.diagnostics(session: session)
        precondition(items == ["Undefined control sequence at line 42", "Unresolved reference warning at line 5",
                               "Overfull horizontal box by 12.5 pt at lines 20–21", "LaTeX warning"], "\(items)")
        try FileManager.default.removeItem(atPath: log)
        try FileManager.default.createSymbolicLink(atPath: log, withDestinationPath: preview)
        precondition(ManuscriptChatPDF.diagnostics(session: session).isEmpty)
        let alias = root + "/alias.pdf"
        try FileManager.default.createSymbolicLink(atPath: alias, withDestinationPath: preview)
        rejects { try ManuscriptChatPDF.read(path: alias, page: 1) }
        let bad = root + "/bad.pdf"
        try "plain text".write(toFile: bad, atomically: true, encoding: .utf8)
        rejects { try ManuscriptChatPDF.read(path: bad, page: 1) }
        print("Chat PDF checks passed with isolated TeX input, page bounds, text extraction, diagnostics and redaction.")
    }
}
