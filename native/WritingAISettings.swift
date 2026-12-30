import Cocoa

struct WritingAISettings {
    static var preferences = UserDefaults.standard
    let provider: CodexWriter.Provider
    let model: String
    let title: String
    let destination: String

    static func current() throws -> WritingAISettings { try AIOptions().settings() }

    enum Provisioning: String {
        case configured
        case existing = "kept-existing-key"
        case invalid = "invalid-input"
        case conflict = "configuration-conflict"
        case failed = "storage-failed"
    }

    // The explicit command accepts only bounded JSON on a pipe. Do not emit
    // input, system errors or key material, including on validation failures.
    static func configureCustomAPI(from input: FileHandle) -> Provisioning {
        var info = stat()
        let fd = input.fileDescriptor
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFIFO else { return .invalid }
        var data = Data()
        let limit = 16 * 1024
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        do {
            while data.count <= limit {
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let remaining = Int32((deadline - ProcessInfo.processInfo.systemUptime) * 1000)
                guard remaining > 0, poll(&descriptor, 1, remaining) == 1 else { return .invalid }
                guard let chunk = try input.read(upToCount: limit + 1 - data.count), !chunk.isEmpty else { break }
                data.append(chunk)
            }
        } catch { return .invalid }
        guard data.count <= limit, let fields = try? JSONDecoder().decode([String:String].self, from: data),
              fields.count == 4, let address = fields["address"], let model = fields["model"],
              let format = fields["format"], let key = fields["apiKey"],
              !key.isEmpty, key.utf8.count <= 4096, key.utf8.allSatisfy({ (33...126).contains($0) }),
              address == address.trimmingCharacters(in: .whitespacesAndNewlines),
              model == model.trimmingCharacters(in: .whitespacesAndNewlines),
              !address.contains(key), !model.contains(key) else { return .invalid }

        let original = preferences.object(forKey: AIOptions.key)
        var options = AIOptions()
        guard original == nil || original is [String:String], let preferred = options.service else { return .conflict }
        let unset = options.address.isEmpty && options.customModel.isEmpty && options.format == "chat"
        let same = options.address == address && options.customModel == model && options.format == format
        guard unset || same else { return .conflict }
        options.service = .custom
        options.address = address
        options.customModel = model
        options.format = format
        guard let settings = try? options.settings(), case .compatible(let url, _) = settings.provider,
              url.scheme?.lowercased() == "https" else { return .invalid }
        do {
            let inserted = try CodexWriter.addKeyIfMissing(key, for: settings.provider)
            if unset {
                // A Keychain prompt may have allowed the running app to edit
                // its preferences. Never overwrite a newer selection.
                guard preferences.dictionary(forKey: AIOptions.key) as? [String:String] == original as? [String:String]
                else { return .conflict }
                options.persist(preferred: preferred)
                guard preferences.synchronize() else { return .failed }
            }
            return inserted ? .configured : .existing
        } catch { return .failed }
    }

    static func present(on window: NSWindow, completion: @escaping () -> Void) {
        guard window.attachedSheet == nil else { return }
        let panel = AISettingsPanel()
        window.beginSheet(panel) { [panel] _ in
            panel.orderOut(nil)
            DispatchQueue.main.async { completion() }
        }
    }
}

/// Preferences contain only non-secret choices. Resolve the endpoint in exactly
/// the same way for the settings sheet, the Keychain and the writing request.
private struct AIOptions {
    enum Service: String, CaseIterable {
        case codex, openAI, custom, deepSeek

        var title: String {
            switch self {
            case .codex: return "Codex"
            case .openAI: return "OpenAI API"
            case .custom: return "Custom API"
            case .deepSeek: return "DeepSeek"
            }
        }
    }
    static let formats = ["chat", "responses", "messages"]
    static let key = "LaTeXDesk.AIWriting"
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
    var service: Service?
    var openAIModel: String
    var customModel: String
    var deepSeekModel: String
    var address: String
    var format: String

