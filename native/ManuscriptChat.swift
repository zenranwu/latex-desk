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
    // A tab may override its model, never its endpoint or credentials. The
    // saved service must still match before each request or continuation.
    private var savedIdentity: String?
    private var effort: String?
    private var multiAgent = false
    private var canUseMultiAgent: Bool {
        guard let settings else { return false }
        return CodexWriter.supportsMultiAgent(settings.provider, model: settings.model)
    }
    private var modelLookup: CodexWriter?
    private var availableModels = [String]()
    private var grant: String?
    private var history = [Payload]()
    private var turn: ManuscriptChatTurn?
    private var undo: ManuscriptWorkspace?
    private var writer: CodexWriter?
    private var requestTimer: Timer?
    private var ticket = 0
    private var waitingBuild: Int?
    private var pending: Pending?
    private enum Checkpoint {
        case project(String?)
        case selection(ReviewedSource, String, shortening: Bool)
    }
    private var inflight: Checkpoint?
    private var paused: Checkpoint?
    var canContinue: Bool { paused != nil }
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
        view.onPause = { [weak self] in self?.pauseRequest() }
        view.onContinue = { [weak self] in self?.resume() }
        view.onModels = { [weak self] in self?.listModels() }
        view.onModel = { [weak self] model in self?.chooseModel(model) }
        view.onMultiAgent = { [weak self] enabled in
            guard let self, !self.busy, self.canUseMultiAgent else { return }
            self.multiAgent = enabled
            self.view.setMultiAgent(available: true, enabled: enabled)
        }
        view.onEffort = { [weak self] value in
            guard let self, !self.busy, value.map({ self.efforts.contains($0) }) ?? true else { return }
            self.effort = value
        }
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
        cancelModelLookup()
        view.cancelDictation()
        view.removeFromSuperview()
        paper?.ui.showAssistant(nil)
    }

    func refresh() {
        if !busy {
            let chosen = try? WritingAISettings.current()
            if savedIdentity != chosen?.identity {
                savedIdentity = chosen?.identity
                settings = chosen
                clearForModelChange()
            }
        }
        view.configure(service: settings?.title ?? "Choose service", destination: settings?.destination ?? "",
                       selection: paper?.current)
        view.setModel(settings?.model ?? "", efforts: efforts, selected: effort)
        view.setMultiAgent(available: canUseMultiAgent, enabled: multiAgent)
        selectionChanged()
    }

    private var efforts: [String] {
        guard let settings else { return [] }
        switch settings.provider {
        case .codex: return []
        case .api: return WritingModelOptions.efforts(settings.model)
        case .compatible(let url, let format):
            return WritingModelOptions.customEfforts(settings.model, format: format, host: url.host)
        }
    }

    private func clearForModelChange() {
        cancelModelLookup()
        effort = nil
        reset(keepingDraft: true)
    }

    private func cancelModelLookup() {
        modelLookup?.cancel()
        modelLookup = nil
        availableModels.removeAll()
        view.setLoadingModels(false)
    }

    private func listModels() {
        guard visible, !busy, modelLookup == nil, let settings else { return }
        guard (try? WritingAISettings.current().identity) == savedIdentity else { refresh(); return }
        guard CodexWriter.modelsURL(for: settings.provider) != nil else { configure(); return }
        let lookup = makeWriter()
        modelLookup = lookup
        view.setLoadingModels(true)
        lookup.listModels(for: settings.provider) { [weak self] result in
            guard let self, self.modelLookup === lookup else { return }
            self.cancelModelLookup()
            guard self.visible, !self.busy, self.settings?.identity == settings.identity,
                  (try? WritingAISettings.current().identity) == self.savedIdentity else { return }
            switch result {
            case .success(let items):
                self.availableModels = WritingModelOptions.menuOrder(items, current: settings.model)
                self.view.setStatus("")
                self.view.showModels(self.availableModels)
            case .failure(let error):
                self.view.setStatus(error.localizedDescription + " You can enter an ID in AI Writing settings.")
            }
        }
    }

    private func chooseModel(_ name: String) {
        guard !busy, visible, let old = settings, name != old.model, availableModels.contains(name),
              (try? WritingAISettings.current().identity) == savedIdentity else { return }
        let host = old.destination.components(separatedBy: " · ").first ?? old.title
        settings = WritingAISettings(provider: old.provider, model: name, title: old.title,
                                     destination: host + " · " + name)
        clearForModelChange()
        refresh()
        view.setStatus("New chat on this tab · " + name)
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
        begin()
        do {
            try verify()
            guard let settings else { throw DeskError("Choose an AI service first.") }
            try selectedText(task, settings, paper, preset: true)
        } catch { finish(error.localizedDescription) }
    }

    private func reset(keepingDraft: Bool = false) {
        guard !busy else { return }
        multiAgent = false
        view.setMultiAgent(available: canUseMultiAgent, enabled: false)
        history.removeAll()
        view.clear(keepingDraft: keepingDraft)
        view.setAutomatic(false)
        view.focus()
    }

    private func configure() {
        guard !busy, let window = paper?.ui.window else { return }
        cancelModelLookup()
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
              try WritingAISettings.current().identity == savedIdentity else {
            throw DeskError("The service changed. Check the destination before sending again.")
        }
        if let grant, grant != settings.accessKey(for: paper) || !WritingAISettings.preferences.bool(forKey: grant) {
            throw DeskError("Project access changed. Send again to review access.")
        }
    }

    private func begin() {
        cancelModelLookup()
        view.cancelDictation()
        busy = true
        ticket += 1
        view.setBusy(true)
        view.setStatus("")
    }

    deinit { requestTimer?.invalidate() }

    // A retry starts a fresh clock for the same step. A stage transition
    // changes only its label. Late callbacks from a previous step are ignored.
    private func startRequest(_ client: CodexWriter, checkpoint: Checkpoint, label: String) {
        writer = client
        inflight = checkpoint
        view.showPause(true)
        let id = ticket, started = ProcessInfo.processInfo.systemUptime
        var phase = "Starting…"
        let render = { [weak self, weak client] in
            guard let self, let client, self.ticket == id, self.writer === client else { return }
            let seconds = Int(ProcessInfo.processInfo.systemUptime - started)
            let elapsed = seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
            self.view.setRequestStatus("\(label) · \(phase) · \(elapsed)")
        }
        client.onProgress = { next in
            guard !next.isEmpty, phase != next else { return }
            phase = next
            render()
        }
        render()
        requestTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak client] timer in
            guard let self, let client, self.ticket == id, self.writer === client else {
                timer.invalidate()
                return
            }
            if self.visible { render() }
        }
    }

    private func endRequest(cancel: Bool = false) {
        requestTimer?.invalidate()
        requestTimer = nil
        if cancel { writer?.cancel() }
        writer = nil
        inflight = nil
        view.showPause(false)
    }

    private func finish(_ message: String = "") {
        ticket += 1
        endRequest(cancel: true)
        paused = nil
        view.setPaused(false)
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
        cancelModelLookup()
        view.cancelDictation()
        guard busy else { return }
        if let paper, !paper.closed, waitingBuild == paper.buildNumber, paper.building {
            paper.worker.send(["type":"stop"])
        }
        finish(turn?.workspace.canRestore == true ? "Stopped. Applied edits can be undone." : "Stopped.")
    }

    // An interrupted request may have reached the provider. Keep one
    // retryable input in memory. Never resend automatically or replay edits.
    private func pauseRequest() {
        guard writer != nil, let inflight else { return }
        suspend(inflight, reason: "Request paused.")
    }

    private func suspend(_ checkpoint: Checkpoint, reason: String) {
        ticket += 1
        endRequest(cancel: true)
        paused = checkpoint
        view.setPaused(true)
        let note: String
        if case .project(nil) = checkpoint {
            note = "Continue to keep working from this point."
        } else {
            note = "Continue retries just this request. Usage may apply again."
        }
        view.setStatus(reason + " " + note)
    }

    private func resume() {
        guard let checkpoint = paused, busy, visible, let paper, let settings,
              let host = paper.ui.window, host.attachedSheet == nil else { return }
        do {
            try verify()
            switch checkpoint {
            case .selection(let selection, _, _):
                try selection.check(paper, checkSelection: true)
            case .project:
                guard let turn, grant != nil, turn.settings.identity == settings.identity else {
                    throw DeskError("The project session has changed. Start a new request.")
                }
                if let build = turn.checkedBuild, build != paper.buildNumber || paper.outdated {
                    throw DeskError("The PDF changed while paused. Start a new request.")
                }
                try turn.validateResume()
            }
        } catch {
            view.setStatus(error.localizedDescription + " Nothing was sent. End this task to start over.")
            return
        }
        paused = nil
        view.setPaused(false)
        begin()
        switch checkpoint {
        case .selection(let selection, let input, let shortening):
            generateSelection(selection, settings, input, shortening: shortening)
        case .project(let input):
            if input == nil { turn?.continueBatch() }
            step(retrying: input)
        }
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

            \(multiAgent ? "Multi-agent is on. Parallel checks may use more API credits.\n\n" : "")\
            \(automatic ? "Auto is on. Edits will be applied and compiled automatically." : "Review changes together before applying and compiling.") You can forget access from the chat menu.
            """
            panel.addButton(withTitle: "Allow for This Project")
            panel.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            let id = ticket
            panel.beginSheetModal(for: window) { [weak self] choice in
                guard let self, self.ticket == id else { return }
                guard choice == .alertFirstButtonReturn, self.paper?.closed == false,
                      let paper = self.paper, key == settings.accessKey(for: paper),
                      (try? WritingAISettings.current().identity) == self.savedIdentity,
                      self.settings?.identity == settings.identity else {
                    self.finish("No project data sent.")
                    self.view.setDraft(prompt)
                    return
                }
                WritingAISettings.preferences.set(true, forKey: key)
                self.startProject(prompt, settings, key, automatic)
            }
        } catch {
            // A rejected custom instruction belongs in its selection composer, never in Project.
            let custom = view.isCustomEdit
            finish()
            if custom { view.beginCustomEdit() }
            view.setDraft(prompt)
            view.setStatus(error.localizedDescription)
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
            view.addActivity(task.initialReadActivity)
            step()
        } catch {
            finish(error.localizedDescription)
            view.setDraft(prompt)
        }
    }

    private func selectedText(_ prompt: String, _ settings: WritingAISettings, _ paper: Manuscript, preset: Bool = false) throws {
        let selection = try ReviewedSource(paper)
        guard paper.ui.editor.selectedRanges.count == 1,
              !selection.passage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DeskError("Select a passage or choose Project for a whole-project request.")
        }
        try selection.check(paper, checkSelection: true)
        let action = preset ? ManuscriptAssistant.preset(prompt, passage: selection.passage) : nil
        guard !preset || action != nil else { throw DeskError("Unknown selection action.") }
        let request = try ManuscriptAssistant.request(instruction: action?.instruction ?? prompt, passage: selection.passage)
        view.addUser(action?.label ?? prompt)
        generateSelection(selection, settings, request, shortening: preset && prompt == "Shorten")
    }

    private func generateSelection(_ selection: ReviewedSource, _ settings: WritingAISettings, _ request: String, shortening: Bool) {
        let id = ticket, client = makeWriter()
        let checkpoint = Checkpoint.selection(selection, request, shortening: shortening)
        startRequest(client, checkpoint: checkpoint, label: "Selection · Step 1")
        client.generate(provider: settings.provider, model: settings.model,
                        instructions: ManuscriptAssistant.directions, input: request, reasoningEffort: effort) { [weak self, weak client] result in
            guard let self, let client, self.ticket == id, self.writer === client else { return }
            self.endRequest()
            guard let paper = self.paper else { self.finish(); return }
            do {
                try self.verify()
                if case .failure(let error) = result, CodexWriter.canResume(error) {
                    self.suspend(checkpoint, reason: error.localizedDescription)
                    return
                }
                let text = try result.get()
                try selection.check(paper, checkSelection: true)
                _ = try selection.replacing(with: text)
                let reviewID = UUID().uuidString
                self.pendingID = reviewID
                self.pending = .selection(selection, text)
                self.view.setBusy(false)
                self.view.setStatus("")
                self.view.setSelectionProposal(text, original: selection.passage, id: reviewID, shortening: shortening)
            } catch { self.finish(error.localizedDescription) }
        }
    }

    private func step(retrying inputToRetry: String? = nil) {
        guard let turn else { return }
        do {
            try verify()
            if inputToRetry == nil && (turn.remaining == 0 || turn.repeatingReads) {
                suspend(.project(nil), reason: turn.repeatingReads
                    ? "No new text in the last two reads. The requested lines were already read or past the end."
                    : "No new source or edits for several steps. Your progress is saved.")
                return
            }
            let input = try inputToRetry ?? turn.input()
            let id = ticket, client = makeWriter()
            let mode = multiAgent ? " · Multi-agent" : ""
            startRequest(client, checkpoint: .project(input), label: "Step \(turn.steps)\(mode)")
            client.projectStep(provider: turn.settings.provider, model: turn.settings.model,
                               instructions: ManuscriptChatTurn.directions, input: input, reasoningEffort: effort,
                               multiAgent: multiAgent) { [weak self, weak client] result in
                guard let self, let client, self.ticket == id, self.writer === client else { return }
                self.endRequest()
                do {
                    try self.verify()
                    if case .failure(let error) = result, CodexWriter.canResume(error) {
                        self.suspend(.project(input), reason: error.localizedDescription)
                        return
                    }
                    let text = try result.get()
                    do {
                        try self.run(ManuscriptChatTurn.parse(text))
                        turn.corrections = 0
                    }
                    catch {
                        turn.record(["action":"error", "reason":error.localizedDescription])
                        let retries = error is ManuscriptChatTurn.MissingAnswer ? 1 : 2
                        guard turn.corrections < retries else {
                            turn.corrections = 0
                            self.suspend(.project(nil), reason: error.localizedDescription)
                            return
                        }
                        turn.corrections += 1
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
            let answer = try ManuscriptChatTurn.finalAnswer(request)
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
