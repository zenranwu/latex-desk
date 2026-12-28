import Cocoa
import CryptoKit

private extension WritingAISettings {
    var route: String {
        switch provider {
        case .codex: return "Codex · ChatGPT"
        case .api: return "https://api.openai.com/v1/responses"
        case .compatible(let url, let format): return url.absoluteString + " · " + format
        }
    }
    var identity: String { [title, route, model].joined(separator: "\n") }

    func accessKey(for paper: Manuscript) -> String {
        let url = URL(fileURLWithPath: paper.info.project)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let device = (attrs?[.systemNumber] as? NSNumber)?.stringValue ?? ""
        let inode = (attrs?[.systemFileNumber] as? NSNumber)?.stringValue ?? ""
        let directory = [paper.info.project, device, inode].joined(separator: "\n")
        let digest = SHA256.hash(data: Data((directory + "\n" + identity).utf8))
        return "LaTeXDesk.ProjectChat." + digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// One in-memory conversation per editor tab. A different destination starts
/// a fresh conversation, even when both services run on the same host.
final class ManuscriptChat {
    private weak var paper: Manuscript?
    let view = WritingChatView(frame: .zero)
    var makeWriter: () -> CodexWriter = { CodexWriter() }
    private var settings: WritingAISettings?
    private var grant: String?
    private var history = [Payload]()
    private var turn: ManuscriptChatTurn?
    private var undo: ManuscriptWorkspace?
    private var writer: CodexWriter?
    private var ticket = 0
    private var waitingBuild: Int?
    private var pending: Pending?
    private(set) var pendingID: String?
    private(set) var busy = false
    var visible: Bool { view.superview != nil }

    private enum Pending {
        case batch([Payload])
        case selection(ReviewedSource, String)
    }

    init(_ manuscript: Manuscript) {
        paper = manuscript
        view.onClose = { [weak self] in self?.hide() }
        view.onStop = { [weak self] in self?.stop() }
        view.onReset = { [weak self] in self?.reset() }
        view.onSettings = { [weak self] in self?.configure() }
        view.onRevoke = { [weak self] in self?.revoke() }
        view.onUndo = { [weak self] in self?.restore() }
        view.onSend = { [weak self] in self?.send($0, selection: $1, automatic: $2) }
        view.onQuickEdit = { [weak self] in self?.quickEdit($0) }
        view.onSelectionEdit = { [weak self] text in
            guard let self, case .selection(let original, _) = self.pending else { return }
            self.pending = .selection(original, text)
        }
        view.onSelectionDiff = { [weak self] before, after, complete in
            guard let app = self?.paper?.app else { complete(nil); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let diff = try? ManuscriptAssistant.diff(app, before: before, after: after)
                DispatchQueue.main.async { complete(diff) }
            }
        }
        view.onApply = { [weak self] in self?.apply($0) }
        view.onDiscard = { [weak self] in self?.finish("Discarded the proposed changes.") }
    }

    func present() {
        guard let paper, !paper.closed else { return }
        if !visible { paper.ui.showAssistant(view) }
        refresh()
        view.focus()
    }

    func hide() {
        guard visible else { return }
        view.removeFromSuperview()
        paper?.ui.showAssistant(nil)
    }

    func refresh() {
        if !busy {
            let chosen = try? WritingAISettings.current()
            if settings?.identity != chosen?.identity { reset() }
            settings = chosen
        }
        view.configure(service: settings?.title ?? "Choose service", destination: settings?.destination ?? "",
                       selection: paper?.current)
        selectionChanged()
    }

    // Selection changes update the local controls only. Snapshot the source
    // and contact the selected service only on an explicit action.
    func selectionChanged() {
        guard visible, let editor = paper?.ui.editor else { return }
        let range = editor.selectedRange()
        guard editor.selectedRanges.count == 1, !editor.hasMarkedText(), range.length > 0,
              let text = editor.textStorage?.mutableString, NSMaxRange(range) <= text.length,
              text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted,
                                    options: [], range: range).location != NSNotFound else {
            view.setSelectionLength(0)
            return
        }
        view.setSelectionLength(text.substring(with: range).count)
    }

    private func quickEdit(_ task: String) {
        guard !busy, visible, let paper, !paper.closed, paper.assistant == nil,
              paper.history?.isPresented != true, let host = paper.ui.window, host.attachedSheet == nil else { return }
        if task == "Custom" {
            view.beginCustomEdit()
            return
        }
        guard let prompt = ManuscriptAssistant.presets[task] else { return }
        begin()
        do {
            try verify()
            guard let settings else { throw DeskError("Choose an AI service first.") }
            try selectedText(prompt, settings, paper, label: task + " selection")
        } catch { finish(error.localizedDescription) }
    }

    private func reset() {
        guard !busy else { return }
        history.removeAll()
        view.clear()
        view.setAutomatic(false)
        view.focus()
    }

    private func configure() {
        guard !busy, let window = paper?.ui.window else { return }
        WritingAISettings.present(on: window) { [weak self] in self?.refresh() }
    }

    private func revoke() {
        guard let paper, let settings else { return }
        if busy { stop() }
        WritingAISettings.preferences.removeObject(forKey: settings.accessKey(for: paper))
        reset()
        view.setStatus("Project access removed for this service.")
    }

    private func verify() throws {
        guard let paper, !paper.closed, let settings,
              try WritingAISettings.current().identity == settings.identity else {
            throw DeskError("The service changed. Check the destination before sending again.")
        }
        if let grant, grant != settings.accessKey(for: paper) || !WritingAISettings.preferences.bool(forKey: grant) {
            throw DeskError("Project access changed. Send again to review access.")
        }
    }

    private func begin() {
        busy = true
        ticket += 1
        view.setBusy(true)
        view.setStatus("")
    }

    private func finish(_ message: String = "") {
        ticket += 1
        writer?.cancel()
        writer = nil
        turn = nil
        grant = nil
        waitingBuild = nil
        pendingID = nil
        pending = nil
        busy = false
        view.setReviewPending(false)
        view.setBusy(false)
        view.setUndoAvailable(undo?.canRestore == true)
        refresh()
        view.setStatus(message)
        if visible && paper?.closed == false { view.focus() }
    }

    func stop() {
        guard busy else { return }
        if let paper, !paper.closed, waitingBuild == paper.buildNumber, paper.building {
            paper.worker.send(["type":"stop"])
        }
        finish(turn?.workspace.canRestore == true ? "Stopped. Applied edits can be undone." : "Stopped.")
    }

    private func send(_ prompt: String, selection: Bool, automatic: Bool) {
        guard !busy, let paper, !paper.closed, let window = paper.ui.window, window.attachedSheet == nil else { return }
        begin()
        do {
            try verify()
            guard let settings, !prompt.isEmpty, prompt.utf8.count <= 16000 else {
                throw DeskError("Enter a request of up to 16 KB.")
            }
            if selection {
                try selectedText(prompt, settings, paper)
                return
            }
            let home = NSHomeDirectory()
            let broad = ["/", home, home + "/Documents", home + "/Downloads", home + "/Desktop", home + "/Library"]
            guard !broad.contains(paper.info.project) else {
                throw DeskError("Use a dedicated project folder for Project chat, or choose Selection to send only an excerpt.")
            }
            let key = settings.accessKey(for: paper)
            if WritingAISettings.preferences.bool(forKey: key) {
                startProject(prompt, settings, key, automatic)
                return
            }
            let panel = NSAlert()
            panel.messageText = "Allow \(settings.title) to read this project?"
            panel.informativeText = """
            \(paper.info.project)

            \(settings.route) \(settings.model)

            This sends your instructions, project file names, relevant source and project text files, build diagnostics and extracted PDF text on demand. One task may make several requests and use your plan or API credits.

            \(automatic ? "Auto is on. Edits will be applied and compiled automatically." : "Review changes together before applying and compiling.") You can forget access from the chat menu.
            """
            panel.addButton(withTitle: "Allow for This Project")
            panel.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            let id = ticket
            panel.beginSheetModal(for: window) { [weak self] choice in
                guard let self, self.ticket == id else { return }
                guard choice == .alertFirstButtonReturn, self.paper?.closed == false,
                      let paper = self.paper, key == settings.accessKey(for: paper),
                      (try? WritingAISettings.current().identity) == settings.identity else {
                    self.finish("No project data sent.")
                    self.view.setDraft(prompt)
                    return
                }
                WritingAISettings.preferences.set(true, forKey: key)
                self.startProject(prompt, settings, key, automatic)
            }
        } catch {
            finish(error.localizedDescription)
            view.setDraft(prompt)
        }
    }

    private func startProject(_ prompt: String, _ settings: WritingAISettings, _ key: String, _ automatic: Bool) {
        grant = key
        do {
            try verify()
            guard let paper, paper.save(automatically:true) else { throw DeskError("Save your changes before asking about the project.") }
            let task = try ManuscriptChatTurn(paper, settings: settings, prompt: prompt, automatic: automatic, history: history)
            turn = task
            view.addUser(prompt)
            view.addActivity("Read " + paper.info.master)
            step()
        } catch {
            finish(error.localizedDescription)
            view.setDraft(prompt)
        }
    }

    private func selectedText(_ prompt: String, _ settings: WritingAISettings, _ paper: Manuscript, label: String? = nil) throws {
        let selection = try ReviewedSource(paper)
        guard paper.ui.editor.selectedRanges.count == 1,
              !selection.passage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DeskError("Select a passage or choose Project for a whole-project request.")
        }
        try selection.check(paper, checkSelection: true)
        let request = try ManuscriptAssistant.request(instruction: prompt, passage: selection.passage)
        view.addUser(label ?? prompt)
        view.setStatus("Revising the selection…")
        let id = ticket, client = makeWriter()
        writer = client
        client.generate(provider: settings.provider, model: settings.model,
                        instructions: ManuscriptAssistant.directions, input: request) { [weak self] result in
            guard let self, self.ticket == id, let paper = self.paper else { return }
            self.writer = nil
            do {
                try self.verify()
                let text = try result.get()
                try selection.check(paper, checkSelection: true)
                _ = try selection.replacing(with: text)
                let reviewID = UUID().uuidString
                self.pendingID = reviewID
                self.pending = .selection(selection, text)
                self.view.setBusy(false)
                self.view.setStatus("")
                self.view.setSelectionProposal(text, original: selection.passage, id: reviewID)
            } catch { self.finish(error.localizedDescription) }
        }
    }

