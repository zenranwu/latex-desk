import Cocoa

// Capture the panel and chat requests entirely in memory. No server,
// external CLI, saved secret, network connection or MCP session is needed.
private final class ExampleAPI: URLProtocol {
    static let excerpt = "We make use of the telescope in order to observe the blue comet."
    static let suggestion = "We observe the blue comet through the telescope."
    static let shortened = "We use the telescope to see the blue comet."
    static let translated = "我们用望远镜观测这颗蓝色彗星。"
    static let custom = "Begin the sentence with the instrument."
    static let tailored = "The telescope lets us observe the blue comet."
    private static let lock = NSLock()
    private static var requests = [String]()
    static var prompts: [String] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }
    static var count: Int { prompts.count }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.absoluteString == "https://api.example.invalid/v1/chat/completions")
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        let stream = request.httpBodyStream ?? InputStream(data: request.httpBody!)
        stream.open()
        defer { stream.close() }
        let envelope = try! JSONSerialization.jsonObject(with: stream) as! Payload
        precondition(envelope["model"] as? String == "demo-model")
        let messages = envelope["messages"] as! [[String:String]]
        precondition(messages.count == 2 && messages.first?["content"] == ManuscriptAssistant.directions)
        let data = Data(messages.last!["content"]!.utf8)
        let input = try! JSONSerialization.jsonObject(with: data) as! [String:String]
        precondition(input.count == 2 && input["passage"] == Self.excerpt)
        let instruction = input["request"]!
        let output: String
        // Match the actual provider payload independently of the app's preset table.
        if instruction == "Polish for clarity and academic style. Preserve the original meaning and language." {
            output = Self.suggestion
        } else if instruction.hasPrefix("Shorten") && instruction.contains("25–35%") {
            output = Self.shortened
        } else if instruction.hasPrefix("Translate") && instruction.contains("Simplified Chinese") {
            output = Self.translated
        } else if instruction == Self.custom {
            output = Self.tailored
        } else { fatalError("Unexpected selection request") }
        Self.lock.lock()
        Self.requests.append(instruction)
        Self.lock.unlock()
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let reply = try! JSONSerialization.data(withJSONObject: ["choices":[["message":["role":"assistant","content":output],"finish_reason":"stop"]]])
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply)
        client?.urlProtocolDidFinishLoading(self)
    }
}

// Real AppKit editor, history worker and TeX build, with local suggestions only.
@main enum AssistantProbe {
    static func wait(_ name: String, _ condition: () -> Bool) {
        let limit = Date().addingTimeInterval(40)
        while !condition() {
            precondition(Date() < limit, "Timeout waiting for \(name)")
            spin()
        }
    }
    static func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    static func drain() {
        var drained = false
        if DeskHistory.finishPending({ drained = true }) { wait("captures") { drained } }
    }
    static func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    static func screenshot(_ view: NSView, name: String) throws {
        guard ProcessInfo.processInfo.environment["DESK_CAPTURE_PANEL"] == "1" else { return }
        view.wantsLayer = true
        view.layer?.backgroundColor = view.window?.backgroundColor.cgColor
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/\(name).png"))
    }

