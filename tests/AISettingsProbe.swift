import Cocoa

// cfprefsd can share values across temporary homes with the same executable
// name. Keep the probe's settings entirely in memory, including on repeat runs.
private final class InMemoryDefaults: UserDefaults {
    private var values = [String: Any]()
    override func object(forKey name: String) -> Any? { values[name] }
    override func dictionary(forKey name: String) -> [String: Any]? { values[name] as? [String: Any] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func synchronize() -> Bool { true }
}

// No Security framework, CLI or network calls. The probe cannot read real keys.
final class CodexWriter {
    enum Provider {
        case codex, api, compatible(URL, String)
        var account: String {
            switch self {
            case .codex: fatalError("Codex must not access an API key")
            case .api: return "official"
            case .compatible(let url, _): return url.absoluteString
            }
        }
    }

    static func endpoint(_ value: String, format: String) throws -> URL {
        guard var parts = URLComponents(string: value), parts.host != nil, parts.scheme == "https",
              parts.query == nil, parts.fragment == nil, parts.user == nil, parts.password == nil
        else { throw CocoaError(.fileReadInvalidFileName) }
        if parts.path.hasSuffix("/v1") {
            parts.path += format == "chat" ? "/chat/completions" : "/" + format
        }
        return parts.url!
    }

    static var requests = [String]()
    static var listAvailable = true
    static var rejectKey = false
    static func rejectedKey(_ error: Error) -> Bool { rejectKey }
    static var pauseListing = false
    static var pendingListing: (() -> Void)?
    static var draftUsed = false
    static func modelsURL(for provider: Provider) -> URL? {
        if case .api = provider { return URL(string: "https://api.openai.com/v1/models") }
        guard case .compatible(let endpoint, _) = provider, endpoint.scheme == "https" else { return nil }
        return endpoint
    }
    func cancel() {}
    func listModels(for provider: Provider, openAIKey: String? = nil, completion: @escaping (Result<[String], Error>) -> Void) {
        Self.requests.append(provider.account)
        Self.draftUsed = openAIKey != nil
        if let openAIKey { precondition(provider.account == "official" && openAIKey == "fixture-official") }
        let reply = {
            if !Self.listAvailable { completion(.failure(CocoaError(.fileReadUnknown))) }
            else if case .api = provider { completion(.success(["embedding-example","gpt-sample","official-model"])) }
            else { completion(.success(["demo-1", "demo-2"])) }
        }
        if Self.pauseListing { Self.pendingListing = reply }
        else { DispatchQueue.main.async(execute: reply) }
    }

    private static let lock = NSLock()
    private static var reads = 0
    private static var secrets = [String:String]()
    static var state: (reads: Int, secrets: [String:String]) {
        lock.lock()
        defer { lock.unlock() }
        return (reads, secrets)
    }

    static func hasKey(for provider: Provider) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        reads += 1
        return secrets[provider.account] != nil
    }
    static func saveKey(_ key: String, for provider: Provider) throws {
        lock.lock()
        defer { lock.unlock() }
        if key == "simulate-failure" { throw CocoaError(.fileWriteNoPermission) }
        secrets[provider.account] = key
    }
    static func addKeyIfMissing(_ key: String, for provider: Provider) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if key == "simulate-failure" { throw CocoaError(.fileWriteNoPermission) }
        guard secrets[provider.account] == nil else { return false }
        secrets[provider.account] = key
        return true
    }
    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        secrets = [:]
        reads = 0
    }
    static func deleteKey(for provider: Provider) throws {
        lock.lock()
        defer { lock.unlock() }
        secrets.removeValue(forKey: provider.account)
    }
}

