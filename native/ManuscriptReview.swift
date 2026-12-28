import Cocoa

/// Fix the destination at preview time, including Unicode boundaries. Moving the
/// cursor, opening a different chapter or editing outside Desk invalidates it.
struct ReviewedSource {
    let file: String
    let text: String
    let range: NSRange
    var passage: String { (text as NSString).substring(with: range) }

    init(_ paper: Manuscript, wholeFile: Bool = false) throws {
        guard !paper.closed, !paper.ui.editor.hasMarkedText() else {
            throw DeskError("Finish typing before reviewing the source.")
        }
        file = paper.current
        text = paper.ui.editor.string
        range = wholeFile ? NSRange(location: 0, length: text.utf16.count) : paper.ui.editor.selectedRange()
        guard Range(range, in: text) != nil else { throw DeskError("Select a complete passage first.") }
    }

    func check(_ paper: Manuscript, checkSelection: Bool) throws {
        guard !paper.closed, paper.current == file, !paper.ui.editor.hasMarkedText(),
              paper.ui.editor.string.utf8.elementsEqual(text.utf8),
              !checkSelection || paper.ui.editor.selectedRange() == range else {
            throw DeskError("The source or selection changed. Review the new text before applying changes.")
        }
        guard try paper.info.read(file).utf8.elementsEqual(paper.saved.utf8) else {
            throw DeskError("The file changed on disk. Refresh your source before trying again.")
        }
    }

    func replacing(with proposal: String) throws -> String {
        let replacement = (text as NSString).replacingCharacters(in: range, with: proposal)
        guard !replacement.utf8.elementsEqual(text.utf8) else { throw DeskError("This version matches the current text.") }
        guard replacement.utf8.count <= 2 * 1024 * 1024, !proposal.utf8.contains(0) else {
            throw DeskError("Only UTF-8 source files up to 2 MB can be applied.")
        }
        return replacement
    }
}

extension Manuscript {
    func toggleHistory() {
        guard !closed, let host = ui.window, host.attachedSheet == nil else { return }
        if history?.isPresented == true { history?.close(); return }
        guard save() else { return }
        do {
            let snapshot = try ReviewedSource(self, wholeFile: true)
            if history == nil { history = DeskHistory(app: app, projectPath: info.manifestFile) }
            history?.onRestore = { [weak self] file, source in
                guard let self, file == snapshot.file else { return }
                self.confirmRestore(snapshot, source)
            }
            history?.present(in: host, currentFile: current)
        } catch { app.failure(error.localizedDescription) }
    }

    private func confirmRestore(_ snapshot: ReviewedSource, _ source: String) {
        guard !closed, history?.isPresented == true, let host = ui.window, host.attachedSheet == nil else { return }
        do {
            try snapshot.check(self, checkSelection: false)
            _ = try snapshot.replacing(with: source)
        } catch { app.failure(error.localizedDescription); return }
        let alert = NSAlert()
        alert.messageText = "Restore “\(snapshot.file)”?"
        alert.informativeText = """
            Replace the contents of this file with the selected version. Other files will stay unchanged. You can undo the restore with ⌘Z. Press ⌘S when you are ready to compile.
            """
        alert.addButton(withTitle: "Restore File")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: host) { [weak self] result in
            guard let self, result == .alertFirstButtonReturn, self.history?.isPresented == true else { return }
            do {
                try self.applyReview(snapshot, proposal: source, restoring: true)
                self.history?.close()
                host.makeFirstResponder(self.ui.editor)
            } catch { self.app.failure(error.localizedDescription) }
        }
    }

    func applyReview(_ original: ReviewedSource, proposal: String, restoring: Bool) throws {
        try original.check(self, checkSelection: !restoring)
        let newText = try original.replacing(with: proposal)
        if !restoring {
            guard history?.isPresented != true, !proposal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DeskError("Return to the editor and review a non-empty suggestion.")
            }
        }
        // The edit follows the same coordinated write and conflict checks as
        // autosave and MCP. Record the exact pre-edit draft even on a fast Apply.
        if dirty && !save(automatically: true) { throw DeskError("Save the current draft before applying changes.") }
        try original.check(self, checkSelection: !restoring)
        let reason = restoring ? "Restore" : "AI edit"
        DeskHistory.capture(app: app, projectPath: info.manifestFile, reason: "Before " + reason,
                            file: try info.url(current).path, data: Data(original.text.utf8))
        try store(newText, file: current, expected: original.text, reason: reason + " · " + current)
        let editor = ui.editor
        editor.breakUndoCoalescing()
        editor.insertText(proposal, replacementRange: original.range)
        editor.undoManager?.setActionName(restoring ? "Restore File" : "AI Edit")
        editor.breakUndoCoalescing()
        let selected = NSRange(location: original.range.location, length: restoring ? 0 : proposal.utf16.count)
        editor.setSelectedRange(selected)
        editor.scrollRangeToVisible(selected)
        saved = newText
        update()
    }

    func toggleChat() {
        guard !closed, let host = ui.window, host.attachedSheet == nil else { return }
        if history?.isPresented == true { history?.close() }
        if chat?.visible == true { chat?.hide(); return }
        assistant?.dismiss()
        if chat == nil { chat = ManuscriptChat(self) }
        chat?.present()
    }

    func toggleAssistant() {
        guard !closed, let host = ui.window, host.attachedSheet == nil else { return }
        if history?.isPresented == true { history?.close() }
        if chat?.busy == true { return }
        chat?.hide()
        if let assistant { assistant.dismiss(); return }
        let writer = ManuscriptAssistant(self)
        assistant = writer
        writer.present()
    }
}
