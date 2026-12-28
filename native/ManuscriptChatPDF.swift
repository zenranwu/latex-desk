import Darwin
import Foundation
import PDFKit

/// Text checks for a preview chosen by the manuscript controller. The caller
/// associates a successful build with the current project and edit revision.
/// Each request owns its PDFDocument, independent of the PDFKit view on screen.
struct ManuscriptChatPDF {
    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    private static let unavailable = Failure("The preview is unavailable. Build a new PDF first.")
    private static let scope = "Extracted text only. Page layout and figures were not visually assessed."
    private static let sampleLimit = 400
    private static let flagLimit = 24

    /// Read a stable, bounded regular file through a single descriptor. In
    /// particular, a project cannot redirect the preview through a link or FIFO.
    private static func data(_ path: String, limit: Int, tail: Bool = false) throws -> Data {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw unavailable }
        let fd = Darwin.open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { throw unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0,
              info.st_nlink == 1 else { throw unavailable }
        if info.st_size > limit {
            guard tail else { throw Failure("This file exceeds the assistant’s inspection limit.") }
            try handle.seek(toOffset: UInt64(info.st_size) - UInt64(limit))
        }
        var after = stat()
        guard let result = try handle.read(upToCount: limit), result.count == min(info.st_size, off_t(limit)),
              fstat(fd, &after) == 0, after.st_size == info.st_size,
              after.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec else { throw unavailable }
        return result
    }

    private static func document(_ path: String) throws -> PDFDocument {
        guard (path as NSString).pathExtension.lowercased() == "pdf" else { throw unavailable }
        let bytes = try data(path, limit: 256 * 1024 * 1024)
        guard bytes.starts(with: "%PDF-".utf8), bytes.suffix(4096).range(of: Data("%%EOF".utf8)) != nil,
              let pdf = PDFDocument(data: bytes), !pdf.isLocked, pdf.allowsCopying, pdf.pageCount > 0 else {
            throw Failure("The preview is damaged, locked or does not allow text extraction.")
        }
        return pdf
    }

