import Cocoa

// Exercise the real launcher and bundled setup flow in the temporary home created by connect-button.sh.
@main enum ConnectButtonProbe {
    static func require(_ condition: Bool, _ message: String) {
        if !condition {
            fputs("Connect Codex probe: \(message)\n", stderr)
            exit(1)
        }
    }

    static func waitFor(_ description: String, _ done: () -> Bool) {
        let deadline = Date().addingTimeInterval(25)
        while !done() {
            require(Date() < deadline, "Timed out waiting for \(description)")
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
        }
    }

    static func labels(in view: NSView) -> [String] {
        if let field = view as? NSTextField { return [field.stringValue] }
        return view.subviews.flatMap(labels)
    }

    static func main() throws {
        let environment = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().path
        require(
            root.hasPrefix("/private/tmp/latex-desk-connect.")
                && environment["CODEX_HOME"] == root + "/codex"
                && environment["LATEX_DESK_HOME"] == root + "/desk", "Run tests/connect-button.sh")
        let config = root + "/codex/config.toml"
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let desk = DeskApp()
        require(desk.resources == environment["DESK_PROBE_RESOURCES"], "Wrong app resources")
        desk.createWindow()
        let window = desk.window!
        defer { window.close() }
        let button = desk.codexButton
        for size in [window.frame.size, window.minSize] {
            window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
            window.contentView?.layoutSubtreeIfNeeded()
            require(
                window.isVisible && button.window === window && !button.isHiddenOrHasHiddenAncestor
                    && !button.visibleRect.isEmpty
                    && button.title.trimmingCharacters(in: .whitespaces) == "Connect Codex",
                "Missing Connect Codex button at \(size)")
        }
        // A synchronous error alert must fail the test instead of hanging the modal run loop.
        let guardTimer = Timer(timeInterval: 0.1, repeats: true) { _ in
            if let panel = NSApp.modalWindow, panel !== window.attachedSheet {
                require(false, "Unexpected dialog \(labels(in: panel.contentView!))")
            }
        }
        RunLoop.main.add(guardTimer, forMode: .modalPanel)
        defer { guardTimer.invalidate() }
        func click(_ expected: String, configured: Bool = true) throws -> String {
            require(button.isEnabled && !desk.connectingCodex, "Button not ready")
            button.performClick(nil)
            require(
                desk.connectingCodex && !button.isEnabled, "Duplicate clicks are not blocked during setup")
            waitFor(expected) { window.attachedSheet != nil && !desk.connectingCodex }
            let sheet = window.attachedSheet!
            let text = labels(in: sheet.contentView!)
            window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
            waitFor("sheet dismissal") { window.attachedSheet == nil }
            require(text.contains(expected), "Expected \(expected), got \(text)")
            let title = configured ? "Codex Configured" : "Connect Codex"
            require(
                button.title.trimmingCharacters(in: .whitespaces) == title && button.isEnabled,
                "Button did not return to \(title)")
            return try String(contentsOfFile: config, encoding: .utf8)
        }
        let first = try click("Codex is configured")
        let header = "[mcp_servers.latex-desk]"
        let command = "command = \"\(desk.resources)/runtime/latex-desk-mcp\""
        let sections = first.components(separatedBy: header)
        require(
            sections.count == 2
                && sections[1].components(separatedBy: "\n[").first!.components(separatedBy: "\n")
                    .contains(command),
            "Missing or incorrect server command")
        for preserved in [
            "model_reasoning_effort = \"medium\"", "[mcp_servers.unrelated]",
            "command = \"/usr/bin/false\"", "args = [\"keep-me\"]",
        ] {
            require(first.contains(preserved), "Lost unrelated configuration")
        }
        let second = try click("Codex is already configured")
        require(first.utf8.elementsEqual(second.utf8), "Second click changed the configuration")
        for (entry, message) in [
            ("\(command)\nenabled = false", "LaTeX Desk is disabled in Codex"),
            ("command = \"/usr/bin/false\"", "Codex has a different configuration"),
        ] {
            let existing = "\(header)\n\(entry)\n"
            try existing.write(toFile: config, atomically: true, encoding: .utf8)
            let after = try click(message, configured: false)
            require(existing.utf8.elementsEqual(after.utf8), "Overwrote an existing entry")
        }
        print(
            "Connect Codex button, bundled command, repeat click, unrelated, disabled and custom entries passed."
        )
    }
}