    static func quickActions(_ paper: Manuscript, text: String, disk: () -> String,
                             makeWriter: @escaping () -> CodexWriter) {
        let editor = paper.ui.editor, host = paper.ui.window!
        let excerpt = (text as NSString).range(of: ExampleAPI.excerpt)
        let gap = (text as NSString).range(of: "\n\n")
        let caret = NSRange(location: excerpt.location, length: 0)
        let tasks = ["Polish", "Shorten", "Translate", "Custom"]
        let before = ExampleAPI.count
        editor.setSelectedRange(caret)
        paper.ui.onAssistant?()
        let chat = paper.chat!, view = chat.view
        chat.makeWriter = makeWriter
        let message = "Keep the observatory notes unchanged."
        let reply = "I will preserve the original observations."
        let draft = "Which equation describes the motion?"
        view.addUser(message)
        view.addAssistant(reply)
        view.setDraft(draft)
        let scope = views(view).compactMap { $0 as? NSPopUpButton }.first { $0.itemTitles.contains("Selection") }!
        func fields() -> [NSTextView] { views(view).compactMap { $0 as? NSTextView } }
        let composer = fields().first { $0.accessibilityLabel() == "Message" }!
        func button(_ title: String) -> NSButton? {
            views(view).compactMap { $0 as? NSButton }.first {
                !$0.isHiddenOrHasHiddenAncestor &&
                ($0.title == title || $0.title == title + "…" || $0.accessibilityLabel() == title)
            }
        }
        func checkChat() {
            precondition(paper.chat === chat && chat.view === view && view.window === host && paper.assistant == nil)
            precondition(host.attachedSheet == nil && !paper.ui.mcpEnabled)
            precondition(fields().contains { $0.string == message } && fields().contains { $0.string == reply })
        }
        func checkProjectDraft() {
            spin()
            checkChat()
            precondition(!chat.busy && chat.pendingID == nil && scope.titleOfSelectedItem == "Project")
            precondition(composer.window === host && !composer.isHiddenOrHasHiddenAncestor && composer.string == draft)
        }
        func select(_ range: NSRange) {
            host.makeFirstResponder(editor)
            editor.setSelectedRange(range)
            spin()
            host.contentView?.layoutSubtreeIfNeeded()
        }
        checkProjectDraft()
        precondition(tasks.allSatisfy { button($0) == nil })
        select(excerpt)
        precondition(tasks.allSatisfy { button($0)?.isEnabled == true })
        select(gap)
        precondition(tasks.allSatisfy { button($0)?.isEnabled != true })
        select(caret)
        precondition(tasks.allSatisfy { button($0) == nil })
        paper.ui.onAssistant?()
        precondition(!chat.visible)
        select(excerpt)
        paper.ui.onAssistant?()
        checkProjectDraft()
        precondition(ExampleAPI.count == before)

        // Presets always require review, even when the project would auto-apply edits.
        view.setAutomatic(true)
        for (task, expected) in [("Shorten", ExampleAPI.shortened), ("Translate", ExampleAPI.translated),
                                 ("Polish", ExampleAPI.suggestion)] {
            let start = ExampleAPI.count
            let action = button(task)!
            precondition(action.isEnabled && !action.visibleRect.isEmpty)
            action.performClick(nil)
            wait("inline \(task)") {
                checkChat()
                return chat.pendingID != nil || !chat.busy
            }
            spin()
            checkChat()
            precondition(chat.pendingID != nil && button("Apply all") == nil)
            precondition(button("Apply")?.isEnabled == true && button("Discard")?.isEnabled == true)
            precondition(ExampleAPI.count == start + 1)
            let proposal = fields().first { $0.accessibilityLabel() == "Suggested LaTeX" }!
            let mode = views(view).compactMap { $0 as? NSSegmentedControl }.first {
                $0.segmentCount == 2 && $0.label(forSegment: 0) == "Suggestion" && $0.label(forSegment: 1) == "Changes"
            }!
            precondition(mode.selectedSegment == 1 && proposal.isHiddenOrHasHiddenAncestor)
            wait("initial inline diff") {
                fields().contains {
                    $0.accessibilityLabel() == "Changes to review" && !$0.isEditable && !$0.isHiddenOrHasHiddenAncestor &&
                    $0.string.contains("telescope") && $0.string.contains("order")
                }
            }
            precondition(proposal.string == expected && disk() == text && editor.string == text)
            if task == "Shorten" {
                precondition(views(view).compactMap { $0 as? NSTextField }.contains {
                    $0.stringValue == "\(ExampleAPI.excerpt.count) → \(expected.count)"
                })
            }
            if task == "Polish" {
                mode.selectedSegment = 0
                precondition(mode.sendAction(mode.action, to: mode.target))
                precondition(proposal.isEditable && !proposal.isHiddenOrHasHiddenAncestor)
                let adjusted = "Through the telescope we observe the blue comet."
                proposal.insertText(adjusted, replacementRange: NSRange(location: 0, length: proposal.string.utf16.count))
                mode.selectedSegment = 1
                precondition(mode.sendAction(mode.action, to: mode.target))
                wait("edited inline diff") {
                    fields().contains {
                        $0.accessibilityLabel() == "Changes to review" && !$0.isEditable && !$0.isHiddenOrHasHiddenAncestor &&
                        $0.string.contains("Through") && $0.string.contains("order")
                    }
                }
                precondition(disk() == text)
                button("Apply")!.performClick(nil)
                let edited = text.replacingOccurrences(of: ExampleAPI.excerpt, with: adjusted)
                precondition(editor.string == edited && disk() == edited && !paper.dirty)
                precondition(fields().contains { $0.string == adjusted && $0.accessibilityLabel() == "Reply" })
                editor.undoManager?.undo()
                precondition(editor.string == text && paper.save())
            } else {
                if task == "Translate" {
                    select(caret)
                    button("Apply")!.performClick(nil)
                    precondition(chat.pendingID != nil && disk() == text && proposal.string == expected)
                    select(excerpt)
                }
                button("Discard")!.performClick(nil)
            }
            checkProjectDraft()
            precondition(disk() == text && editor.string == text)
        }
        select(excerpt)
        button("Custom")!.performClick(nil)
        spin()
        checkChat()
        precondition(scope.titleOfSelectedItem == "Selection" && !view.automatic && host.firstResponder === composer)
        precondition(!chat.busy && chat.pendingID == nil && editor.selectedRange() == excerpt)
        precondition(ExampleAPI.count == before + 3)
        precondition(composer.string.isEmpty && button("Cancel") != nil)
        view.setDraft(String(repeating: "x", count: 16001))
        button("Send message")!.performClick(nil)
        spin()
        precondition(view.isCustomEdit && composer.string.count == 16001 && ExampleAPI.count == before + 3)
        view.setDraft(ExampleAPI.custom)
        button("Send message")!.performClick(nil)
        wait("custom selection request") { chat.pendingID != nil || !chat.busy }
        precondition(ExampleAPI.count == before + 4 && ExampleAPI.prompts.last == ExampleAPI.custom)
        precondition(fields().contains { $0.accessibilityLabel() == "Suggested LaTeX" && $0.string == ExampleAPI.tailored })
        precondition(disk() == text && editor.string == text)
        button("Discard")!.performClick(nil)
        checkProjectDraft()
        precondition(view.automatic)
        paper.ui.onAssistant?()
        precondition(!chat.visible)
        drain()
        print("Inline selection shortcuts, custom focus, draft preservation, editable diff, Apply, Discard and Undo passed")
    }

