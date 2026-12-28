import Cocoa
import CryptoKit

extension Manuscript {
    func setSharing(_ enabled: Bool, remember: Bool = true) {
        do {
            if enabled {
                guard !disconnected else { throw DeskError("Reopen the manuscript to reconnect.") }
                if remember { try Data(info.root.utf8).write(to: info.access, options: .atomic) }
                documentId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            } else {
                documentId = ""
                if remember, FileManager.default.fileExists(atPath: info.access.path) {
                    try FileManager.default.removeItem(at: info.access)
                }
            }
        } catch {
            documentId = ""
            app.failure(
                "MCP is off for this window. Could not save the access setting. " + error.localizedDescription)
        }
        ui.mcpEnabled = !documentId.isEmpty
        worker.send(["type": "share", "documentId": documentId])
    }

    func respond(_ event: Payload) {
        guard let key = event["key"] as? Int else { return }
        do {
            guard !documentId.isEmpty, event["documentId"] as? String == documentId,
                let name = event["name"] as? String, let args = event["args"] as? Payload,
                let allowed = event["files"] as? [String], allowed.contains(info.master)
            else {
                throw DeskError("MCP access expired or the main file moved. List documents again.")
            }
            let result = try handle(name, args: args, allowed: allowed)
            worker.send(["type": "reply", "key": key, "result": result])
        } catch {
            worker.send(["type": "reply", "key": key, "error": error.localizedDescription])
        }
    }

    private func handle(_ name: String, args: Payload, allowed: [String]) throws -> Payload {
        let file = args["path"] as? String ?? current
        let active = file == current
        let selection = ui.editor.selectedRange()
        let status: Payload = [
            "state": state, "upToDate": state == "success", "unsaved": dirty,
            "queued": pending, "build": buildResult, "documentId": documentId,
        ]
        switch name {
        case "list_documents":
            return [
                "documentId": documentId, "title": info.name, "projectId": info.stableId ?? info.id,
                "root": info.root, "previousRoots": info.previousRoots ?? [],
                "master": info.master, "files": allowed, "activeSource": current, "lastFocused": lastFocused,
                "lastActive": app.documents.values.allSatisfy { $0.lastFocused <= lastFocused },
                "focused": ui.window?.isKeyWindow ?? false, "selectionLength": selection.length,
                "unsaved": dirty, "pdfState": state,
            ]
        case "pdf_status": return status
        case "read_pdf":
            guard let page = args["page"] as? Int, let result = ui.pdfText(page: page) else {
                throw DeskError("No such preview page. Check pdf_status and page number.")
            }
            return [
                "page": page, "pageCount": result.pages, "text": String(result.text.prefix(40000)),
                "pdfState": state,
            ]
        case "build_pdf":
            try requireSaved()
            if !building { build() }
            return ["state": state, "documentId": documentId]
        default: break
        }
        guard allowed.contains(file) else { throw DeskError("Choose an exact source path from list_documents.") }
        if name == "show_source", let line = args["line"] as? Int {
            if !active { try requireSaved() }
            let source = (active ? ui.editor.string : try info.read(file)) as NSString
            var start = 0
            var row = 1
            while start < source.length && row < line {
                source.getLineStart(nil, end: &start, contentsEnd: nil, for: NSRange(location: start, length: 0))
                row += 1
            }
            guard row == line else { throw DeskError("Line past end of file.") }
            var column = 1
            var length = 0
            if let select = args["select"] as? String {
                let span = source.lineRange(for: NSRange(location: start, length: 0))
                let part = source.substring(with: span) as NSString
                let found = part.range(of: select, options: .literal)
                guard found.location != NSNotFound,
                    part.range(of: select, options: [.literal, .backwards]) == found
                else {
                    throw DeskError("Choose a unique passage on that line.")
                }
                column = found.location + 1
                length = found.length
            }
            try reveal(file, line: line, column: column, length: length)
            ui.window?.makeKeyAndOrderFront(nil)
            return ["path": file, "line": line]
        }
        let disk = try info.read(file)
        let text = active ? ui.editor.string : disk
        let revision = token(file, text)
        let selectionId = token(file, revision + ":" + NSStringFromRange(selection))
        if name == "read_source" {
            let lines = text.components(separatedBy: "\n")
            let first = (args["startLine"] as? Int ?? 1) - 1
            guard lines.indices.contains(first) else { throw DeskError("Start line past end of source.") }
            let end = min(first + (args["maxLines"] as? Int ?? 240), lines.count)
            var result: Payload = [
                "path": file, "revision": revision, "text": lines[first..<end].joined(separator: "\n"),
                "startLine": first + 1, "endLine": end, "lineCount": lines.count, "unsaved": active && dirty,
                "diskChanged": active && !disk.utf8.elementsEqual(saved.utf8),
            ]
            if end < lines.count { result["nextLine"] = end + 1 }
            if active {
                let ns = text as NSString
                result["cursorLine"] = ns.substring(to: selection.location).components(separatedBy: "\n").count
                result["selection"] = ns.substring(with: selection)
                if selection.length > 0 { result["selectionId"] = selectionId }
            }
            return result
        }
        try requireSaved()
        guard args["revision"] as? String == revision, text.utf8.elementsEqual(disk.utf8) else {
            throw DeskError("Source changed. Read it again and review the new revision before editing.")
        }
        let replacement: String
        let count: Int
        if name == "edit_selection", let new = args["newText"] as? String {
            guard active, selection.length > 0, args["selectionId"] as? String == selectionId,
                app.documents.values.allSatisfy({ $0.lastFocused <= lastFocused })
            else {
                throw DeskError("The active file or selection changed. Read the selection again.")
            }
            replacement = (text as NSString).replacingCharacters(in: selection, with: new)
            count = 1
        } else if name == "edit_source", let edits = args["edits"] as? [[String: String]] {
            replacement = try Self.apply(edits, to: text)
            count = edits.count
        } else {
            throw DeskError("Unknown operation.")
        }
        guard !replacement.utf8.elementsEqual(text.utf8) else { throw DeskError("No change requested.") }
        try store(replacement, file: file, expected: disk, reason: "MCP edit · " + file)
        if active {
            let position = selection.location
            let replaced = name == "edit_selection" ? selection : NSRange(location: 0, length: text.utf16.count)
            let insertion = name == "edit_selection" ? args["newText"] as? String ?? "" : replacement
            ui.editor.breakUndoCoalescing()
            ui.editor.insertText(insertion, replacementRange: replaced)
            ui.editor.undoManager?.setActionName("MCP Edit")
            let cursor = min(position, replacement.utf16.count)
            let insertedLength = name == "edit_selection" ? insertion.utf16.count : 0
            ui.editor.setSelectedRange(NSRange(location: cursor, length: insertedLength))
            ui.editor.scrollRangeToVisible(ui.editor.selectedRange())
            saved = replacement
        }
        if args["build"] as? Bool ?? true { build() }
        update()
        return [
            "path": file, "saved": true, "edits": count, "revision": token(file, replacement),
            "pdfState": state, "queued": pending,
        ]
    }