    private static func text(in document: PDFDocument, at index: Int) throws -> String {
        guard let page = document.page(at: index) else { throw Failure("A PDF page could not be opened.") }
        return (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func read(path: String, page: Int) throws -> [String: Any] {
        let pdf = try document(path)
        guard page >= 1, page <= pdf.pageCount else {
            throw Failure("Choose a page between 1 and \(pdf.pageCount).")
        }
        let text = try text(in: pdf, at: page - 1)
        return ["pages": pdf.pageCount, "page": page, "text": String(text.prefix(10_000)),
                "truncated": text.count > 10_000, "hasText": !text.isEmpty, "scope": scope]
    }

    static func inspect(path: String, session: String) throws -> [String: Any] {
        let status = session + "/status.json"
        let state = try data(status, limit: 1024 * 1024)
        guard let record = try? JSONSerialization.jsonObject(with: state) as? [String: Any],
              record["state"] as? String == "success", record["preview"] as? String == path else {
            throw unavailable
        }
        let pdf = try document(path)
        let pages = pdf.pageCount, sampled = min(pages, sampleLimit)
        var noText = [Int](), unresolved = [Int](), encoding = [Int]()
        var first = "", last = ""
        // Sample very long PDFs evenly, always including the first and last pages.
        for n in 0..<sampled {
            let index = sampled == pages ? n : n * (pages - 1) / (sampled - 1)
            try autoreleasepool {
                let text = try text(in: pdf, at: index)
                if text.isEmpty { noText.append(index + 1) }
                if text.contains("??") || text.contains("? ?") { unresolved.append(index + 1) }
                if text.contains("\u{fffd}") { encoding.append(index + 1) }
                if index == 0 { first = String(text.prefix(1450)) }
                if index == pages - 1 {
                    last = pages == 1 ? String(text.dropFirst(first.count).suffix(1450)) : String(text.suffix(1450))
                }
            }
        }
        var result: [String: Any] = [
            "scope": scope, "pages": pages, "sampledPages": sampled, "allPagesChecked": pages == sampled,
            "readablePages": sampled - noText.count, "noTextPages": Array(noText.prefix(flagLimit)),
            "possibleUnresolvedPages": Array(unresolved.prefix(flagLimit)), "possibleUnresolvedCount": unresolved.count,
            "replacementCharacterPages": Array(encoding.prefix(flagLimit)), "pageListLimit": flagLimit,
            "diagnostics": diagnostics(session: session)
        ]
        guard try data(status, limit: 1024 * 1024) == state else { throw unavailable }
        // Budget the encoded result, including JSON escapes and warning strings.
        var limit = 1450
        repeat {
            result["firstText"] = String(first.prefix(limit))
            result["lastText"] = String(last.suffix(limit))
            let encoded = try JSONSerialization.data(withJSONObject: result)
            if String(decoding: encoded, as: UTF8.self).utf16.count <= 6500 || limit == 0 { return result }
            limit /= 2
        } while true
    }

    // Only static classifications and bounded numeric locations can leave the
    // log parser. Even a warning can contain a command, path or source fragment.
    private static let location = try! NSRegularExpression(
        pattern: #"\b(?:at lines?|on input line)\s+([0-9]{1,7})(?:--([0-9]{1,7}))?\b"#)
    private static let fileError = try! NSRegularExpression(
        pattern: #"\.(?:tex|sty|cls|bib|ltx):([0-9]{1,7}):"#)
    private static let excess = try! NSRegularExpression(pattern: #"\(([0-9]{1,6}(?:\.[0-9]{1,6})?)pt "#)

    private static func classify(_ line: String) -> String? {
        let s = line as NSString
        let whole = NSRange(location: 0, length: s.length)
        let category: String
        var suffix = ""
        if line.hasPrefix("overfull \\hbox") || line.hasPrefix("overfull \\vbox") {
            category = line.hasPrefix("overfull \\hbox") ? "Overfull horizontal box" : "Overfull vertical box"
            if let hit = excess.firstMatch(in: line, range: whole) {
                suffix = " by " + s.substring(with: hit.range(at: 1)) + " pt"
            }
        } else if line.hasPrefix("underfull \\hbox") || line.hasPrefix("underfull \\vbox") {
            category = "Underfull box"
        } else if line.hasPrefix("missing character:") {
            category = "Missing character in the selected font"
        } else if line.hasPrefix("! ") || fileError.firstMatch(in: line, range: whole) != nil {
            if line.contains("undefined control sequence") { category = "Undefined control sequence" }
            else if line.contains("not found") { category = "Missing TeX input" }
            else if line.contains("missing $") { category = "Missing math delimiter" }
            else if line.contains("runaway argument") { category = "Runaway argument" }
            else { category = "TeX compilation error" }
        } else if line.hasPrefix("latex warning:") || line.hasPrefix("latex font warning:")
            || line.hasPrefix("warning--") || line.hasPrefix("pdftex warning")
            || line.hasPrefix("latexmk: warning") || line.hasPrefix("warn - ")
            || ((line.hasPrefix("package ") || line.hasPrefix("class ")) && line.contains(" warning:")) {
            if line.contains("citation") || line.contains("bibliography") || line.contains("biber") {
                category = "Citation or bibliography warning"
            } else if line.contains("undefined") || line.contains("reference") {
                category = "Unresolved reference warning"
            } else if line.contains("multiply defined") || line.contains("multiply-defined") {
                category = "Duplicate label warning"
            } else if line.contains("rerun") || line.contains("label(s) may have changed") {
                category = "Another compilation pass requested"
            } else if line.contains("font") {
                category = "Font warning"
            } else {
                category = "LaTeX warning"
            }
        } else { return nil }
        if let hit = location.firstMatch(in: line, range: whole) ?? fileError.firstMatch(in: line, range: whole) {
            if hit.numberOfRanges > 2, hit.range(at: 2).location != NSNotFound {
                suffix += " at lines \(s.substring(with: hit.range(at: 1)))–\(s.substring(with: hit.range(at: 2)))"
            } else {
                suffix += " at line " + s.substring(with: hit.range(at: 1))
            }
        }
        return category + suffix
    }

    static func diagnostics(session: String) -> [String] {
        guard let bytes = try? data(session + "/build.log", limit: 1024 * 1024, tail: true) else { return [] }
        let log = String(decoding: bytes, as: UTF8.self)
        var issues = [String](), seen = Set<String>()
        // Each build truncates build.log. Within latexmk, old passes may carry
        // unresolved references which are fixed by the final pass.
        for raw in log.split(whereSeparator: \.isNewline).reversed() {
            let line = raw.prefix(2048).trimmingCharacters(in: .whitespaces).lowercased()
            if line.hasPrefix("this is ") && line.contains("tex, version") { break }
            guard let issue = classify(line), seen.insert(issue).inserted else { continue }
            issues.append(issue)
            if issues.count == 16 { break }
        }
        return issues.reversed()
    }
}