    private func step() {
        guard let turn else { return }
        do {
            try verify()
            let input = try turn.input()
            let id = ticket, client = makeWriter()
            writer = client
            view.setStatus("\(turn.settings.title) is working · Step \(turn.steps) of 14")
            client.projectStep(provider: turn.settings.provider, model: turn.settings.model,
                               instructions: ManuscriptChatTurn.directions, input: input) { [weak self] result in
                guard let self, self.ticket == id else { return }
                self.writer = nil
                do {
                    try self.verify()
                    let text = try result.get()
                    do { try self.run(ManuscriptChatTurn.parse(text)) }
                    catch {
                        guard turn.corrections < 2, turn.remaining > 0 else { throw error }
                        turn.corrections += 1
                        turn.record(["action":"error", "reason":error.localizedDescription])
                        self.view.addActivity("Retrying · " + error.localizedDescription)
                        self.step()
                    }
                } catch { self.finish(error.localizedDescription) }
            }
        } catch { finish(error.localizedDescription) }
    }

    private func run(_ request: Payload) throws {
        guard let turn, let paper else { return }
        switch request["action"] as? String {
        case "read": view.addActivity(try turn.read(request))
        case "search": view.addActivity(try turn.search(request))
        case "edit":
            guard turn.batches < 3, turn.builds < 4, let edits = request["edits"] as? [Payload] else {
                throw DeskError("Missing edit list or reached the batch limit. Summarize remaining work.")
            }
            let preview = try turn.workspace.preview(edits)
            let title = String((request["summary"] as? String ?? "Proposed changes").prefix(300))
            propose(edits, title: title, text: preview)
            return
        case "build":
            guard turn.builds < 4 else { throw DeskError("Reached the build limit. Summarize remaining work.") }
            try ensureCompiler(paper)
            build(paper)
            return
        case "pdf":
            guard let page = request["page"] as? Int, turn.checkedBuild == paper.buildNumber, paper.state == "success" else {
                throw DeskError("Build successfully first, then request a page number.")
            }
            inspect(paper, page: page)
            return
        case "done":
            guard let answer = request["answer"] as? String, !answer.isEmpty, answer.utf8.count <= 32000 else {
                throw DeskError("Return a concise answer.")
            }
            view.addAssistant(answer)
            history.append(["request":String(turn.prompt.prefix(600)), "answer":String(answer.prefix(1200)),
                            "modified":turn.workspace.changedFiles])
            history = Array(history.suffix(4))
            finish()
            return
        default: throw DeskError("Use a single read, search, edit, build, pdf or done action.")
        }
        step()
    }

