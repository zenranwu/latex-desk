import Cocoa

private final class FakeDictationInput: WritingDictation.Source {
    var report: ((WritingDictation.Event) -> Void)?
    var locale: Locale?
    var stopped = false, cancelled = false
    func begin(_ locale: Locale, report: @escaping (WritingDictation.Event) -> Void) {
        self.report = report
        self.locale = locale
    }
    func stop() { stopped = true }
    func cancel() { cancelled = true }
}

/// Exercise only the view. The probe has no provider, keychain or project code.
@main enum WritingChatProbe {
    static func views(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(views) }

    static func main() throws {
        let env = ProcessInfo.processInfo.environment
        precondition(env["HOME"]?.hasPrefix("/private/tmp/latex-desk-writing-chat.") == true)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let sample = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 636, height: 794),
                            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        host.appearance = NSAppearance(named: .aqua)
        host.isReleasedWhenClosed = false
        let chat = WritingChatView(frame: .zero)
        var recordings = [FakeDictationInput]()
        chat.injectDictation(WritingDictation {
            let input = FakeDictationInput()
            recordings.append(input)
            return input
        })
        host.contentView = chat
        chat.configure(service: "Codex", destination: "Codex · ChatGPT", selection: "main.tex")
        let actions = views(chat).compactMap { $0 as? NSButton }
        let editors = views(chat).compactMap { $0 as? NSTextView }
        let input = editors.first { $0.isEditable }!
        let pickers = views(chat).compactMap { $0 as? NSPopUpButton }
        func control(_ name: String) -> NSButton {
            guard let button = actions.first(where: { $0.accessibilityLabel() == name }) else {
                fatalError("Missing \(name)")
            }
            return button
        }
        func click(_ name: String) {
            let button = control(name)
            precondition(!button.isHiddenOrHasHiddenAncestor && button.isEnabled, "Unavailable \(name)")
            button.performClick(nil)
        }
        func layout() {
            chat.layoutSubtreeIfNeeded()
            let controls = actions.filter { !$0.isHiddenOrHasHiddenAncestor }
            for button in controls {
                let rect = button.convert(button.bounds, to: chat)
                precondition(rect.width > 8 && rect.height > 8, "Missing frame \(button)")
                if button.enclosingScrollView == nil {
                    precondition(chat.bounds.contains(rect), "Control outside window \(button)")
                }
                if let scroll = input.enclosingScrollView,
                   !scroll.isHiddenOrHasHiddenAncestor && button.superview === scroll.superview {
                    precondition(!button.frame.intersects(scroll.frame), "Control overlaps message field \(button)")
                }
                for other in controls where other !== button {
                    guard other.superview === button.superview else { continue }
                    precondition(!button.frame.intersects(other.frame),
                                 "Overlapping controls \(button.accessibilityLabel() ?? button.title) \(button.frame) / \(other.accessibilityLabel() ?? other.title) \(other.frame) at \(chat.frame.width) pt")
                }
            }
        }
        func capture(_ name: String, region: NSRect? = nil) throws {
            layout()
            let bounds = region ?? chat.bounds
            let image = chat.bitmapImageRepForCachingDisplay(in: bounds)!
            chat.cacheDisplay(in: bounds, to: image)
            try image.representation(using: .png, properties: [:])!.write(to: sample.appendingPathComponent(name + ".png"))
        }

        var sent: (String, Bool, Bool)?
        var stopped = 0, closed = 0, undone = 0, discarded = 0, settings = 0, reset = 0
        var applied = ""
        var quick = [String]()
        chat.onQuickEdit = { quick.append($0) }
        chat.onSend = { sent = ($0, $1, $2) }
        chat.onStop = { stopped += 1 }
        chat.onClose = { closed += 1 }
        chat.onUndo = { undone += 1 }
        chat.onSettings = { settings += 1 }
        chat.onReset = { reset += 1 }
        chat.onApply = { applied = $0 }
        chat.onDiscard = { discarded += 1 }

