import Cocoa

extension DeskApp {
    @objc func connectCodex() { configureCodex(repair: false) }

    private func configureCodex(repair: Bool) {
        guard !connectingCodex, !quitting else { return }
        connectingCodex = true
        codexButton.isEnabled = false
        setCodexLabel("Checking Codex…", symbol: "clock")
        let command = resources + "/runtime/latex-desk-mcp"
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result<CodexSetup.Result, Error> {
                try Self.checkServer(command)
                return try CodexSetup(command: command).run(repair: repair)
            }
            DispatchQueue.main.async { self.finishedSetup(outcome) }
        }
    }

    // Check the actual installed executable, including its Node fallback.
    // These handshake calls neither list documents nor read manuscript contents.
    static func checkServer(_ command: String) throws {
        let url = URL(fileURLWithPath: command)
        if command.contains("/AppTranslocation/")
            || (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
        {
            throw DeskError(
                "Drag LaTeX Desk into Applications, open the installed copy, then choose Connect Codex again.")
        }
        guard FileManager.default.isExecutableFile(atPath: command) else {
            throw DeskError(
                "The local MCP server is missing. Reinstall LaTeX Desk from its disk image, then try again.")
        }
        let requests = """
            {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"LaTeX Desk","version":"1"},"capabilities":{}}}
            {"jsonrpc":"2.0","method":"notifications/initialized"}
            {"jsonrpc":"2.0","id":2,"method":"tools/list"}

            """
        let probe = try CodexSetup.capture(command, [], input: Data(requests.utf8))
        let responses = probe.output.split(separator: 10).compactMap {
            try? JSONSerialization.jsonObject(with: $0) as? Payload
        }
        func result(_ id: Int) -> Payload? {
            responses.first { $0["id"] as? Int == id }?["result"] as? Payload
        }
        let info = result(1)?["serverInfo"] as? Payload
        let tools = result(2)?["tools"] as? [Payload] ?? []
        let available = Set(tools.compactMap { $0["name"] as? String })
        let expected: Set = [
            "list_documents", "read_source", "edit_source", "edit_selection",
            "build_pdf", "pdf_status", "read_pdf", "show_source",
        ]
        guard probe.status == 0, info?["name"] as? String == "latex-desk", expected.isSubset(of: available) else {
            throw DeskError(
                "The bundled MCP server could not start. Check that Node.js 22 or newer or a recent VS Code is installed. Codex settings were left unchanged."
            )
        }
    }

    private func setCodexLabel(_ label: String, symbol: String) {
        codexButton.title = " " + label
        codexButton.setAccessibilityLabel(label)
        codexButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    private func finishedSetup(_ outcome: Result<CodexSetup.Result, Error>) {
        connectingCodex = false
        codexButton.isEnabled = true
        guard !quitting else { return }
        let alert = NSAlert()
        var repair = false
        var ready = false
        switch outcome {
        case .success(.alreadyInstalled), .success(.added), .success(.repaired):
            ready = true
            if case .success(.alreadyInstalled) = outcome {
                alert.messageText = "Codex is already configured"
            } else {
                alert.messageText = "Codex is configured"
            }
            alert.informativeText = """
                LaTeX Desk is registered with Codex. All eight MCP tools are available locally.

                Open a manuscript and turn on MCP in the lower-right corner to share it. If the tools are missing in Codex, restart the server in MCP settings.
                """
        case .success(.needsRepair):
            repair = true
            alert.messageText = "Update the LaTeX Desk location?"
            alert.informativeText =
                "Codex points to a copy of LaTeX Desk that no longer exists. Use this installed copy for the latex-desk server?"
        case .success(.disabled):
            alert.messageText = "LaTeX Desk is disabled in Codex"
            alert.informativeText =
                "Enable latex-desk in Codex MCP settings, then try again. Your existing settings were left unchanged."
        case .success(.conflict):
            alert.messageText = "Codex has a different configuration"
            alert.informativeText =
                "An existing latex-desk server uses different settings. Review that entry in Codex MCP settings. It was not replaced."
        case .failure(let error):
            alert.messageText = "Couldn’t set up Codex"
            alert.informativeText = error.localizedDescription
        }
        if ready {
            setCodexLabel("Codex Configured", symbol: "checkmark.circle.fill")
            codexButton.toolTip = "Check the local MCP server and its Codex registration again."
        } else {
            setCodexLabel("Connect Codex", symbol: "link")
            codexButton.toolTip = "Set up the LaTeX Desk MCP server in Codex."
            alert.alertStyle = .warning
        }
        alert.addButton(withTitle: repair ? "Update Location" : "OK")
        if repair { alert.addButton(withTitle: "Cancel") }
        let completion: (NSApplication.ModalResponse) -> Void = { result in
            if repair && result == .alertFirstButtonReturn { self.configureCodex(repair: true) }
        }
        if let host = NSApp.keyWindow ?? window, host.isVisible, host.attachedSheet == nil {
            alert.beginSheetModal(for: host, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }
}
