import Cocoa
import PDFKit

// A fake API transport for the actual project chat controller. No server, Codex
// process, credential or MCP session is required. TeX and PDFKit are real.
private final class LocalAPI: URLProtocol {
    static let prompt = "Use “transmission peak” in the abstract and conclusion. Keep the equation unchanged."
    static let oldA = "The maximum shifts to the red."
    static let newA = "The transmission peak shifts to the red."
    static let oldB = "We track the signal in five scans."
    static let newB = "We track the transmission peak in five scans."
    static let summary = "Use one term in both sections"
    static let done = "Both sections now use “transmission peak”. The updated PDF contains both changes.\n"
        + String(repeating: "检查摘要与结论是否使用一致术语，并保留公式和引用。\n",
                 count: testMultiAgent ? 2600 : 550) + "End of review."
    static let missing = "Exercise an empty reply"
    static let auto = "Revise the abstract automatically and check the result."
    static let broken = #"The \unknownFixtureCommand{peak} shifts to the red."#
    static let waiting = "Wait for cancellation"
    static let testMultiAgent = CommandLine.arguments.contains("--multi-agent")
    static let host = testMultiAgent ? "api.openai.com" : "api.example.invalid"
    static let model = testMultiAgent ? "gpt-6.3-astra" : "demo-model"
    static let responses = testMultiAgent || CommandLine.arguments.contains("--responses")
    static let format = responses ? "responses" : "chat"
    private static let lock = NSLock()
    private static var calls = 0
    private static var stopped = false
    private static var interrupted = [Int: String]()
    private static var retried = Set<Int>()
    static let testResume = CommandLine.arguments.contains("--resume")
    static var count: Int { lock.lock(); defer { lock.unlock() }; return calls }
    static var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    private var hanging = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {
        if hanging {
            Self.lock.lock()
            Self.stopped = true
            Self.lock.unlock()
        }
    }
    override func startLoading() {
        let url = request.url!
        precondition(url.absoluteString == "https://" + Self.host + "/v1/" + (Self.responses ? "responses" : "chat/completions"))
        precondition(request.value(forHTTPHeaderField: "Authorization") == (Self.testMultiAgent ? "Bearer probe-only" : nil))
        let stream = request.httpBodyStream ?? InputStream(data: request.httpBody!)
        stream.open()
        defer { stream.close() }
        let body = try! JSONSerialization.jsonObject(with: stream) as! Payload
        precondition(body["model"] as? String == Self.model)
        let raw: String
        if Self.responses {
            precondition(body["store"] as? Bool == false)
            if !Self.testMultiAgent { precondition(body["instructions"] as? String == ManuscriptChatTurn.directions) }
            raw = body["input"] as! String
        } else {
            let messages = body["messages"] as! [[String:String]]
            precondition(messages.count == 2 && messages.first?["role"] == "system")
            raw = messages.last!["content"]!
        }
        precondition(!raw.contains("/private/tmp/") && !raw.contains("SECRET-FIXTURE"))
        let input = try! JSONSerialization.jsonObject(with: Data(raw.utf8)) as! Payload
        precondition(input["master"] as? String == "main.tex" && input["active"] as? String == "main.tex")
        let paths = input["files"] as! [String]
        precondition(paths.contains("main.tex") && paths.contains("chapter.tex") && !paths.contains("passwords.txt"))
        let results = String(decoding: try! JSONSerialization.data(withJSONObject: input["results"]!), as: UTF8.self)
        Self.lock.lock()
        let step = Self.calls + 1
        // The first project task includes both interrupted requests and retries.
        // All requests after the explicit opt-out must use ordinary Responses.
        let multiAgent = Self.testMultiAgent && step <= 3
        let explicitEffort = !Self.testMultiAgent && step <= 3
        if explicitEffort && Self.responses {
            precondition(body["reasoning"] as? [String:String] == ["effort":"high"])
        } else {
            precondition(body["reasoning"] == nil)
        }
        if explicitEffort && !Self.responses {
            precondition(body["reasoning_effort"] as? String == "high")
        } else {
            precondition(body["reasoning_effort"] == nil)
        }
        precondition(body["output_config"] == nil)
        if multiAgent {
            precondition(request.value(forHTTPHeaderField: "OpenAI-Beta") == "responses_multi_agent=v1")
            let options = body["multi_agent"] as! Payload
            precondition(options["enabled"] as? Bool == true && options["max_concurrent_subagents"] as? Int == 3)
            precondition(body["tools"] == nil || (body["tools"] as? [Any])?.isEmpty == true)
            precondition(body["tool_choice"] as? String != "none")
        } else {
            precondition(request.value(forHTTPHeaderField: "OpenAI-Beta") == nil && body["multi_agent"] == nil)
        }
        // Drop a request after a read, and another after confirmed edits
        // have already been written, compiled and checked.
        if Self.testResume && [2, 3].contains(step) {
            if let previous = Self.interrupted[step] {
                precondition(raw == previous && Self.retried.insert(step).inserted)
            } else {
                Self.interrupted[step] = raw
                Self.lock.unlock()
                if step == 2 && Self.responses && !Self.testMultiAgent {
                    let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                   headerFields: ["Content-Type":"text/html"])!
                    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: Data("<html>private diagnostic</html>".utf8))
                    client?.urlProtocolDidFinishLoading(self)
                    return
                }
                client?.urlProtocol(self, didFailWithError: URLError(step == 2 ? .timedOut : .networkConnectionLost))
                return
            }
        }
        Self.calls = step
        Self.lock.unlock()
        if input["request"] as? String == Self.waiting {
            hanging = true
            return
        }
        let expected = step <= 3 ? Self.prompt : (step <= 7 ? Self.auto : Self.missing)
        precondition(input["request"] as? String == expected)
        let answer: Payload
        switch step {
        case 1:
            precondition(results.contains(Self.oldA) && !results.contains(Self.oldB))
            answer = ["action":"read", "files":[["path":"main.tex", "startLine":999], ["path":"chapter.tex"]]]
        case 2:
            precondition(results.contains(Self.oldB) && results.contains("endOfFile"))
            answer = ["action":"edit", "summary":Self.summary, "edits":[
                ["path":"main.tex", "oldText":Self.oldA, "newText":Self.newA],
                ["path":"chapter.tex", "oldText":Self.oldB, "newText":Self.newB]
            ]]
        case 3:
            precondition(results.contains("success") && results.contains("pages") && results.contains("firstText"),
                         "Missing compilation or PDF feedback")
            precondition(results.contains("transmission peak"), "The model received an outdated PDF")
            answer = ["action":"done", "answer":Self.done]
        case 4:
            answer = ["action":"edit", "summary":"Try a new sentence", "edits":[
                ["path":"main.tex", "oldText":Self.oldA, "newText":Self.broken]
            ]]
        case 5:
            let rows = input["results"] as! [Payload]
            let build = rows.last!
            precondition(build["state"] as? String == "failed" && build["pdfChecked"] as? Bool == false)
            precondition(build["pdf"] == nil && build["diagnostics"] != nil && !results.contains("firstText"))
            answer = ["action":"read", "files":[["path":"main.tex"]]]
        case 6:
            let rows = input["results"] as! [Payload]
            let read = rows.last!["files"] as! [Payload]
            precondition((read.first!["text"] as! String).contains(Self.broken))
            answer = ["action":"edit", "summary":"Use plain text", "edits":[
                ["path":"main.tex", "oldText":Self.broken, "newText":Self.newA]
            ]]
        case 7:
            let rows = input["results"] as! [Payload]
            let build = rows.last!
            precondition(build["state"] as? String == "success" && build["pdfChecked"] as? Bool == true)
            let pdf = build["pdf"] as! Payload
            precondition((pdf["firstText"] as! String).contains("transmission peak"))
            answer = ["action":"done", "answer":"The revised abstract now compiles."]
        case 9:
            answer = ["action":"done"]
        case 10:
            precondition(results.contains("nonempty text string"))
            answer = ["action":"done", "answer":" \t\n"]
        default: fatalError("Unexpected model call")
        }
        let reply = String(decoding: try! JSONSerialization.data(withJSONObject: answer), as: UTF8.self)
        let envelope: Payload
        if multiAgent {
            func message(_ name: String, _ phase: String, _ text: String) -> Payload {
                ["type":"message", "role":"assistant", "status":"completed",
                 "agent":["agent_name":name], "phase":phase,
                 "content":[["type":"output_text","text":text]]]
            }
            let decoy = #"{"action":"done","answer":"Do not accept an intermediate or child answer."}"#
            envelope = ["status":"completed", "output":[
                message("/root", "commentary", decoy),
                message("/root", "final_answer", reply),
                message("/root/check", "final_answer", decoy)
            ]]
        } else if Self.responses {
            let message: Payload = ["type":"message", "role":"assistant", "status":"completed",
                                "content":[["type":"output_text","text":reply]]]
            envelope = ["status":"completed", "output":[message]]
        } else {
            envelope = ["choices":[["finish_reason":"stop","message":["role":"assistant","content":reply]]]]
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: envelope))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main enum ChatProjectProbe {
    static func spin(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }
    static func wait(_ step: String, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(32)
        while !condition() {
            precondition(Date() < deadline, "Timed out waiting for \(step)")
            spin()
        }
    }
    static func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    static func capture(_ view: NSView) throws {
        view.wantsLayer = true
        view.layer?.backgroundColor = view.window?.backgroundColor.cgColor
        view.layoutSubtreeIfNeeded()
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        let file = URL(fileURLWithPath: "build/chat-project.png")
        try image.representation(using: .png, properties: [:])!.write(to: file, options: .atomic)
    }
    static func main() throws {
        let root = CommandLine.arguments[1]
        let env = ProcessInfo.processInfo.environment
        precondition(root.hasPrefix("/private/tmp/latex-desk-chat.") &&
                     env["HOME"] == root && env["CFFIXED_USER_HOME"] == root &&
                     env["LATEX_DESK_HOME"] == root + "/desk" && env["CODEX_HOME"] == root + "/codex" &&
                     env["DESK_PROBE_RESOURCES"] == root + "/resources")
        NSApplication.shared.setActivationPolicy(.prohibited)
        let guardTimer = Timer(timeInterval: 0.1, repeats: true) { _ in
            precondition(NSApp.modalWindow == nil, "Unexpected modal dialog")
        }
        RunLoop.main.add(guardTimer, forMode: .modalPanel)
        defer { guardTimer.invalidate() }
        let scope = UUID().uuidString
        WritingAISettings.preferences = UserDefaults(suiteName: scope)!
        defer { WritingAISettings.preferences.removePersistentDomain(forName: scope) }
        UserDefaults.standard.set(root + "/Library Projects", forKey: "LaTeXDesk.LibraryRoot")
        func service(_ host: String) {
            let options = LocalAPI.testMultiAgent && host == LocalAPI.host
                ? ["provider":"openAI", "openAIModel":LocalAPI.model]
                : ["provider":"custom", "format":LocalAPI.format, "customModel":"demo-model",
                   "address":"https://" + host + "/v1"]
            WritingAISettings.preferences.set(options, forKey: "LaTeXDesk.AIWriting")
        }
        service(LocalAPI.host)
        let app = DeskApp()
        NSApp.delegate = app
        app.createMenu()
        app.createWindow()
        let folder = root + "/Cavity optics"
        let path = folder + "/main.tex", chapter = folder + "/chapter.tex"
        let source = """
            \\documentclass[11pt]{article}
            \\usepackage{amsmath}

            \\title{Tracking a cavity resonance}
            \\author{Optics laboratory}
            \\date{}

            \\begin{document}
            \\maketitle

            \\begin{abstract}
            \(LocalAPI.oldA)
            We compare five scans at different temperatures.
            \\end{abstract}

            \\section{Measurement}
            The optical length depends on the refractive index.
            For a cavity of length $L$, the resonance obeys
            \\begin{equation}
              m\\lambda = 2 n L.
            \\end{equation}

            \\input{chapter}
            \\end{document}

            """
        let part = "\\section{Conclusion}\n" + LocalAPI.oldB + "\n"
        try source.write(toFile: path, atomically: true, encoding: .utf8)
        try part.write(toFile: chapter, atomically: true, encoding: .utf8)
        try "SECRET-FIXTURE".write(toFile: folder + "/passwords.txt", atomically: true, encoding: .utf8)
        func call(_ args: [String]) -> Payload {
            var result: Payload?
            app.call(args) { result = $0 as? Payload }
            wait(args[0]) { result != nil }
            return result!
        }
        let fingerprint = call(["inspect", path])["configurationKey"] as! String
        let payload = call(["native-open", path, path, "isolated", app.resources, "approved", fingerprint])
        let paper = try Manuscript(app: app, payload: payload)
        app.documents[path] = paper
        paper.start()
        let host = paper.ui.window!
        let content = host.contentView!
        host.setContentSize(NSSize(width: 1290, height: 682))
        wait("initial build") { !paper.building }
        let pdf = URL(fileURLWithPath: paper.info.final)
        let originalPDF = try Data(contentsOf: pdf)
        func checkSources(edited: Bool) {
            let expected = edited ? source.replacingOccurrences(of: LocalAPI.oldA, with: LocalAPI.newA) : source
            let expectedPart = edited ? part.replacingOccurrences(of: LocalAPI.oldB, with: LocalAPI.newB) : part
            let main = try! String(contentsOfFile: path, encoding: .utf8)
            let section = try! String(contentsOfFile: chapter, encoding: .utf8)
            precondition(main == expected && section == expectedPart && !paper.dirty && paper.ui.editor.string == expected)
        }
        func checkPDF(edited: Bool) {
            precondition(paper.state == "success" && !paper.ui.mcpEnabled)
            let displayed = paper.ui.pdfText(page: 1)!.text
            let exported = PDFDocument(url: pdf)!.page(at: 0)!.string!
            for text in [displayed, exported] {
                let words = text.decomposedStringWithCompatibilityMapping.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
                precondition(words.contains(edited ? LocalAPI.newA : LocalAPI.oldA) && words.contains(edited ? LocalAPI.newB : LocalAPI.oldB), words)
            }
        }
        checkSources(edited: false)
        checkPDF(edited: false)
        let chat = ManuscriptChat(paper)
        paper.chat = chat
        chat.makeWriter = {
            CodexWriter(timeout: 3, keySource: { route in
                if LocalAPI.testMultiAgent {
                    guard case .api = route else { fatalError("Unexpected multi-agent route") }
                    return "probe-only"
                }
                guard case .compatible(let url, let format) = route, format == LocalAPI.format, url.host == LocalAPI.host else {
                    fatalError("Unexpected route")
                }
                return nil
            }, transport: LocalAPI.self)
        }
        chat.present()
        spin()
        precondition(paper.ui.assistantVisible)
        func consent(_ allow: Bool) {
            wait("project consent") { host.attachedSheet != nil }
            host.endSheet(host.attachedSheet!, returnCode: allow ? .alertFirstButtonReturn : .alertSecondButtonReturn)
            wait("consent closed") { host.attachedSheet == nil }
        }
        func chooseEffort(_ title: String) {
            let picker = views(chat.view).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == "Reasoning effort" }!
            precondition(!picker.isHiddenOrHasHiddenAncestor && picker.isEnabled)
            precondition(picker.title == (title == "High" ? "Default" : "High") && picker.itemTitles.contains(title))
            picker.selectItem(withTitle: title)
            precondition(picker.sendAction(picker.action, to: picker.target))
        }
        if LocalAPI.testMultiAgent { chat.view.onMultiAgent?(true) }
        else { chooseEffort("High") }
        chat.view.onSend?(LocalAPI.prompt, false, false)
        precondition(LocalAPI.count == 0)
        consent(true)
        if LocalAPI.testResume {
            wait("interrupted read") { chat.canContinue }
            spin()
            precondition(LocalAPI.count == 1 && chat.busy)
            if LocalAPI.responses && !LocalAPI.testMultiAgent {
                let messages = views(chat.view).compactMap { ($0 as? NSTextView)?.string }
                precondition(messages.contains { $0.contains("web page") && $0.contains("Continue") })
                precondition(!messages.contains { $0.contains("private diagnostic") })
                print("Non-JSON HTTP 200 held the current step for manual Continue without exposing the response.")
            }
            chat.hide()
            chat.present()
            let button = views(chat.view).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Continue" }!
            precondition(!button.isHiddenOrHasHiddenAncestor && button.isEnabled)
            // A source changed on disk while offline. The cached request must
            // not leave the app, even if only the non-active chapter changed.
            try (part + "% changed").write(toFile: chapter, atomically: true, encoding: .utf8)
            button.performClick(nil)
            spin()
            precondition(chat.canContinue && LocalAPI.count == 1)
            try part.write(toFile: chapter, atomically: true, encoding: .utf8)
            button.performClick(nil)
            chat.view.onContinue?()
        }
        wait("review") { chat.pendingID != nil }
        precondition(chat.busy && !paper.building && LocalAPI.count == 2)
        checkSources(edited: false)
        let previewPDF = try Data(contentsOf: pdf)
        precondition(originalPDF == previewPDF)
        let elements = views(chat.view)
        let preview = elements.compactMap { ($0 as? NSTextView)?.string }.joined(separator: "\n")
        precondition(preview.contains(LocalAPI.newA) && preview.contains(LocalAPI.newB))
        precondition(elements.compactMap { $0 as? NSButton }.contains {
            $0.accessibilityLabel() == "Apply all" && $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor
        })
        spin()
        try capture(content)
        chat.view.onApply?("stale-id")
        checkSources(edited: false)
        chat.view.onApply?(chat.pendingID!)
        if LocalAPI.testResume {
            wait("interrupted after PDF") { !paper.building && chat.canContinue }
            let number = paper.buildNumber
            checkSources(edited: true)
            checkPDF(edited: true)
            precondition(LocalAPI.count == 2 && chat.pendingID == nil)
            chat.view.onContinue?()
            wait("resume post-apply") { !chat.busy }
            precondition(paper.buildNumber == number && LocalAPI.count == 3)
            print("Manual resume verified on identical inputs before and after apply, including external-change refusal and no second build.")
        }
        wait("post-apply build and PDF review") { !paper.building && !chat.busy }
        precondition(chat.pendingID == nil && LocalAPI.count == 3)
        checkSources(edited: true)
        checkPDF(edited: true)
        let log = try String(contentsOfFile: paper.info.session + "/build.log", encoding: .utf8)
        precondition(log.contains("-norc") && log.contains("-no-shell-escape"))
        chat.view.layoutSubtreeIfNeeded()
        let transcript = views(chat.view).compactMap { $0 as? NSTextView }
        precondition(LocalAPI.done.utf8.count > (LocalAPI.testMultiAgent ? 180_000 : 32_000))
        guard let reply = transcript.first(where: { $0.isSelectable && $0.string.utf8.elementsEqual(LocalAPI.done.utf8) }) else {
            fatalError("The final review was discarded or truncated")
        }
        let clipboard = NSPasteboard.withUniqueName()
        // The reply button copies the entire plain text, independent of
        // selection. Check the same operation on a private pasteboard.
        clipboard.clearContents()
        precondition(clipboard.setString(reply.string, forType: .string))
        precondition(clipboard.string(forType: .string)?.utf8.elementsEqual(LocalAPI.done.utf8) == true)
        clipboard.releaseGlobally()
        precondition(!transcript.contains { $0.string.contains("Retrying") })
        print("Full \(LocalAPI.done.utf8.count)-byte review displayed without a repeated model call.")
        print("Project chat reviewed two sources, applied both, built locally and sent current PDF feedback.")
        chat.view.onUndo?()
        wait("undo build") { !paper.building && !chat.busy }
        checkSources(edited: false)
        checkPDF(edited: false)
        precondition(LocalAPI.count == 3)
        if LocalAPI.testMultiAgent { chat.view.onMultiAgent?(false) }
        else { chooseEffort("Default") }

        // A failed auto edit must not forward an earlier, successful preview.
        // Reread the broken source, repair it and undo both writes in one go.
        chat.view.onSend?(LocalAPI.auto, false, true)
        wait("compile failure and automatic repair") { !paper.building && !chat.busy }
        precondition(LocalAPI.count == 7 && paper.state == "success" && chat.pendingID == nil)
        precondition(paper.ui.editor.string == source.replacingOccurrences(of: LocalAPI.oldA, with: LocalAPI.newA))
        precondition(paper.ui.pdfText(page: 1)?.text.contains("transmission peak") == true)
        chat.view.onUndo?()
        wait("undo automatic repair") { !paper.building && !chat.busy }
        checkSources(edited: false)
        checkPDF(edited: false)
        print("Failed build withheld stale PDF. Automatic reread, repair, fresh PDF and full undo passed.")
        if LocalAPI.testMultiAgent { print("Multi-agent root-only decisions and explicit return to ordinary Responses passed.") }

        chat.view.onSend?(LocalAPI.waiting, false, false)
        wait("in-flight request") { LocalAPI.count == 8 }
        if LocalAPI.testResume {
            wait("per-request clock") {
                views(chat.view).compactMap { $0 as? NSTextView }.contains {
                    $0.string.contains("Step 1 · Connecting") && !$0.string.hasSuffix("· 0s")
                }
            }
            chat.view.onPause?()
            precondition(chat.canContinue)
            service("second.invalid")
            chat.view.onContinue?()
            spin()
            precondition(chat.canContinue && LocalAPI.count == 8)
        }
        chat.view.onStop?()
        wait("cancel") { !chat.busy && LocalAPI.cancelled }
        checkSources(edited: false)
        service("second.invalid")
        chat.present()
        spin()
        chat.view.onSend?("Confirm the new service.", false, false)
        consent(false)
        spin()
        precondition(!chat.busy && LocalAPI.count == 8)
        service(LocalAPI.host)
        chat.present()
        chat.view.onRevoke?()
        chat.view.onSend?("Access was revoked.", false, false)
        consent(false)
        spin()
        precondition(!chat.busy && LocalAPI.count == 8)
        checkSources(edited: false)
        print("Whole-turn undo, cancellation and separate provider authorization passed.")
        if LocalAPI.testResume {
            chat.view.onSend?(LocalAPI.missing, false, false)
            consent(true)
            wait("pause after one empty-answer correction") { chat.canContinue }
            precondition(LocalAPI.count == 10 && chat.pendingID == nil)
            chat.view.onStop?()
            checkSources(edited: false)
            print("Empty answers pause after one correction without changing any files.")
        }
        var drained = false
        if DeskHistory.finishPending({ drained = true }) { wait("history") { drained } }
        app.quitting = true
        host.close()
        app.window.close()
    }
}