    private func requireSaved() throws {
        guard !dirty, !ui.editor.hasMarkedText(), ui.window?.attachedSheet == nil, NSApp.modalWindow == nil else {
            throw DeskError("Finish the dialog or save your edits in LaTeX Desk first. No changes made.")
        }
        guard try info.read(current).utf8.elementsEqual(saved.utf8) else {
            checkDisk()
            throw DeskError("External changes detected. Read the updated file before continuing.")
        }
    }

    private func token(_ file: String, _ text: String) -> String {
        let bytes = Data((documentId + "\0" + file + "\0" + text).utf8)
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func apply(_ edits: [[String: String]], to text: String) throws -> String {
        let source = text as NSString
        var ranges: [(NSRange, String)] = []
        for edit in edits {
            guard let old = edit["oldText"], !old.isEmpty, let new = edit["newText"] else {
                throw DeskError("Use a nonempty oldText and supply newText.")
            }
            let match = source.range(of: old, options: .literal)
            guard match.location != NSNotFound else {
                throw DeskError("Original passage not found. Re-read the source.")
            }
            let rest = NSRange(location: match.location + 1, length: source.length - match.location - 1)
            guard source.range(of: old, options: .literal, range: rest).location == NSNotFound else {
                throw DeskError("Passage occurs more than once. Include more context.")
            }
            if ranges.contains(where: { NSIntersectionRange($0.0, match).length > 0 }) {
                throw DeskError("Replacements overlap. Combine them into one change.")
            }
            ranges.append((match, new))
        }
        let result = NSMutableString(string: text)
        for (range, new) in ranges.sorted(by: { $0.0.location > $1.0.location }) {
            result.replaceCharacters(in: range, with: new)
        }
        return result as String
    }
}