        try capture("chat-preview")
        let scope = pickers.first { $0.itemTitles.contains("Selection") }!
        let quickNames = ["Polish", "Shorten", "Translate", "Custom…"]
        func checkQuick(_ shown: Bool) {
            layout()
            for name in quickNames {
                let item = control(name)
                precondition(item.isHiddenOrHasHiddenAncestor != shown)
                if shown {
                    precondition(item.frame.width >= item.intrinsicContentSize.width)
                    let rect = item.convert(item.bounds, to: chat)
                    precondition(rect.maxY < input.convert(input.bounds, to: chat).minY)
                }
            }
        }
        checkQuick(false)
        let initialResponder = host.firstResponder
        chat.setSelectionLength(147)
        checkQuick(true)
        precondition(control("Polish the abstract").isHiddenOrHasHiddenAncestor)
        precondition(host.firstResponder === initialResponder)
        try capture("quick-chat")
        let bar = control("Polish").superview!
        let top = bar.convert(bar.bounds, to: chat).minY - 12
        try capture("quick-edit", region: NSRect(x: 0, y: top, width: chat.bounds.width, height: chat.bounds.height - top))
        precondition(control("Translate").toolTip?.contains("academic English") == true)
        chat.setAutomatic(true)
        let draft = "稍后请检查摘要中的参考文献。"
        chat.setDraft(draft)
        for name in quickNames { click(name) }
        precondition(quick == ["Polish", "Shorten", "Translate", "Custom"] && sent == nil)
        precondition(chat.automatic && scope.indexOfSelectedItem == 0 && input.string == draft)
        precondition(host.firstResponder === initialResponder)
        host.setContentSize(NSSize(width: 370, height: 400))
        chat.setSelectionLength(100000)
        checkQuick(true)
        chat.setBusy(true)
        checkQuick(false)
        chat.setBusy(false)
        checkQuick(true)
        chat.setSelectionLength(0)
        checkQuick(false)
        chat.setAutomatic(false)
        chat.setDraft("")
        try capture("chat-compact")
        click("Polish the abstract")
        precondition(sent == nil && input.string.contains("Polish"))
        click("Send message")
        precondition(sent?.1 == false && sent?.2 == false && input.string.isEmpty)
        chat.setAutomatic(true)
        precondition(chat.automatic)
        scope.selectItem(at: 1)
        precondition(scope.sendAction(scope.action, to: scope.target))
        chat.setSelectionLength(7)
        checkQuick(true)
        let fields = views(chat).compactMap { $0 as? NSTextField }
        precondition(fields.contains { $0.stringValue.contains("7 characters selected") })
        precondition(!fields.contains { $0.stringValue.contains("Select text in the editor before sending") })
        click("Translate")
        precondition(scope.indexOfSelectedItem == 1 && !chat.automatic && quick.last == "Translate")
        let prompt = "请精简摘要，保留公式与引文。\n最后说明修改原因。"
        input.insertText(prompt, replacementRange: NSRange(location: 0, length: 0))
        layout()
        precondition(chat.textView(input, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        precondition(sent?.0 == prompt && sent?.1 == true && sent?.2 == false)
        chat.setDraft(prompt)
        precondition(input.string == prompt && input.selectedRange().location == prompt.utf16.count)
        chat.setDraft("")
        precondition(!control("Send message").isEnabled)

        chat.configure(service: "Custom API", destination: "example.invalid · model", selection: "chapters/abstract.tex")
        chat.setUndoAvailable(true)
        chat.addUser(prompt)
        chat.setBusy(true)
        chat.addActivity("正在读取所选段落和参考文献。")
        chat.setStatus(String(repeating: "这是模拟的长错误，用于验证较窄窗口中可以滚动阅读完整消息。\n", count: 12))
        checkQuick(false)
        click("Close chat")
        precondition(stopped == 0 && closed == 1)
        click("Stop generation")
        precondition(stopped == 1)
        chat.setBusy(false)
        checkQuick(true)
        chat.addProposal(id: "selection", title: "abstract.tex", text: "- original\n+ revised")
        chat.setReviewPending(true, selection: true)
        checkQuick(false)
        precondition(control("Apply").title == "Apply")
        click("Apply")
        precondition(applied == "selection")
        chat.setReviewPending(false)
        checkQuick(true)
        chat.setSelectionLength(0)
        checkQuick(false)
        precondition(fields.contains { $0.stringValue.contains("Select text in the editor before sending") })
        chat.setStatus("")
        click("Undo last change")
        click("AI writing settings")
        click("New chat")
        precondition(undone == 1 && settings == 1 && reset == 1)
        chat.clear()
        scope.selectItem(at: 0)
        precondition(scope.sendAction(scope.action, to: scope.target))
        chat.setAutomatic(false)
        chat.configure(service: "Codex", destination: "Codex · ChatGPT", selection: "main.tex")
        host.setContentSize(NSSize(width: 636, height: 794))
        chat.addUser("请统一摘要和结论中描述透射峰的术语，保留现有引文。")
        chat.addActivity("Read main.tex and sections/conclusion.tex")
        chat.addActivity("Found two terms for the same feature")
        chat.addAssistant("建议统一用 “transmission peak”。摘要中首次给出完整名称，结论里沿用这一表述。两处引文和公式均保留。")
        chat.addProposal(id: "first", title: "main.tex", text: "- The maximum shifts to longer wavelengths.\n+ The transmission peak shifts to longer wavelengths.")
        chat.addProposal(id: "last", title: "sections/conclusion.tex", text: "- We track the resonance across all layers.\n+ We track the transmission peak across all layers.")
        chat.setStatus("2 proposed edits in 2 files")
        chat.setReviewPending(true)
        try capture("chat-conversation")
        host.setContentSize(NSSize(width: 370, height: 400))
        layout()
        click("Apply all")
        click("Discard")
        precondition(applied == "last" && discarded == 1)
        chat.setReviewPending(false)
        chat.addAssistant(String(repeating: "已核对所选段落，保留 \\cite{example} 和所有公式。\n", count: 80))
        chat.setStatus("")
        layout()
        let message = views(chat).compactMap { $0 as? NSTextView }.first { $0.string.hasPrefix("已核对") }!
        let scroll = message.enclosingScrollView!
        precondition(scroll.documentView!.bounds.height - scroll.contentView.bounds.maxY < 4)
        chat.clear()
        layout()
        precondition(!control("Polish the abstract").isHiddenOrHasHiddenAncestor)

        func textView(_ label: String) -> NSTextView {
            views(chat).compactMap { $0 as? NSTextView }.first { $0.accessibilityLabel() == label }!
        }
        func previewMode() -> NSSegmentedControl {
            views(chat).compactMap { $0 as? NSSegmentedControl }.first {
                $0.accessibilityLabel() == "Suggestion or changes"
            }!
        }
        func checkDefaultPreview() {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
            layout()
            precondition(previewMode().selectedSegment == 1)
            precondition(!textView("Changes to review").isHiddenOrHasHiddenAncestor)
            precondition(textView("Suggested LaTeX").isHiddenOrHasHiddenAncestor)
        }
        func preview(_ index: Int) {
            let mode = previewMode()
            mode.selectedSegment = index
            precondition(mode.sendAction(mode.action, to: mode.target))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
            layout()
        }
        let fragments = [
            ("", "At low temperatures, "),
            ("removed", "it can be clearly seen that "), ("", "the resonance peak "),
            ("removed", "undergoes a shift"), ("added", "shifts"), ("", " toward higher frequencies "),
            ("removed", "with increasing"), ("added", "as the"), ("", " magnetic field"),
            ("added", " increases"), ("", " (Fig.~\\ref{fig:shift}).\n\n"),
            ("removed", "This observation is in good agreement with"),
            ("added", "This trend agrees with"), ("", " the calculated spectrum "),
            ("removed", "over the entire range of temperatures that we studied"),
            ("added", "across the measured temperature range"), ("", " \\cite{model}.")
        ]
        let original = fragments.filter { $0.0 != "added" }.map { $0.1 }.joined()
        let suggestion = fragments.filter { $0.0 != "removed" }.map { $0.1 }.joined()
        var combined = "", spans = [[String: Any]]()
        for (kind, text) in fragments {
            if !kind.isEmpty { spans.append(["start": combined.utf16.count, "length": text.utf16.count, "kind": kind]) }
            combined += text
        }
        let result: [String: Any] = ["text": combined, "spans": spans]
        var edited = "", delayed: (([String: Any]?) -> Void)?
        chat.onSelectionDiff = { before, after, done in
            precondition(before == original)
            if after == suggestion { done(result) } else { delayed = done }
        }
        chat.onSelectionEdit = { edited = $0 }
        chat.onQuickEdit = { command in if command == "Custom" { chat.beginCustomEdit() } }
        chat.setDraft(draft)
        chat.setAutomatic(true)
        chat.setSelectionLength(original.count)
        click("Custom…")
        precondition(input.string.isEmpty && scope.title == "Selection" && !chat.automatic)
        precondition(host.firstResponder === input)
        checkQuick(false)
        precondition(!control("Send message").isEnabled)
        host.setContentSize(NSSize(width: 636, height: 594))
        layout()
        let customTop = bar.convert(bar.bounds, to: chat).minY - 12
        try capture("custom-edit", region: NSRect(x: 0, y: customTop, width: chat.bounds.width,
                                                  height: chat.bounds.height - customTop))
        host.setContentSize(NSSize(width: 370, height: 400))
        chat.setDraft("Only a custom instruction.")
        chat.clear(keepingDraft: true)
        precondition(input.string == "Only a custom instruction." && scope.title == "Selection")
        chat.setSelectionLength(0)
        precondition(!control("Send message").isEnabled)
        layout()
        click("Cancel custom edit")
        precondition(input.string == draft && scope.title == "Project" && chat.automatic)
        chat.setSelectionLength(original.count)
        click("Custom…")
        precondition(chat.textView(input, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        precondition(input.string == draft && scope.title == "Project" && chat.automatic)
        click("Custom…")
        chat.setDraft("Do not put this in the project draft.")
        scope.selectItem(at: 0)
        precondition(scope.sendAction(scope.action, to: scope.target))
        precondition(input.string == draft && scope.title == "Project" && chat.automatic)
        click("Custom…")
        chat.setDraft("请保留原文的引文和公式。")
        click("Send message")
        precondition(sent?.0 == "请保留原文的引文和公式。" && sent?.1 == true && sent?.2 == false)
        chat.setBusy(true)
        chat.setReviewPending(false)
        chat.setBusy(false)
        precondition(input.string == draft && scope.title == "Project" && chat.automatic)

        host.setContentSize(NSSize(width: 636, height: 594))
        chat.addUser("摘要和结果部分的术语是否一致？")
        chat.addAssistant("两处均使用 “resonance peak”。建议精简结果段的表述，保留图号和引用。")
        chat.addUser("Polish selection")
        chat.setStatus("")
        chat.setSelectionProposal(suggestion, original: original, id: "quick")
        checkQuick(false)
        let edit = textView("Suggested LaTeX")
        precondition(edit.isEditable && edit.string == suggestion && textView("Message").string == draft)
        precondition(views(chat).compactMap { $0 as? NSTextView }.contains { $0.string.contains("摘要和结果部分") })
        checkDefaultPreview()
        let comparison = textView("Changes to review")
        precondition(!comparison.isEditable && comparison.string == combined)
        let removed = (combined as NSString).range(of: "it can be clearly seen").location
        let added = (combined as NSString).range(of: "shifts").location
        precondition(comparison.textStorage?.attribute(.strikethroughStyle, at: removed, effectiveRange: nil) != nil)
        precondition(comparison.textStorage?.attribute(.backgroundColor, at: added, effectiveRange: nil) != nil)
        try capture("selection-review")
        preview(0)
        host.setContentSize(NSSize(width: 370, height: 400))
        let long = String(repeating: "补充内容：\\cite{model} and $\\Delta E$. \n", count: 180)
        edit.insertText(long, replacementRange: NSRange(location: 0, length: 0))
        layout()
        precondition(edited == long + suggestion && edit.frame.height > edit.enclosingScrollView!.contentSize.height)
        precondition(edit.convert(edit.visibleRect, to: chat).maxY <= control("Apply").convert(control("Apply").bounds, to: chat).minY)
        preview(1)
        precondition(delayed != nil)
        preview(0)
        edit.insertText("", replacementRange: NSRange(location: 0, length: edit.string.utf16.count))
        precondition(!control("Apply").isEnabled)
        edit.insertText("Revised text.", replacementRange: NSRange(location: 0, length: 0))
        precondition(edited == "Revised text." && control("Apply").isEnabled)
        click("Apply")
        precondition(applied == "quick" && edited == "Revised text.")
        chat.addActivity("Applied to main.tex")
        chat.clearSelectionProposal()
        checkQuick(true)
        precondition(input.string == draft && scope.title == "Project" && chat.automatic)
        chat.setSelectionProposal(suggestion, original: original, id: "second", shortening: true)
        delayed?(["text": "Stale response", "spans": []])
        checkDefaultPreview()
        precondition(textView("Changes to review").string == combined)
        preview(0)
        let next = textView("Suggested LaTeX")
        next.insertText(long, replacementRange: NSRange(location: 0, length: 0))
        precondition(views(chat).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Not shorter" })
        click("Discard")
        chat.setReviewPending(false)
        precondition(discarded == 2 && applied == "quick")
        precondition(!views(chat).compactMap { $0 as? NSTextView }.contains { $0.accessibilityLabel() == "Suggested LaTeX" })
        precondition(views(chat).compactMap { $0 as? NSTextView }.contains { $0.string == "Applied to main.tex" })
        precondition(input.string == draft && scope.title == "Project" && chat.automatic)

        // Exercise only native controls and callbacks, never a live provider.
        chat.clear()
        chat.setSelectionLength(0)
        chat.setAutomatic(false)
        chat.setUndoAvailable(false)
        sent = nil
        let model = "gpt-6.3-astra"
        var modelRequests = 0, chosen = "", levels = [String?]()
        chat.onModels = { modelRequests += 1 }
        chat.onModel = { chosen = $0 }
        chat.onEffort = { levels.append($0) }
        chat.configure(service: "OpenAI API", destination: "api.openai.com · " + model, selection: "main.tex")
        chat.setModel(model, efforts: WritingModelOptions.efforts(model), selected: "high")
        let picker = control("Choose model")
        let effort = control("Reasoning effort") as! NSPopUpButton
        let agents = control("Multi-agent")
        var toggles = [Bool]()
        chat.onMultiAgent = { toggles.append($0) }
        precondition(agents.isHidden && agents.state == .off)
        chat.setMultiAgent(available: true, enabled: false)
        precondition(agents.state == .off && agents.isEnabled && agents.toolTip?.contains("API costs") == true)
        click("Multi-agent")
        layout()
        precondition(agents.state == .on && toggles == [true] && sent == nil)
        precondition(fields.contains { !$0.isHidden && $0.stringValue.contains("API costs") })
        precondition(picker.title == model && effort.title == "High")
        precondition(effort.itemTitles == ["Default", "Low", "Medium", "High", "XHigh", "Max"])
        for width in [370, 393, 394, 500, 633, 634, 636, 745, 746, 820] {
            host.setContentSize(NSSize(width: width, height: width < 600 ? 400 : 650))
            layout()
            precondition(!picker.isHiddenOrHasHiddenAncestor && !effort.isHiddenOrHasHiddenAncestor)
            precondition(picker.frame.width > 100 && effort.frame.width > 65)
            precondition(!agents.isHiddenOrHasHiddenAncestor && agents.state == .on)
            precondition(agents.imagePosition == (width < 394 ? .imageOnly : .imageLeading))
        }
        host.setContentSize(NSSize(width: 636, height: 594))
        try capture("chat-models")
        scope.selectItem(at: 1)
        precondition(scope.sendAction(scope.action, to: scope.target))
        layout()
        precondition(agents.isHidden && !agents.isEnabled && toggles == [true])
        scope.selectItem(at: 0)
        precondition(scope.sendAction(scope.action, to: scope.target))
        precondition(agents.state == .on)
        chat.setReviewPending(true)
        precondition(agents.isHiddenOrHasHiddenAncestor && !agents.isEnabled)
        chat.setReviewPending(false)
        click("Choose model")
        precondition(modelRequests == 1)
        chat.setLoadingModels(true)
        precondition(!picker.isEnabled && !agents.isEnabled)
        chat.setLoadingModels(false)
        precondition(picker.isEnabled && picker.title == model)
        // Dispatch the menu item's native action without entering a modal menu loop.
        let item = NSMenuItem(title: "gpt-6-luna", action: NSSelectorFromString("pickModel:"), keyEquivalent: "")
        precondition(NSApp.sendAction(item.action!, to: chat, from: item) && chosen == item.title)
        for title in ["Max", "Default", "High"] {
            effort.selectItem(withTitle: title)
            precondition(effort.sendAction(effort.action, to: effort.target))
        }
        precondition(levels == ["max", nil, "high"] && sent == nil)
        precondition(agents.state == .on && toggles == [true])
        click("Multi-agent")
        precondition(agents.state == .off && toggles == [true, false])
        chat.setMultiAgent(available: false, enabled: true)
        precondition(agents.isHidden && agents.state == .off && !agents.isEnabled)
        chat.setModel("example-model", efforts: [], selected: "high")
        layout()
        precondition(effort.isHiddenOrHasHiddenAncestor)
        chat.setModel(model, efforts: WritingModelOptions.efforts(model), selected: "high")
        chat.setMultiAgent(available: true, enabled: false)

        let language = control("Dictation language")
        precondition(language.title == "Auto" && language.toolTip?.contains("Chinese and English") == true)
        let other = WritingChatView(frame: .zero)
        func languageTitle(_ view: WritingChatView) -> String? {
            views(view).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Dictation language" }?.title
        }
        func chooseLanguage(_ code: String) {
            let item = NSMenuItem(title: code, action: NSSelectorFromString("language:"), keyEquivalent: "")
            item.representedObject = code
            precondition(NSApp.sendAction(item.action!, to: chat, from: item))
        }
        chooseLanguage("zh-CN")
        precondition(language.title == "中文" && languageTitle(other) == "中文")
        precondition(languageTitle(WritingChatView(frame: .zero)) == "中文")
        chooseLanguage("en-US")
        precondition(language.title == "EN" && languageTitle(other) == "EN")
        chooseLanguage("mul")
        precondition(language.title == "Auto" && languageTitle(other) == "Auto")
        let originalDraft = "请检查这篇论文。"
        chat.setDraft(originalDraft)
        input.setSelectedRange((originalDraft as NSString).range(of: "这篇论文"))
        click("Dictate message")
        layout()
        precondition(recordings.count == 1 && !control("Send message").isEnabled && !input.isEditable)
        precondition(recordings[0].locale?.identifier == "mul" && !language.isEnabled)
        precondition(!picker.isEnabled && !effort.isEnabled && !agents.isEnabled)
        precondition(fields.contains { !$0.isHidden && $0.stringValue == "Preparing…" })
        let meter = views(chat).first { $0.accessibilityLabel() == "Microphone level" }!
        let speech = textView("Live transcript")
        for sample in 0..<115 {
            let t = Double(sample)
            recordings[0].report?(.level(Float(abs(sin(t * 0.76) * sin(t * 0.178) * cos(t * 0.064)))))
        }
        let partial = "重点比较 abstract 和 conclusion 里的 transmission peak，保留公式和引用。"
        recordings[0].report?(.partial(partial))
        for width in [370, 636] {
            host.setContentSize(NSSize(width: width, height: width == 370 ? 400 : 594))
            layout()
            precondition(!meter.isHiddenOrHasHiddenAncestor && meter.frame.width > 90)
            precondition(!speech.isHiddenOrHasHiddenAncestor && speech.string == partial)
            precondition(fields.contains { !$0.isHidden && $0.stringValue == "Listening" })
        }
        let composer = language.superview!
        let topOfComposer = composer.convert(composer.bounds, to: chat).minY - 15
        try capture("chat-dictation", region: NSRect(x: 0, y: topOfComposer, width: chat.bounds.width,
                                                       height: chat.bounds.height - topOfComposer))
        recordings[0].report?(.partial("摘要和"))
        precondition(chat.textView(input, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        precondition(chat.draft == originalDraft && sent == nil)
        click("Finish dictation")
        layout()
        precondition(recordings[0].stopped && !control("Send message").isEnabled)
        precondition(control("Finish dictation").isHidden && !control("Finish dictation").isEnabled)
        precondition(meter.isHidden && speech.string == "摘要和" && !speech.isHiddenOrHasHiddenAncestor)
        precondition(fields.contains { !$0.isHidden && $0.stringValue == "Transcribing…" })
        recordings[0].report?(.final("摘要和结论"))
        precondition(input.isEditable && chat.draft == "请检查摘要和结论。" && sent == nil)
        precondition(picker.isEnabled && effort.isEnabled && control("Send message").isEnabled)
        precondition(speech.isHiddenOrHasHiddenAncestor && speech.string.isEmpty)
        chooseLanguage("en-US")
        click("Dictate message")
        precondition(recordings[1].locale?.identifier == "en-US")
        precondition(chat.textView(input, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        precondition(recordings[1].cancelled && input.isEditable && sent == nil)

        chat.setDraft("")
        host.setContentSize(NSSize(width: 370, height: 400))
        click("Dictate message")
        recordings[2].report?(.level(0))
        recordings[2].report?(.partial(String(repeating: "Some text ", count: 50)))
        layout()
        precondition(!speech.isHiddenOrHasHiddenAncestor && !meter.isHidden && chat.draft.isEmpty)
        click("Finish dictation")
        layout()
        click("Cancel dictation")
        recordings[2].report?(.final("Cancelled input"))
        precondition(recordings[2].cancelled && input.isEditable && chat.draft.isEmpty && sent == nil)

        // Finish, then immediately dictate again. A focus change must not
        // silently reselect the last recording and overwrite it on the next click.
        chooseLanguage("mul")
        let firstTake = "先帮我检查摘要和结论是否一致。"
        let secondTake = "保留所有公式和参考文献。"
        click("Dictate message")
        recordings.last!.report?(.partial(firstTake))
        click("Finish dictation")
        recordings.last!.report?(.final(firstTake))
        layout()
        precondition(chat.draft == firstTake && input.selectedRange() == NSRange(location: firstTake.utf16.count, length: 0))
        host.makeFirstResponder(nil)
        chat.focus()
        click("Dictate message")
        recordings.last!.report?(.partial(secondTake))
        layout()
        precondition(chat.draft == firstTake && speech.string == secondTake)
        click("Finish dictation")
        recordings.last!.report?(.final(secondTake))
        layout()
        precondition(chat.draft == firstTake + secondTake && sent == nil && input.selectedRange().length == 0)

        // Long transcripts follow new words until the user scrolls up.
        click("Dictate message")
        let longTake = String(repeating: "请仔细检查这一段文字是否准确。", count: 25)
        recordings.last!.report?(.segment(longTake))
        layout()
        let liveClip = speech.enclosingScrollView!.contentView
        precondition(liveClip.bounds.minY > 100 && speech.bounds.height - liveClip.bounds.maxY < 4)
        liveClip.scroll(to: NSPoint(x: 0, y: 40))
        recordings.last!.report?(.partial("最后一句。"))
        layout()
        precondition(abs(liveClip.bounds.minY - 40) < 1, "New text forced the preview away from earlier speech")
        precondition(speech.string == longTake + "最后一句。")
        liveClip.scroll(to: NSPoint(x: 0, y: speech.bounds.height - liveClip.bounds.height))
        recordings.last!.report?(.partial(String(repeating: "最后一段仍在识别。", count: 7)))
        layout()
        precondition(speech.bounds.height - liveClip.bounds.maxY < 4, "Preview did not resume following new speech")
        liveClip.scroll(to: NSPoint(x: 0, y: 40))
        click("Finish dictation")
        layout()
        precondition(abs(liveClip.bounds.minY - 40) < 1)
        recordings.last!.report?(.final("更新最后一句。"))
        layout()
        precondition(chat.draft == firstTake + secondTake + longTake + "更新最后一句。" && sent == nil)
        precondition(input.selectedRange() == NSRange(location: chat.draft.utf16.count, length: 0))
        precondition(input.bounds.height - input.visibleRect.maxY < 4)

        // A full highlight on refocus must not replace previous dictation.
        chat.setDraft("")
        click("Dictate message")
        click("Finish dictation")
        recordings.last!.report?(.final("Please compare"))
        input.selectAll(nil)
        click("Dictate message")
        click("Finish dictation")
        recordings.last!.report?(.final("the two sections."))
        layout()
        precondition(chat.draft == "Please compare the two sections." && sent == nil)
        chat.setDraft("")
        host.setContentSize(NSSize(width: 636, height: 594))
        chat.addUser("请核对摘要与结论是否一致，保留所有公式和引用。")
        chat.addActivity("Read main.tex · lines 1–60")
        chat.addActivity("Read sections/abstract.tex and sections/conclusion.tex")
        var pauses = 0, resumes = 0
        chat.onPause = { pauses += 1 }
        chat.onContinue = { resumes += 1 }
        chat.setBusy(true)
        chat.showPause(true)
        layout()
        precondition(!picker.isEnabled && !effort.isEnabled && !agents.isEnabled && control("Dictate message").isHiddenOrHasHiddenAncestor)
        click("Pause request")
        precondition(pauses == 1 && stopped == 1)
        chat.showPause(false)
        chat.setPaused(true)
        precondition(!agents.isEnabled && agents.isHiddenOrHasHiddenAncestor)
        chat.setStatus("The connection was interrupted. Continue from the last step when you’re ready.")
        try capture("chat-continue")
        host.setContentSize(NSSize(width: 370, height: 400))
        layout()
        precondition(picker.isHiddenOrHasHiddenAncestor && control("Send message").isHiddenOrHasHiddenAncestor)
        click("Continue")
        precondition(resumes == 1 && sent == nil)
        chat.setPaused(false)
        chat.setBusy(true)
        layout()
        precondition(control("Continue").isHiddenOrHasHiddenAncestor)
        chat.setPaused(true)
        click("End task")
        precondition(stopped == 2 && resumes == 1 && sent == nil)
        chat.setPaused(false)
        chat.setStatus("")
        layout()
        // The lower half of a vertically split preview must leave room for
        // the transcript while all pinned controls remain reachable.
        let sizes = [NSSize(width: 370, height: 256), NSSize(width: 370, height: 290),
                     NSSize(width: 500, height: 330), NSSize(width: 700, height: 400)]
        let transcript = views(chat).compactMap { $0 as? NSScrollView }.first { $0.accessibilityLabel() == "Conversation" }!
        let pinned = [composer, bar, textView("Chat status").enclosingScrollView!,
                      control("Continue").superview!, control("Apply all").superview!]
        func splits(_ state: String, verify: () -> Void = {}) throws {
            for size in sizes {
                host.setContentSize(size)
                layout()
                let shown = pinned.filter { !$0.isHiddenOrHasHiddenAncestor }
                precondition(transcript.frame.height >= (size.height < 290 ? 43 : 55), "\(state) \(size) \(transcript.frame)")
                for panel in shown {
                    precondition(chat.bounds.contains(panel.frame) && !transcript.frame.intersects(panel.frame))
                    precondition(!shown.contains { $0 !== panel && $0.frame.intersects(panel.frame) })
                }
                if size.height == 256 || state == "welcome" {
                    try capture("chat-split-\(state)-\(Int(size.height))")
                }
                verify()
            }
        }
        chat.clear()
        chat.setSelectionLength(0)
        try splits("welcome") {
            for name in ["Summarize the main argument", "Polish the abstract", "Check notation across sections"] {
                let item = control(name)
                precondition(!item.isHiddenOrHasHiddenAncestor && item.visibleRect == item.bounds, name)
            }
        }
        click("Polish the abstract")
        precondition(chat.draft.contains("Polish") && sent == nil)
        chat.setDraft("")
        chat.setSelectionLength(310)
        try splits("quick") { checkQuick(true) }
        chat.addUser("核对两处术语。")
        chat.addAssistant(String(repeating: "请检查方程式和参考文献。\n", count: 26) + "两处术语一致。")
        chat.setDraft(String(repeating: "Please check this passage.\n", count: 10) + "Keep all equations.")
        chat.setStatus(String(repeating: "The service is unavailable. ", count: 10))
        try splits("long") {
            precondition(transcript.documentView!.frame.height - transcript.contentView.bounds.maxY < 4)
            precondition(!control("Translate").isHiddenOrHasHiddenAncestor && input.visibleRect.height >= 19)
        }
        chat.setBusy(true)
        chat.showPause(true)
        chat.setStatus("Step 4 · Waiting for reply… · 12s")
        try splits("busy") { precondition(control("Pause request").isEnabled) }
        chat.setPaused(true)
        chat.setStatus("The connection was interrupted. Continue from the last step when you’re ready.")
        try splits("paused") { precondition(!control("Continue").isHiddenOrHasHiddenAncestor) }
        chat.setPaused(false)
        chat.showPause(false)
        chat.setStatus("")
        chat.setSelectionProposal(suggestion, original: original, id: "compact")
        checkDefaultPreview()
        try splits("review") {
            precondition(!control("Apply").isHiddenOrHasHiddenAncestor)
            let pane = textView("Changes to review").enclosingScrollView!
            precondition(pane.visibleRect == pane.bounds && pane.bounds.height >= 60)
        }
        chat.setReviewPending(false)
        click("Dictate message")
        recordings.last!.report?(.level(0.4))
        recordings.last!.report?(.partial(String(repeating: "Keep the equations intact. ", count: 8)))
        try splits("voice") {
            precondition(!meter.isHidden && speech.visibleRect.height >= 40 && input.visibleRect.height >= 36,
                         "\(chat.frame.size) \(meter.isHidden) \(speech.visibleRect) \(input.visibleRect)")
        }
        click("Cancel dictation")
        chat.clear()
        print("Split chat passed at 370×256, 370×290, 500×330 and 700×400 with simulated draft, voice and review.")
        // Removing a chat from its window must cancel audio, even when
        // a transcription callback has already been queued.
        chat.setDraft(originalDraft)
        chooseLanguage("zh-CN")
        click("Dictate message")
        let removedInput = recordings.last!
        precondition(removedInput.locale?.identifier == "zh-CN")
        removedInput.report?(.partial("临时输入"))
        host.contentView = NSView()
        removedInput.report?(.final("迟到的识别结果"))
        precondition(removedInput.cancelled && input.isEditable && chat.draft == originalDraft && sent == nil)
        print("Consecutive dictations preserve draft and caret. Long transcripts respect manual scrolling.")
        chooseLanguage("mul")
        print("Simulated bilingual dictation, per-app language choice, audio meter and pending transcription passed.")
        host.close()
        print("Chat model, effort, project-only multi-agent toggle, pause, continue, end task and simulated voice input passed.")
        print("Project chat passed with isolated fixtures, editable suggestions, inline comparison, draft recovery and narrow layouts.")
    }
}