    private func propose(_ edits: [Payload], title: String, text: String) {
        let id = UUID().uuidString
        pendingID = id
        pending = .batch(edits)
        view.addProposal(id:id, title:title, text:text)
        if turn?.automatic == true {
            apply(id)
        } else {
            view.setBusy(false)
            view.setReviewPending(true)
            let files = Set(edits.compactMap { $0["path"] as? String }).count
            let count = edits.count == 1 ? "1 change" : "\(edits.count) changes"
            view.setStatus(count + (files == 1 ? " in 1 file" : " across \(files) files"))
        }
    }

    private func apply(_ id: String) {
        guard let paper, pendingID == id, let change = pending else { return }
        do {
            try verify()
            switch change {
            case .selection(let snapshot, let replacement):
                // Leave an edited suggestion available to copy if the source
                // changed during review. Never retarget it to a new selection.
                do { try paper.applyReview(snapshot, proposal: replacement, restoring: false) }
                catch { view.setStatus(error.localizedDescription); return }
                view.addAssistant(replacement)
                view.addActivity("Applied to " + snapshot.file)
                finish()
                if visible { paper.ui.window?.makeFirstResponder(paper.ui.editor) }
            case .batch(let edits):
                guard let turn else { throw DeskError("This proposal has expired.") }
                pendingID = nil
                pending = nil
                view.setReviewPending(false)
                view.setBusy(true)
                try ensureCompiler(paper)
                let changed = try turn.workspace.apply(edits)
                turn.batches += 1
                undo = turn.workspace
                turn.record(["action":"edit", "applied":changed, "rereadBeforeFurtherEdits":true])
                view.addActivity("Applied · " + changed.joined(separator:", "))
                build(paper)
            }
        } catch { finish(error.localizedDescription) }
    }