    init() {
        let stored = WritingAISettings.preferences.dictionary(forKey: Self.key) ?? [:]
        service = Service(rawValue: stored["provider"] as? String ?? "codex")
        openAIModel = stored["openAIModel"] as? String ?? ""
        customModel = stored["customModel"] as? String ?? ""
        deepSeekModel = stored["deepSeekModel"] as? String ?? "deepseek-flash"
        address = stored["address"] as? String ?? ""
        format = stored["format"] as? String ?? "chat"
    }

    var model: String {
        switch service {
        case .openAI: return openAIModel
        case .deepSeek: return deepSeekModel
        case .custom: return customModel
        case .codex, nil: return ""
        }
    }

    func connection() throws -> (provider: CodexWriter.Provider, host: String) {
        switch service {
        case .codex: return (.codex, "Codex · ChatGPT")
        case .openAI: return (.api, "api.openai.com")
        case .deepSeek:
            let url = try CodexWriter.endpoint("https://api.deepseek.com/chat/completions", format: "chat")
            return (.compatible(url, "chat"), "api.deepseek.com")
        case .custom:
            guard Self.formats.contains(format) else { throw Failure("Choose an API protocol.") }
            let url = try CodexWriter.endpoint(address, format: format)
            guard let host = url.host, !host.isEmpty else { throw Failure("Enter the address of your API service.") }
            return (.compatible(url, format), host + (url.port.map { ":\($0)" } ?? ""))
        case nil: throw Failure("Choose a writing service in AI Writing settings.")
        }
    }

    func connectionForModels() throws -> CodexWriter.Provider? {
        var custom = self
        custom.service = .custom
        let provider = try custom.settings().provider
        return CodexWriter.modelsURL(for: provider) == nil ? nil : provider
    }

    func settings() throws -> WritingAISettings {
        guard let service else { throw Failure("Choose a writing service in AI Writing settings.") }
        let (provider, host) = try connection()
        if service == .openAI && model.lowercased().hasPrefix("sk-") {
            throw Failure("Enter your key in the API key field and choose a model ID.")
        }
        if service != .codex && (model.isEmpty || model.utf8.count > 256 || model.rangeOfCharacter(from: .controlCharacters) != nil) {
            throw Failure("Enter a model name of up to 256 bytes on one line.")
        }
        return WritingAISettings(provider: provider, model: model, title: service.title,
                                 destination: service == .codex ? host : host + " · " + model)
    }

    func persist(preferred: Service? = nil) {
        guard let service else { return }
        // Commit only the visible service. Switching tabs does not save partially
        // edited fields, and saving Codex never resets an API configuration.
        var values = AIOptions()
        if service == .openAI { values.openAIModel = openAIModel }
        if service == .deepSeek { values.deepSeekModel = deepSeekModel }
        if service == .custom {
            values.customModel = customModel
            values.address = address
            values.format = format
        }
        WritingAISettings.preferences.set(["provider":(preferred ?? service).rawValue, "openAIModel":values.openAIModel,
                                           "deepSeekModel":values.deepSeekModel,
                                           "customModel":values.customModel, "address":values.address,
                                           "format":values.format], forKey: Self.key)
    }
}