@main enum AISettingsProbe {
    static func provisioning() throws {
        let defaults = InMemoryDefaults()
        WritingAISettings.preferences = defaults
        defer { CodexWriter.reset() }
        let key = "LaTeXDesk.AIWriting"
        let input = ["address":"https://provider.example/v1", "format":"chat", "model":"mock-model", "apiKey":"fixture-first"]
        let endpoint = "https://provider.example/v1/chat/completions"
        func provision(_ updates: [String:String] = [:]) throws -> WritingAISettings.Provisioning {
            let pipe = Pipe()
            let data = try JSONEncoder().encode(input.merging(updates) { _, value in value })
            DispatchQueue.global().async {
                try? pipe.fileHandleForWriting.write(contentsOf: data)
                try? pipe.fileHandleForWriting.close()
            }
            return WritingAISettings.configureCustomAPI(from: pipe.fileHandleForReading)
        }
        precondition(WritingAISettings.configureCustomAPI(from: .nullDevice) == .invalid)
        for invalid in [["format":"unknown"], ["model":" "], ["apiKey":""], ["apiKey":"bad key"],
                        ["address":"http://localhost/v1"], ["address":"https://user:pass@example.invalid/v1"],
                        ["address":"https://example.invalid/fixture-first"], ["model":"text-fixture-first"],
                        ["address":"https://example.invalid/v1?q=x"], ["additional":"ignored"],
                        ["apiKey":String(repeating:"x", count:17000)]] {
            let result = try provision(invalid)
            precondition(result == .invalid)
        }
        let failed = try provision(["apiKey":"simulate-failure"])
        precondition(failed == .failed && defaults.object(forKey: key) == nil && CodexWriter.state.secrets.isEmpty)
        let first = try provision()
        let current = try WritingAISettings.current()
        precondition(first == .configured && current.title == "Codex")
        let stored = defaults.dictionary(forKey:key) as! [String:String]
        precondition(stored["address"] == input["address"] && stored["format"] == "chat" &&
            stored["customModel"] == input["model"] && !stored.values.contains("fixture-first") && stored["apiKey"] == nil)
        let second = try provision(["apiKey":"fixture-second"])
        precondition(second == .existing && CodexWriter.state.secrets == [endpoint:"fixture-first"])
        for changed in [["address":"https://other.example/v1"], ["model":"new-model"], ["format":"messages"]] {
            let result = try provision(changed)
            precondition(result == .conflict)
        }
        precondition(defaults.dictionary(forKey:key) as? [String:String] == stored)
        defaults.set(["provider":"openAI", "openAIModel":"user-preset"], forKey:key)
        let existing = try provision(["apiKey":"fixture-other"])
        let preferred = try WritingAISettings.current()
        precondition(existing == .existing && preferred.title == "OpenAI API" && preferred.model == "user-preset")
        precondition(CodexWriter.state.secrets == [endpoint:"fixture-first"])
        print("Bounded custom API pipe, validation, preferred service and create-only credential checks passed.")
    }
    static func waitFor(_ name: String, _ check: () -> Bool) {
        let deadline = Date().addingTimeInterval(6)
        while !check() {
            precondition(Date() < deadline, "Timed out waiting for \(name)")
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().path
        precondition(root.hasPrefix("/private/tmp/latex-desk-ai-settings.")
                     && ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] == root)
        try provisioning()
        if CommandLine.arguments.contains("--provisioning") { return }
        WritingAISettings.preferences = InMemoryDefaults()
        NSApplication.shared.setActivationPolicy(.prohibited)
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 750, height: 520),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.center()
        defer { host.close() }
        var done = false
        func present() {
            done = false
            WritingAISettings.present(on: host) { done = true }
            waitFor("sheet") { host.attachedSheet != nil }
        }
        var all: [NSView] { host.attachedSheet!.contentView!.subviews }
        func control<T: NSView>(_ type: T.Type) -> T { all.compactMap { $0 as? T }.first! }
        func button(_ title: String) -> NSButton { all.compactMap { $0 as? NSButton }.first { $0.title == title }! }
        var fields: [NSTextField] { all.compactMap { $0 as? NSTextField }.filter { $0.isEditable } }
        var address: NSTextField { fields[0] }
        var model: NSTextField { fields[1] }
        var secret: NSSecureTextField { control(NSSecureTextField.self) }
        var tabs: NSSegmentedControl { control(NSSegmentedControl.self) }
        var protocolPicker: NSPopUpButton { control(NSPopUpButton.self) }
        var choices: NSPopUpButton { all.compactMap { $0 as? NSPopUpButton }.first { $0.pullsDown }! }
        func checkLayout() {
            let content = host.attachedSheet!.contentView!
            content.layoutSubtreeIfNeeded()
            let shown = all.filter { !$0.isHidden && ($0 is NSControl || $0 is NSBox) }
            for (i, view) in shown.enumerated() {
                precondition(content.bounds.contains(view.frame), "Control is outside the visible panel.")
                for other in shown.dropFirst(i + 1) {
                    let overlap = view.frame.intersection(other.frame)
                    precondition(overlap.isEmpty, "Overlapping settings controls")
                }
                if let label = view as? NSTextField, !label.isEditable {
                    let measured = label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: label.frame.width, height: 500))
                    precondition(measured.height <= label.frame.height + 2, "Settings text is clipped")
                }
            }
        }
        func choose(_ index: Int) {
            tabs.selectedSegment = index
            tabs.sendAction(tabs.action, to: tabs.target)
            if index == 1 || index == 3 || (index == 2 && !address.stringValue.isEmpty) { ready() }
        }
        func ready() { waitFor("key status") { button("Save").isEnabled } }
        func edit(_ field: NSTextField, _ text: String) {
            field.stringValue = text
            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        func close(_ name: String = "Save") {
            button(name).performClick(nil)
            waitFor("sheet closed") { done && host.attachedSheet == nil }
        }

        let initial = try WritingAISettings.current()
        precondition(initial.title == "Codex" && initial.destination == "Codex · ChatGPT")
        present()
        checkLayout()
        precondition(tabs.selectedSegment == 0 && secret.isHidden && CodexWriter.state.reads == 0)
        choose(1)
        checkLayout()
        precondition(model.stringValue.isEmpty && !secret.isHidden && address.isHidden)
        precondition(!button("Models…").isEnabled && CodexWriter.requests.isEmpty)
        button("Save").performClick(nil)
        precondition(!done && button("Save").isEnabled)
        edit(model, "official")
        edit(secret, "fixture-official")
        precondition(button("Models…").isEnabled && CodexWriter.requests.isEmpty)
        button("Models…").performClick(nil)
        waitFor("OpenAI draft key choices") { !choices.isHidden }
        precondition(CodexWriter.requests == ["official"] && CodexWriter.draftUsed)
        precondition(CodexWriter.state.secrets.isEmpty && model.stringValue == "official")
        precondition(choices.itemTitles[1] == "official-model")
        checkLayout()
        button("Save").performClick(nil)
        precondition(!done && CodexWriter.state.secrets.isEmpty)
        choices.menu?.performActionForItem(at: 1)
        precondition(model.stringValue == "official-model" && CodexWriter.state.secrets.isEmpty)
        checkLayout()
        close()
        let reads = CodexWriter.state.reads
        let official = try WritingAISettings.current()
        precondition(official.title == "OpenAI API" && official.destination == "api.openai.com · official-model")
        precondition(CodexWriter.state.reads == reads && CodexWriter.state.secrets["official"] == "fixture-official")

        present()
        ready()
        precondition(secret.stringValue.isEmpty && button("Delete Key").isEnabled)
        waitFor("automatic OpenAI model list") { !choices.isHidden }
        precondition(CodexWriter.requests == ["official","official"] && !CodexWriter.draftUsed)
        precondition(model.stringValue == "official-model")
        edit(secret, "fixture-official")
        precondition(choices.isHidden && CodexWriter.requests.count == 2)
        CodexWriter.pauseListing = true
        button("Save").performClick(nil)
        precondition(!done && CodexWriter.requests.count == 3 && CodexWriter.pendingListing != nil)
        CodexWriter.pauseListing = false
        choose(0)
        CodexWriter.pendingListing?()
        CodexWriter.pendingListing = nil
        precondition(choices.isHidden && secret.stringValue.isEmpty && tabs.selectedSegment == 0)
        CodexWriter.listAvailable = false
        choose(1)
        waitFor("OpenAI model list permission failure") { !all.contains { ($0 as? NSButton)?.title == "Checking…" } }
        precondition(choices.isHidden && button("Models…").isEnabled)
        precondition(model.stringValue == "official-model" && CodexWriter.requests.count == 4)
        CodexWriter.rejectKey = true
        edit(secret, "fixture-official")
        for _ in 1...2 {
            button("Save").performClick(nil)
            waitFor("invalid OpenAI key") { !done && !all.contains { ($0 as? NSButton)?.title == "Checking…" } }
        }
        precondition(!done && CodexWriter.requests.count == 6)
        CodexWriter.rejectKey = false
        edit(secret, "")
        button("Models…").performClick(nil)
        waitFor("restricted saved key") { !all.contains { ($0 as? NSButton)?.title == "Checking…" } }
        edit(model, "sk-should-never-be-a-model")
        button("Save").performClick(nil)
        precondition(!done)
        edit(model, "official-model")
        close()
        CodexWriter.listAvailable = true
        present()
        ready()
        waitFor("reloaded official model list") { !choices.isHidden }
        precondition(CodexWriter.requests.count == 8)
        CodexWriter.requests.removeAll()
        choose(2)
        precondition(choices.isHidden)
        checkLayout()
        precondition(!button("Models…").isEnabled)
        precondition(!address.isHidden && !button("Save").isEnabled && protocolPicker.indexOfSelectedItem == 0)
        edit(address, "https://token@example.invalid/v1")
        precondition(!button("Save").isEnabled)
        edit(address, "https://example.invalid/v1")
        ready()
        precondition(!button("Models…").isEnabled)
        edit(model, "sample-model")
        edit(secret, "fixture-stale")
        edit(address, "https://other.example.invalid/v1")
        ready()
        precondition(secret.stringValue.isEmpty && !button("Delete Key").isEnabled)
        edit(secret, "fixture-stale")
        protocolPicker.selectItem(at: 1)
        protocolPicker.sendAction(protocolPicker.action, to: protocolPicker.target)
        ready()
        precondition(secret.stringValue.isEmpty)
        edit(secret, "simulate-failure")
        button("Save").performClick(nil)
        ready()
        let unchanged = try WritingAISettings.current()
        precondition(unchanged.title == "OpenAI API")
        edit(secret, "fixture-custom")
        close()
        let custom = try WritingAISettings.current()
        precondition(custom.title == "Custom API" && custom.destination == "other.example.invalid · sample-model")
        let customAccount = "https://other.example.invalid/v1/responses"
        precondition(CodexWriter.state.secrets == ["official":"fixture-official", customAccount:"fixture-custom"])

        present()
        ready()
        precondition(CodexWriter.requests.isEmpty && button("Models…").isEnabled)
        edit(secret, "unsaved")
        precondition(!button("Models…").isEnabled)
        edit(secret, "")
        edit(address, "https://another.example.invalid/v1")
        ready()
        precondition(!button("Models…").isEnabled)
        edit(address, "https://other.example.invalid/v1")
        ready()
        precondition(CodexWriter.requests.isEmpty && button("Models…").isEnabled)
        CodexWriter.listAvailable = false
        let list = button("Models…")
        list.performClick(nil)
        waitFor("unsupported model list") { list.isEnabled }
        precondition(model.stringValue == "sample-model")
        CodexWriter.listAvailable = true
        button("Models…").performClick(nil)
        let choice = all.compactMap { $0 as? NSPopUpButton }.first { $0.pullsDown }!
        waitFor("model choices") { !choice.isHidden }
        checkLayout()
        precondition(model.stringValue == "sample-model" && tabs.selectedSegment == 2)
        choice.menu?.performActionForItem(at: 2)
        precondition(model.stringValue == "demo-2")
        let pendingModel = try WritingAISettings.current()
        precondition(pendingModel.model == "sample-model")
        close("Cancel")
        precondition(CodexWriter.requests == [customAccount, customAccount])

        // The fixed DeepSeek endpoint is a fourth service, independent of
        // both the school's custom provider and the built-in OpenAI account.
        present()
        ready()
        precondition(tabs.segmentCount == 4 && tabs.label(forSegment: 3) == "DeepSeek")
        edit(secret, "fixture-stale")
        choose(3)
        checkLayout()
        let captions = all.compactMap { $0 as? NSTextField }.filter { !$0.isHidden && !$0.isEditable }.map(\.stringValue)
        precondition(captions.contains { $0.contains("DeepSeek") && $0.contains("api.deepseek.com") })
        precondition(captions.contains { $0.contains("API charges") })
        precondition(model.stringValue == "deepseek-flash" && secret.stringValue.isEmpty && !button("Delete Key").isEnabled)
        precondition(address.isHidden && protocolPicker.isHidden)
        button("Save").performClick(nil)
        precondition(!done && button("Save").isEnabled)
        let uncommitted = try WritingAISettings.current()
        precondition(uncommitted.title == "Custom API")
        edit(secret, "fixture-deepseek")
        close()
        let deepSeek = try WritingAISettings.current()
        let deepSeekAccount = "https://api.deepseek.com/chat/completions"
        guard case .compatible(let url, let format) = deepSeek.provider else { fatalError("Wrong DeepSeek provider") }
        precondition(url.absoluteString == deepSeekAccount && format == "chat")
        precondition(deepSeek.title == "DeepSeek" && deepSeek.destination == "api.deepseek.com · deepseek-flash")
        precondition(CodexWriter.state.secrets == [
            "official":"fixture-official", customAccount:"fixture-custom", deepSeekAccount:"fixture-deepseek"
        ])
        present()
        ready()
        precondition(tabs.selectedSegment == 3 && secret.stringValue.isEmpty && button("Delete Key").isEnabled)
        edit(model, "another-model")
        close()
        present()
        ready()
        precondition(model.stringValue == "another-model")
        button("Delete Key").performClick(nil)
        choose(2)
        precondition(model.stringValue == "sample-model" && address.stringValue == "https://other.example.invalid/v1")
        precondition(protocolPicker.indexOfSelectedItem == 1 && button("Delete Key").isEnabled)
        choose(3)
        precondition(model.stringValue == "another-model" && button("Delete Key").isEnabled)
        button("Delete Key").performClick(nil)
        close()
        precondition(CodexWriter.state.secrets == ["official":"fixture-official", customAccount:"fixture-custom"])
        present()
        ready()
        choose(2)
        close()

        present()
        ready()
        precondition(secret.stringValue.isEmpty && button("Delete Key").isEnabled)
        button("Delete Key").performClick(nil)
        precondition(!secret.isEnabled)
        button("Undo").performClick(nil)
        precondition(secret.isEnabled)
        button("Delete Key").performClick(nil)
        close("Cancel")
        precondition(CodexWriter.state.secrets[customAccount] != nil)
        present()
        ready()
        button("Delete Key").performClick(nil)
        close()
        precondition(CodexWriter.state.secrets == ["official":"fixture-official"])
        present()
        ready()
        choose(0)
        close()
        present()
        choose(1)
        precondition(model.stringValue == "official-model")
        choose(2)
        precondition(address.stringValue == "https://other.example.invalid/v1" && model.stringValue == "sample-model")
        precondition(protocolPicker.indexOfSelectedItem == 1 && secret.stringValue.isEmpty)
        close()
        let final = try WritingAISettings.current()
        precondition(final.title == "Custom API")
        present()
        ready()
        protocolPicker.selectItem(at: 2)
        protocolPicker.sendAction(protocolPicker.action, to: protocolPicker.target)
        ready()
        close()
        let messages = try WritingAISettings.current()
        precondition(messages.provider.account == "https://other.example.invalid/v1/messages")
        let saved = WritingAISettings.preferences.dictionary(forKey: "LaTeXDesk.AIWriting") as! [String:String]
        precondition(Set(saved.keys) == Set(["provider", "openAIModel", "customModel", "deepSeekModel", "address", "format"]))
        precondition(saved["deepSeekModel"] == "another-model")
        precondition(!saved.values.contains { $0.contains("fixture-") })
        print("AI settings, endpoint isolation, no secret readback, cancel, deletion and provider switching passed.")
    }
}