    static func main() throws {
        let root = CommandLine.arguments[1]
        let env = ProcessInfo.processInfo.environment
        precondition(root.hasPrefix("/private/tmp/latex-desk-assistant.") &&
                     env["HOME"] == root && env["CFFIXED_USER_HOME"] == root &&
                     env["LATEX_DESK_HOME"] == root + "/desk" && env["CODEX_HOME"] == root + "/codex" &&
                     env["DESK_PROBE_RESOURCES"] == root + "/resources")
        NSApplication.shared.setActivationPolicy(.prohibited)
        let chinese = #"我们用望远镜观测这颗蓝色彗星，见图~\ref{fig:comet-at-dusk} 和 \cite{example2023}。"#
        precondition(ManuscriptAssistant.preset("Translate", passage: chinese)!.instruction.contains("academic English"))
        precondition(ManuscriptAssistant.preset("Translate", passage: ExampleAPI.excerpt)!.instruction.contains("Simplified Chinese"))
        precondition(ManuscriptAssistant.preset("Translate", passage: "A blue comet")!.instruction.contains("Simplified Chinese"))
        let guardTimer = Timer(timeInterval: 0.1, repeats: true) { _ in
            precondition(NSApp.modalWindow == nil, "Unexpected modal dialog")
        }
        RunLoop.main.add(guardTimer, forMode: .modalPanel)
        defer { guardTimer.invalidate() }
        WritingAISettings.preferences = UserDefaults(suiteName: UUID().uuidString)!
        let app = DeskApp()
        NSApp.delegate = app
        app.createMenu()
        app.createWindow()
        let path = root + "/External/main.tex"
        let excerpt = ExampleAPI.excerpt
        let suggestion = ExampleAPI.suggestion
        let text = """
            \\documentclass[11pt]{article}
            \\usepackage{amsmath}
            \\title{A blue comet at dusk}
            \\author{Observatory notebook}

            \\begin{document}
            \\maketitle

            \\section{Observations}
            \(excerpt)
            At dusk, its tail extends towards the western horizon.

            \\section{Apparent motion}
            We express the mean angular speed as
            \\begin{equation}
              \\omega = \\frac{\\Delta \\theta}{\\Delta t}.
            \\end{equation}
            \\end{document}

            """
        let revised = text.replacingOccurrences(of: excerpt, with: suggestion)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        func call(_ args: [String]) -> Payload {
            var result: Payload?
            app.call(args) { result = $0 as? Payload }
            wait(args[0]) { result != nil }
            return result!
        }
        func disk() -> String { try! String(contentsOfFile: path, encoding: .utf8) }
        let fingerprint = call(["inspect", path])["configurationKey"] as! String
        let payload = call(["native-open", path, path, "isolated", app.resources, "approved", fingerprint])
        let paper = try Manuscript(app: app, payload: payload)
        app.documents[path] = paper
        paper.start()
        wait("TeX") { !paper.building }
        precondition(paper.state == "success" && !paper.ui.mcpEnabled)
        drain()
        let editor = paper.ui.editor, host = paper.ui.window!, content = host.contentView!
        let range = (text as NSString).range(of: excerpt)
        editor.setSelectedRange(range)
        paper.ui.onSelectionTools?()
        let panel = paper.assistant!
        precondition(paper.ui.assistantVisible)
        let mode = views(panel).compactMap { $0 as? NSSegmentedControl }.first!
        func layout(_ width: CGFloat, _ height: CGFloat) {
            host.setContentSize(.init(width: width, height: height))
            spin()
            content.layoutSubtreeIfNeeded()
            precondition(panel.bounds.width >= 350)
            let buttons = views(panel).compactMap { $0 as? NSButton }.filter { ["Apply","Generate"].contains($0.title) }
            precondition(buttons.count == 2)
            for button in buttons {
                let box = panel.convert(button.bounds, from: button)
                precondition(!button.isHiddenOrHasHiddenAncestor && panel.bounds.insetBy(dx: -1, dy: -1).contains(box), "\(button.title) clipped at \(box)")
            }
        }
        layout(850, 440)
        try screenshot(content, name: "assistant-small")
        layout(1250, 760)
        let prompt = views(panel).compactMap { $0 as? NSTextView }.first { $0.string.contains("Polish for") }!
        precondition(prompt.undoManager !== editor.undoManager)
        panel.makeWriter = {
            CodexWriter(timeout: 3, keySource: { provider in
                guard case .compatible(let url, "chat") = provider, url.host == "api.example.invalid" else {
                    fatalError("Unexpected service")
                }
                return nil
            }, transport: ExampleAPI.self)
        }
        WritingAISettings.preferences.set(["provider":"custom", "address":"https://api.example.invalid/v1",
                                          "format":"chat", "customModel":"demo-model"], forKey: "LaTeXDesk.AIWriting")
        // A different tab changing the service must not silently reroute a request.
        panel.run()
        spin()
        precondition(ExampleAPI.count == 0 && views(panel).compactMap { $0 as? NSTextField }.contains {
            $0.stringValue.contains("Settings changed")
        })
        panel.run()
        wait("mocked gateway API") { views(panel).compactMap { $0 as? NSTextView }.contains { $0.string == suggestion } }
        precondition(ExampleAPI.count == 1 && ExampleAPI.prompts.first!.hasPrefix("Polish") && !paper.ui.mcpEnabled)
        print("Custom API request used the selected excerpt only. No MCP, Codex login or key.")
        let field = views(panel).compactMap { $0 as? NSTextView }.first { $0.string == suggestion }!
        precondition(field.undoManager !== editor.undoManager)
        precondition(mode.selectedSegment == 1 && field.isHiddenOrHasHiddenAncestor)
        wait("inline diff") {
            views(panel).compactMap { $0 as? NSTextView }.contains {
                !$0.isEditable && $0.string.contains("telescope") && $0.string.contains("order")
            }
        }
        spin()
        try screenshot(content, name: "assistant-preview")
        precondition(disk() == text && !paper.dirty)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        panel.applyProposal()
        precondition(disk() == text && paper.assistant === panel)
        editor.setSelectedRange(range)
        panel.applyProposal()
        spin()
        precondition(disk() == revised && editor.string == revised && !paper.dirty && !paper.ui.assistantVisible)
        precondition(!paper.building && paper.outdated)
        editor.undoManager?.undo()
        precondition(editor.string == text && paper.save() && disk() == text)
        spin()
        drain()
        print("Suggestion preview, changed selection, Apply, Undo and saved file passed")

        paper.toggleHistory()
        let history = paper.history!
        wait("history") { views(history).compactMap { $0 as? NSTextView }.contains { $0.string.contains("telescope") } }
        precondition(history.isPresented && disk() == text)
        history.onRestore?(paper.current, revised)
        wait("restore confirmation") { host.attachedSheet != nil }
        host.endSheet(host.attachedSheet!, returnCode: .alertFirstButtonReturn)
        wait("restore") { !history.isPresented }
        spin()
        precondition(editor.string == revised && disk() == revised && !paper.dirty)
        editor.undoManager?.undo()
        precondition(editor.string == text && paper.save() && disk() == text)
        spin()
        print("Restore, confirmation and undo passed")
        quickActions(paper, text: text, disk: disk, makeWriter: panel.makeWriter)
        editor.setSelectedRange(NSRange(location: range.location, length: 0))
        paper.toggleAssistant()
        let draft = paper.assistant!
        precondition(views(draft).compactMap { $0 as? NSPopUpButton }.first?.titleOfSelectedItem == "Draft")
        draft.receiveProposal("New sentence. ")
        precondition(views(draft).compactMap { $0 as? NSSegmentedControl }.first?.selectedSegment == 0)
        draft.applyProposal()
        spin()
        precondition(disk() == text.replacingOccurrences(of: excerpt, with: "New sentence. " + excerpt))
        editor.undoManager?.undo()
        precondition(editor.string == text && paper.save())
        spin()
        editor.setSelectedRange(range)
        let original = try ReviewedSource(paper)
        editor.insertText("A", replacementRange: NSRange(location: 0, length: 0))
        editor.setSelectedRange(range)
        do {
            try paper.applyReview(original, proposal: suggestion, restoring: false)
            fatalError("Overwrote a newer draft")
        } catch { precondition(editor.string == "A" + text && disk() == text) }
        spin()
        editor.undoManager?.undo()
        editor.setSelectedRange(range)
        precondition(editor.string == text && paper.save())
        try revised.write(toFile: path, atomically: true, encoding: .utf8)
        do {
            try paper.applyReview(original, proposal: "Unexpected", restoring: false)
            fatalError("Overwrote an external change")
        } catch { precondition(disk() == revised && editor.string == text) }
        precondition(try! ManuscriptAssistant.request(instruction: "Polish", passage: excerpt).contains(excerpt))
        drain()
        app.quitting = true
        host.close()
        print("Insertion at cursor and stale source checks passed. No AI connections made.")
    }
}