    private func restore() {
        guard !busy, let paper, let undo else { return }
        do {
            try ensureCompiler(paper)
            let paths = try undo.restore()
            history.removeAll()
            self.undo = nil
            view.addActivity("Restored · " + paths.joined(separator:", "))
            begin()
            build(paper)
        } catch { view.setStatus(error.localizedDescription) }
    }

    private func ensureCompiler(_ paper: Manuscript) throws {
        guard !paper.closed, !paper.disconnected, !paper.building, !paper.dirty, !paper.ui.editor.hasMarkedText() else {
            throw DeskError("Finish the current edit or build before applying project changes.")
        }
    }

    private func build(_ paper: Manuscript) {
        turn?.builds += 1
        turn?.checkedBuild = nil
        view.setStatus("Compiling " + paper.info.master + "…")
        paper.build(forChat:true)
        waitingBuild = paper.buildNumber
        let id = ticket, number = paper.buildNumber
        DispatchQueue.main.asyncAfter(deadline:.now() + 180) { [weak self] in
            guard let self, self.ticket == id, self.waitingBuild == number else { return }
            self.stop()
            self.view.setStatus("Build timed out. No PDF checked.")
        }
    }

    func buildFinished() {
        guard let paper, let number = waitingBuild else { return }
        waitingBuild = nil
        guard number == paper.buildNumber, !paper.building, !paper.outdated, !paper.dirty, !paper.disconnected else {
            finish("The build was interrupted or the source changed. No PDF checked.")
            return
        }
        guard paper.state == "success" else {
            let diagnostics = ManuscriptChatPDF.diagnostics(session:paper.info.session)
            view.addActivity("Build failed · No PDF checked")
            guard let turn else { finish("Restored the files. Check the build log."); return }
            turn.record(["action":"build", "state":"failed", "diagnostics":diagnostics, "pdfChecked":false])
            step()
            return
        }
        inspect(paper, page:nil)
    }

    private func inspect(_ paper: Manuscript, page: Int?) {
        let id = ticket, number = paper.buildNumber, path = paper.info.preview, session = paper.info.session
        view.setStatus("Checking PDF text…")
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let result = Result { () throws -> Payload in
                if let page { return try ManuscriptChatPDF.read(path:path, page:page) }
                return try ManuscriptChatPDF.inspect(path:path, session:session)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.ticket == id, let paper = self.paper else { return }
                guard paper.state == "success", paper.buildNumber == number else {
                    self.finish("The source or build changed. PDF results discarded.")
                    return
                }
                switch result {
                case .success(let pdf):
                    if let page {
                        self.view.addActivity("Read PDF page \(page)")
                        self.turn?.record(["action":"pdf", "result":pdf])
                    } else {
                        let pages = pdf["sampledPages"] as? Int ?? 0
                        let count = pdf["pages"] as? Int ?? 0
                        self.view.addActivity("Compiled · Checked PDF text on \(pages) of \(count) pages")
                        self.turn?.checkedBuild = number
                        self.turn?.record(["action":"build", "state":"success", "pdfChecked":true, "pdf":pdf])
                    }
                case .failure:
                    self.view.addActivity("Compiled · Could not check PDF text")
                    self.turn?.record(["action":page == nil ? "build" : "pdf", "state":"success",
                                       "pdfChecked":false, "error":"PDF text unavailable."])
                }
                if self.turn == nil { self.finish() } else { self.step() }
            }
        }
    }
}