private final class AISettingsPanel: NSPanel, NSTextFieldDelegate {
    private let accent = NSColor(srgbRed: 0.045, green: 0.46, blue: 0.29, alpha: 1)
    private let tabs = NSSegmentedControl(labels: AIOptions.Service.allCases.map(\.title),
                                          trackingMode: .selectOne, target: nil, action: nil)
    private let format = NSPopUpButton()
    private let address = NSTextField()
    private let model = NSTextField()
    private let models = NSButton()
    private let choices = NSPopUpButton(frame: .zero, pullsDown: true)
    private var lookup: CodexWriter?
    private var listedIDs = [String]()
    private var listingFailed = false
    private var confirmUnlisted = false
    private let secret = NSSecureTextField()
    private let remove = NSButton()
    private let save = NSButton()
    private let cancel = NSButton()
    private let summary = NSTextField(labelWithString: "")
    private let notice = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let icon = NSImageView()
    private let heading = NSTextField(labelWithString: "AI Writing")
    private let line = NSBox()
    private let addressLabel = NSTextField(labelWithString: "API URL")
    private let formatLabel = NSTextField(labelWithString: "Protocol")
    private let modelLabel = NSTextField(labelWithString: "Model")
    private let keyLabel = NSTextField(labelWithString: "API key")
    private var options = AIOptions()
    private var generation = 0
    private var hasKey = false
    private var deleting = false
    private var saving = false
    private var binding = ""

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 566, height: 442),
                   styleMask: [.titled], backing: .buffered, defer: false)
        title = "AI Writing"
        appearance = NSAppearance(named: .aqua)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        heading.font = .systemFont(ofSize: 21, weight: .semibold)
        icon.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 21, weight: .medium)
        icon.contentTintColor = accent
        summary.font = .systemFont(ofSize: 14, weight: .semibold)
        summary.textColor = accent
        summary.lineBreakMode = .byTruncatingMiddle
        notice.font = .systemFont(ofSize: 13)
        notice.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        line.boxType = .separator
        tabs.target = self
        tabs.action = #selector(switchProvider)
        tabs.segmentStyle = .rounded
        tabs.setAccessibilityLabel("Writing service")
        tabs.selectedSegment = AIOptions.Service.allCases.firstIndex { $0 == options.service } ?? -1
        format.addItems(withTitles: ["Chat Completions", "Responses", "Anthropic Messages"])
        format.selectItem(at: AIOptions.formats.firstIndex(of: options.format) ?? -1)
        format.target = self
        format.action = #selector(changeProtocol)
        format.setAccessibilityLabel("API protocol")
        address.stringValue = options.address
        address.placeholderString = "HTTPS base URL or full endpoint"
        address.toolTip = "Use a base URL ending in /v1 or the full API endpoint."
        for (field, label) in [(address, addressLabel), (model, modelLabel), (secret, keyLabel)] {
            field.delegate = self
            field.setAccessibilityLabel(label.stringValue)
            field.cell?.isScrollable = true
            field.cell?.wraps = false
            label.font = .systemFont(ofSize: 13, weight: .medium)
        }
        formatLabel.font = modelLabel.font
        for (button, name, action) in [(models, "Models…", #selector(checkModels)),
                                       (remove, "Delete Key", #selector(toggleDeletion)),
                                       (cancel, "Cancel", #selector(dismiss)), (save, "Save", #selector(commit))] {
            button.title = name
            button.bezelStyle = .rounded
            button.target = self
            button.action = action
        }
        cancel.keyEquivalent = "\u{1b}"
        save.keyEquivalent = "\r"
        save.bezelColor = accent
        choices.isHidden = true
        choices.setAccessibilityLabel("Choose a model")
        for view in [icon, heading, tabs, summary, notice, addressLabel, address, formatLabel, format,
                     modelLabel, model, models, choices, keyLabel, secret, remove, status, line, cancel, save] as [NSView] {
            contentView?.addSubview(view)
        }
        switchProvider()
    }

    private func arrange() {
        let api = options.service != .codex && options.service != nil
        let custom = options.service == .custom
        let height: CGFloat = custom ? 437 : (api ? 357 : 252)
        setContentSize(NSSize(width: 566, height: height))
        func place(_ view: NSView, _ x: CGFloat, _ top: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            view.frame = NSRect(x: x, y: height - top - h, width: w, height: h)
        }
        place(icon, 23, 22, 26, 26)
        place(heading, 58, 20, 460, 29)
        place(tabs, 22, 61, 522, 30)
        place(summary, 23, 109, 520, 20)
        place(notice, 23, 135, 520, 41)
        for view in [addressLabel, address, formatLabel, format] as [NSView] { view.isHidden = !custom }
        for view in [modelLabel, model, keyLabel, secret, remove, status] as [NSView] { view.isHidden = !api }
        if custom {
            place(addressLabel, 24, 187, 87, 21)
            place(address, 115, 183, 427, 25)
            place(formatLabel, 24, 227, 87, 21)
            place(format, 112, 221, 220, 28)
        }
        let y = height - 174
        let openAI = options.service == .openAI
        let modelY = openAI ? y + 40 : y
        let keyY = openAI ? y : y + 40
        place(modelLabel, 24, modelY + 4, 87, 21)
        place(model, 115, modelY, custom || openAI ? 316 : 427, 25)
        place(models, 436, modelY - 3, 111, 31)
        place(choices, 436, modelY - 3, 111, 31)
        place(keyLabel, 24, keyY + 4, 87, 21)
        place(secret, 115, keyY, 316, 25)
        place(remove, 436, keyY - 3, 111, 31)
        place(status, 114, y + 72, 429, 35)
        place(line, 24, height - 64, 518, 1)
        place(cancel, 346, height - 48, 99, 31)
        place(save, 447, height - 48, 100, 31)
        recalculateKeyViewLoop()
    }

    @objc private func switchProvider() {
        let services = AIOptions.Service.allCases
        options.service = services.indices.contains(tabs.selectedSegment) ? services[tabs.selectedSegment] : nil
        model.stringValue = options.model
        switch options.service {
        case .openAI: model.placeholderString = "Choose a model or enter its full ID"
        case .deepSeek: model.placeholderString = "deepseek-flash"
        default: model.placeholderString = "Model ID from your provider"
        }
        switch options.service {
        case .codex:
            notice.stringValue = "Use your existing ChatGPT sign-in with Codex. No API key is needed. Writing requests use your Codex plan and its usage limits."
        case .openAI:
            notice.stringValue = "Models load from OpenAI with your saved key. No manuscript is sent. Writing uses separate API billing and requires a Responses model."
        default:
            notice.stringValue = "Your text and instructions go only to the selected service. API charges may apply. LaTeX Desk never switches providers automatically."
        }
        arrange()
        refreshConnection()
    }

    @objc private func changeProtocol() {
        guard AIOptions.formats.indices.contains(format.indexOfSelectedItem) else { return }
        options.format = AIOptions.formats[format.indexOfSelectedItem]
        refreshConnection()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === address { refreshConnection(delayed: true) }
        else if field === model {
            updateModel()
            if options.service == .openAI {
                if !listedIDs.isEmpty { showModelStatus() }
            } else { resetModels() }
        } else if field === secret {
            resetModels()
            if options.service == .openAI { showKeyHint() }
        }
    }

    private func updateModel() {
        let name = model.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if options.model != name { confirmUnlisted = false }
        if options.service == .openAI { options.openAIModel = name }
        if options.service == .deepSeek { options.deepSeekModel = name }
        if options.service == .custom { options.customModel = name }
    }

    private func message(_ text: String, error: Bool = false) {
        status.stringValue = text
        status.toolTip = text
        status.textColor = error ? .systemRed : .secondaryLabelColor
    }

    private var modelSource: CodexWriter.Provider? {
        guard !saving, !deleting else { return nil }
        if options.service == .openAI {
            return hasKey || !secret.stringValue.isEmpty ? .api : nil
        }
        let saved = AIOptions()
        guard options.service == .custom, secret.stringValue.isEmpty,
              !saved.address.isEmpty, saved.address == binding,
              saved.address == address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
              saved.format == options.format, saved.customModel == options.customModel,
              let provider = try? saved.connectionForModels() else { return nil }
        return provider
    }

    private func resetModels() {
        lookup?.cancel()
        lookup = nil
        listedIDs = []
        listingFailed = false
        confirmUnlisted = false
        choices.removeAllItems()
        choices.isHidden = true
        models.isHidden = options.service != .custom && options.service != .openAI
        models.title = "Models…"
        models.isEnabled = modelSource != nil
        if options.service == .openAI {
            models.toolTip = "List models using the entered or saved OpenAI key. No text generation or manuscript access."
            return
        }
        models.toolTip = models.isEnabled
            ? "List models from this saved API. No manuscript text is sent."
            : "Save an HTTPS /v1 connection first. You can always enter a model name manually."
    }

    @objc private func checkModels() {
        guard lookup == nil, let provider = modelSource else { return }
        // Only an explicit Models or Save click can use a draft credential.
        // On entry to the OpenAI tab the field is always empty.
        let draft = options.service == .openAI && !secret.stringValue.isEmpty ? secret.stringValue : nil
        let writer = CodexWriter()
        lookup = writer
        models.isEnabled = false
        models.title = "Checking…"
        message("Loading models… No manuscript text is sent.")
        writer.listModels(for: provider, openAIKey: draft) { [weak self] result in
            guard let self, self.lookup === writer else { return }
            self.lookup = nil
            self.resetModels()
            guard self.modelSource != nil else { return }
            guard case .success(let names) = result, !names.isEmpty else {
                if self.options.service == .openAI, case .failure(let error) = result {
                    // A restricted key can still write. Do not let a rejected
                    // replacement overwrite a working key on a second Save.
                    self.listingFailed = !CodexWriter.rejectedKey(error)
                    self.message(error.localizedDescription, error: true)
                } else {
                    self.message("Model list unavailable. Keep the current model or enter a name manually.")
                }
                return
            }
            self.listedIDs = names
            self.choices.addItem(withTitle: "Choose…")
            for name in self.menuOrder(names) {
                let item = NSMenuItem(title: name, action: #selector(self.pickModel(_:)), keyEquivalent: "")
                item.target = self
                self.choices.menu?.addItem(item)
            }
            self.models.isHidden = true
            self.choices.isHidden = false
            self.showModelStatus()
        }
    }

    // Present likely completions of an incomplete ID first. Never switch a
    // writing model or its billing rate based on a prefix match.
    private func menuOrder(_ names: [String]) -> [String] {
        guard options.service == .openAI else { return names }
        return WritingModelOptions.menuOrder(names, current: options.model)
    }

    private func showKeyHint() {
        if !secret.stringValue.isEmpty {
            message("Click Models… to list models with this key. Save keeps it in Keychain.")
        } else if hasKey {
            message("Leave the key blank to keep it. Click Models… to reload the list.")
        } else {
            message("Enter your API key, then click Models… to choose a model.")
        }
    }

    private func showModelStatus() {
        guard options.service == .openAI else {
            message("Choose a model or enter its name. Click Save to apply your changes.")
            return
        }
        for item in choices.itemArray.dropFirst() {
            item.state = item.title == options.model ? .on : .off
        }
        if options.model.isEmpty {
            message("Choose a model that supports Responses, then click Save.")
        } else if !listedIDs.contains(options.model) {
            message("This ID isn’t in the account list. Click Choose… to see the full model IDs.", error: true)
        } else {
            message("Model ID found. Click Save to use this model. Writing access and billing haven’t been tested.")
        }
    }

    @objc private func pickModel(_ item: NSMenuItem) {
        guard !saving, item.menu === choices.menu else { return }
        model.stringValue = item.title
        updateModel()
        showModelStatus()
    }

    private func refreshConnection(delayed: Bool = false) {
        generation += 1
        let ticket = generation
        // A typed replacement and a pending deletion both belong to the exact
        // endpoint visible at the time they were entered. Never carry either.
        _ = secret.abortEditing()
        secret.stringValue = ""
        secret.isEnabled = false
        secret.placeholderString = ""
        deleting = false
        hasKey = false
        remove.isEnabled = false
        remove.title = "Delete Key"
        binding = ""
        resetModels()
        options.address = address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        save.isEnabled = false
        summary.toolTip = nil
        do {
            let (provider, host) = try options.connection()
            switch options.service {
            case .codex: summary.stringValue = "Codex · ChatGPT sign-in"
            case .deepSeek: summary.stringValue = "Send text to DeepSeek · " + host
            default: summary.stringValue = "Send text to " + host
            }
            if options.service == .codex { save.isEnabled = true; return }
            if case .compatible(let url, _) = provider { summary.toolTip = url.absoluteString }
            message("Checking this service in Keychain…")
            DispatchQueue.main.asyncAfter(deadline: .now() + (delayed ? 0.3 : 0)) { [weak self] in
                guard let self, ticket == self.generation else { return }
                DispatchQueue.global(qos: .userInitiated).async {
                    let found = CodexWriter.hasKey(for: provider)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, ticket == self.generation else { return }
                        self.binding = self.options.address
                        self.hasKey = found
                        self.updateCredential()
                        self.save.isEnabled = true
                        if found && self.options.service == .openAI && self.secret.stringValue.isEmpty {
                            self.checkModels()
                        }
                    }
                }
            }
        } catch {
            summary.stringValue = options.service == nil ? "Choose a writing service" : "Choose your API destination"
            let empty = options.address.isEmpty
            message(empty ? "Enter a base URL ending in /v1 or a complete API endpoint." : error.localizedDescription,
                    error: !empty)
        }
    }

    private func updateCredential() {
        resetModels()
        remove.title = deleting ? "Undo" : "Delete Key"
        remove.isEnabled = hasKey
        secret.isEnabled = !deleting
        secret.placeholderString = deleting ? "Pending deletion" : (hasKey ? "Saved in Keychain" :
            (options.service == .custom ? "Optional" : "Required"))
        if deleting { message("Save to delete this key from Keychain.") }
        else if options.service == .openAI { showKeyHint() }
        else if hasKey { message("Leave blank to keep the saved key or enter a replacement.") }
        else { message("Keys are stored in macOS Keychain for this endpoint only.") }
    }

    @objc private func toggleDeletion() {
        guard !saving, hasKey else { return }
        _ = secret.abortEditing()
        secret.stringValue = ""
        deleting.toggle()
        updateCredential()
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }
    @objc private func dismiss() {
        guard !saving else { return }
        generation += 1
        resetModels()
        secret.stringValue = ""
        sheetParent?.endSheet(self, returnCode: .cancel)
    }

    @objc private func commit() {
        guard !saving, save.isEnabled else { return }
        updateModel()
        if options.service == .openAI && !deleting && modelSource == nil {
            message("Enter an OpenAI API key.", error: true)
            makeFirstResponder(secret)
            return
        }
        if options.service == .openAI && !deleting && modelSource != nil {
            if lookup != nil { message("Loading models… You can choose one when the list is ready."); return }
            if listedIDs.isEmpty && !listingFailed { checkModels(); return }
            if !listedIDs.isEmpty && !options.model.isEmpty && !listedIDs.contains(options.model) && !confirmUnlisted {
                confirmUnlisted = true
                message("Model ID not listed. Choose an exact ID, or click Save again to keep this one.", error: true)
                return
            }
        }
        do {
            let settings = try options.settings()
            if options.service == .codex { finish(); return }
            guard binding == address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) else {
                refreshConnection()
                return
            }
            let key = secret.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if options.service == .deepSeek && !hasKey && key.isEmpty {
                message("Enter a DeepSeek API key.", error: true)
                makeFirstResponder(secret)
                return
            }
            guard deleting || !key.isEmpty else { finish(); return }
            let erase = deleting
            saving = true
            resetModels()
            for field in [tabs, address, format, model, secret, remove, save, cancel] as [NSControl] { field.isEnabled = false }
            message(erase ? "Deleting key…" : "Saving key…")
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result {
                    if erase { try CodexWriter.deleteKey(for: settings.provider) }
                    else { try CodexWriter.saveKey(key, for: settings.provider) }
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    switch result {
                    case .success: self.finish()
                    case .failure(let error):
                        self.saving = false
                        for field in [self.tabs, self.address, self.format, self.model, self.save, self.cancel] as [NSControl] {
                            field.isEnabled = true
                        }
                        self.updateCredential()
                        self.message(error.localizedDescription, error: true)
                    }
                }
            }
        } catch { message(error.localizedDescription, error: true) }
    }

    private func finish() {
        resetModels()
        options.persist()
        secret.stringValue = ""
        sheetParent?.endSheet(self, returnCode: .OK)
    }
}
