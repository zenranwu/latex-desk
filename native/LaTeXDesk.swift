import Cocoa
import UniformTypeIdentifiers

final class DeskApp: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var window: NSWindow!
    let table = NSTableView()
    let status = NSTextField(labelWithString: "Local writing · Local compilation")
    let progress = NSProgressIndicator()
    var removeRecentButton: NSButton!
    var renameRecentButton: NSButton!
    var recents: [[String: Any]] = []
    var busy = false
    var quitting = false
    let legacyMode = NSButton(checkboxWithTitle: "Use VS Code for this project", target: nil, action: nil)
    var documents: [String: Manuscript] = [:]
    var resources: String { Bundle.main.resourcePath! }
    var code: String? {
        let paths = [
            ProcessInfo.processInfo.environment["LATEX_DESK_CODE"], "/Applications/Visual Studio Code.app",
            NSHomeDirectory() + "/Applications/Visual Studio Code.app",
        ]
        return paths.compactMap { $0 }.first {
            FileManager.default.fileExists(atPath: $0 + "/Contents/Resources/app/bin/code")
        }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            createMenu()
            createWindow()
        }
        let args = CommandLine.arguments
        call(["native-check"]) { result in
            guard result != nil else { return }
            self.refreshRecents()
            if let index = args.firstIndex(of: "--open"), args.count > index + 1 { self.openPath(args[index + 1]) }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag || documents.isEmpty { showProjects() }
        return true
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        if window == nil {
            createMenu()
            createWindow()
        }
        if let url = urls.first { openPath(url.path) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    @objc func showProjects() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        refreshRecents()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for paper in documents.values where !paper.confirmClose() { return .terminateCancel }
        quitting = true
        for paper in Array(documents.values) { paper.ui.window?.close() }
        if DeskHistory.finishPending({ sender.reply(toApplicationShouldTerminate: true) }) {
            return .terminateLater
        }
        return .terminateNow
    }
    func createMenu() {
        let bar = NSMenu()
        let appItem = NSMenuItem()
        bar.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "About LaTeX Desk", action: #selector(about), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Hide LaTeX Desk", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(
            withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        ).keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(
            withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit LaTeX Desk", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenuItem()
        bar.addItem(file)
        let menu = NSMenu(title: "File")
        file.submenu = menu
        menu.addItem(withTitle: "New Project…", action: #selector(newProject), keyEquivalent: "N").target = self
        menu.addItem(withTitle: "New .tex…", action: #selector(newTex), keyEquivalent: "n").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open .tex…", action: #selector(openTex), keyEquivalent: "o").target = self
        menu.addItem(withTitle: "Open Project…", action: #selector(openProject), keyEquivalent: "O").target = self
        menu.addItem(withTitle: "Recent Projects", action: #selector(showProjects), keyEquivalent: "0").target =
            self
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Save and Build", action: #selector(WritingWindow.saveDocument(_:)), keyEquivalent: "s")
        menu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = NSMenuItem()
        bar.addItem(edit)
        let em = NSMenu(title: "Edit")
        edit.submenu = em
        em.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        em.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        em.addItem(.separator())
        em.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        em.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        em.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        em.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        em.addItem(.separator())
        em.addItem(withTitle: "Find…", action: #selector(WritingWindow.findInSource(_:)), keyEquivalent: "f")
        em.addItem(
            withTitle: "Find and Replace…", action: #selector(WritingWindow.replaceInSource(_:)),
            keyEquivalent: "f"
        ).keyEquivalentModifierMask = [.command, .option]
        let doc = NSMenuItem()
        bar.addItem(doc)
        let dm = NSMenu(title: "Manuscript")
        doc.submenu = dm
        dm.addItem(
            withTitle: "Source Files", action: #selector(WritingWindow.chooseSource(_:)), keyEquivalent: "b")
        dm.addItem(
            withTitle: "Build or Stop PDF", action: #selector(WritingWindow.buildPDF(_:)), keyEquivalent: "b"
        ).keyEquivalentModifierMask = [.command, .option]
        dm.addItem(withTitle: "Show in PDF", action: #selector(WritingWindow.syncPDF(_:)), keyEquivalent: "j")
            .keyEquivalentModifierMask = [.command, .option]
        dm.addItem(withTitle: "History", action: #selector(WritingWindow.openHistory(_:)), keyEquivalent: "")
        dm.addItem(withTitle: "Build Log", action: #selector(WritingWindow.showBuildLog(_:)), keyEquivalent: "")
        dm.addItem(.separator())
        dm.addItem(
            withTitle: "Copy MCP Reference", action: #selector(WritingWindow.copyMCPReference(_:)),
            keyEquivalent: "C")
        let win = NSMenuItem()
        bar.addItem(win)
        let wm = NSMenu(title: "Window")
        win.submenu = wm
        wm.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        wm.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = wm
        let help = NSMenuItem()
        bar.addItem(help)
        let hm = NSMenu(title: "Help")
        help.submenu = hm
        hm.addItem(withTitle: "User Guide", action: #selector(guide), keyEquivalent: "?").target = self
        hm.addItem(withTitle: "Connect with MCP", action: #selector(mcpInfo), keyEquivalent: "").target = self
        NSApp.mainMenu = bar
    }
    func label(_ value: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSTextField {
        let l = NSTextField(labelWithString: value)
        l.font = NSFont.systemFont(ofSize: size, weight: weight)
        l.lineBreakMode = .byWordWrapping
        return l
    }
    func updateRecentActions() {
        let enabled = !busy && table.selectedRow >= 0 && table.selectedRow < recents.count
        removeRecentButton.isEnabled = enabled
        renameRecentButton.isEnabled = enabled
    }
    @objc func renameRecent(_ sender: Any?) {
        let row = recentIndex(sender is NSMenuItem && table.clickedRow >= 0 ? table.clickedRow : table.selectedRow)
        guard !busy, row >= 0, row < recents.count, let root = recents[row]["root"] as? String else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Project"
        alert.informativeText =
            "Choose a display name for LaTeX Desk. The actual file and folder names will stay the same."
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Use Folder Name")
        let field = NSTextField(string: recents[row]["name"] as? String ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 420, height: 26)
        field.placeholderString = "Project display name"
        field.setAccessibilityLabel("Project display name")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        busy = true
        updateRecentActions()
        alert.beginSheetModal(for: window) { answer in
            guard answer == .alertFirstButtonReturn || answer == .alertThirdButtonReturn else {
                self.finish()
                return
            }
            let name =
                answer == .alertThirdButtonReturn
                ? "" : field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if answer == .alertFirstButtonReturn && name.isEmpty {
                self.finish()
                self.failure("Enter a display name, or choose Use Folder Name.")
                return
            }
            self.call(["rename-recent", root, name]) { value in
                if let rows = value as? [[String: Any]] {
                    self.recents = rows
                    self.reloadProjects(selecting: root)
                }
                self.finish()
                if value != nil {
                    self.status.stringValue = "Display name updated. Files and folders are unchanged."
                }
            }
        }
    }
    @objc func removeRecent(_ sender: Any?) {
        let row = recentIndex(sender is NSMenuItem ? table.clickedRow : table.selectedRow)
        guard !busy, row >= 0, row < recents.count, let root = recents[row]["root"] as? String else { return }
        busy = true
        updateRecentActions()
        call(["remove-recent", root]) { value in
            self.finish()
            if let rows = value as? [[String: Any]] {
                self.recents = rows
                self.reloadProjects()
                self.status.stringValue = "Removed from Recents. Project files are kept."
            }
        }
    }
    @objc func openTex() { choose(folder: false) }
    @objc func openProject() { choose(folder: true) }
    @objc func newTex() { createDocument(project: false) }
    @objc func newProject() { createDocument(project: true) }
    func createDocument(project: Bool) {
        if busy { return }
        let panel = NSSavePanel()
        panel.title = project ? "New LaTeX Project" : "New LaTeX Document"
        panel.prompt = "Create"
        panel.nameFieldLabel = project ? "Project Name:" : "File Name:"
        panel.nameFieldStringValue = project ? "Untitled Paper" : "Untitled.tex"
        panel.canCreateDirectories = true
        panel.message =
            project
            ? "Create a new folder with a ready-to-write main.tex."
            : "Create a ready-to-write article in the selected folder."
        if !project { panel.allowedContentTypes = [UTType(filenameExtension: "tex") ?? .data] }
        let engine = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 230, height: 28))
        engine.addItems(withTitles: ["pdfLaTeX", "XeLaTeX", "LuaLaTeX"])
        let options = NSStackView(views: [label("Engine:", 13), engine])
        options.spacing = 10
        panel.accessoryView = options
        panel.beginSheetModal(for: NSApp.keyWindow ?? window) { answer in
            guard answer == .OK, let url = panel.url else { return }
            self.busy = true
            self.status.stringValue = "Creating document…"
            self.progress.startAnimation(nil)
            self.call([
                "create", project ? "project" : "tex", url.path,
                ["pdflatex", "xelatex", "lualatex"][engine.indexOfSelectedItem],
            ]) { value in
                self.finish()
                if let created = value as? [String: Any], let file = created["file"] as? String {
                    self.openPath(file)
                }
            }
        }
    }
    func choose(folder: Bool) {
        if busy { return }
        let panel = NSOpenPanel()
        panel.title = folder ? "Open a LaTeX project" : "Open a LaTeX document"
        panel.canChooseFiles = true
        panel.canChooseDirectories = folder
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: folder ? "code-workspace" : "tex") ?? .data]
        panel.prompt = "Open"
        panel.beginSheetModal(for: NSApp.keyWindow ?? window) { result in
            if result == .OK, let url = panel.url { self.openPath(url.path) }
        }
    }
    func refreshRecents() {
        call(["recents"]) { value in
            self.recents = value as? [[String: Any]] ?? []
            self.reloadProjects()
        }
    }
    func openPath(
        _ input: String, preferredRoot: String? = nil, rememberedMode: String? = nil,
        rememberedConfig: String? = nil
    ) {
        if busy { return }
        busy = true
        status.stringValue = "Checking project…"
        progress.startAnimation(nil)
        call(["inspect", input]) { value in
            guard let info = value as? [String: Any], let candidates = info["candidates"] as? [String],
                !candidates.isEmpty
            else {
                self.finish()
                return
            }
            let rememberedRoot = preferredRoot != nil && candidates.contains(preferredRoot!)
            var root = rememberedRoot ? preferredRoot! : candidates[0]
            let reuse = rememberedConfig != nil && rememberedConfig == info["configurationKey"] as? String
            if candidates.count > 1 && !rememberedRoot {
                let alert = NSAlert()
                alert.messageText = "Choose the main document"
                alert.informativeText =
                    "This folder contains multiple independent documents. Each gets its own window, cache and reading position."
                alert.addButton(withTitle: "Open Document")
                alert.addButton(withTitle: "Cancel")
                let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 540, height: 28))
                popup.addItems(withTitles: candidates)
                alert.accessoryView = popup
                if alert.runModal() != .alertFirstButtonReturn {
                    self.finish()
                    return
                }
                root = candidates[popup.indexOfSelectedItem]
            }
            if let paper = self.documents[root] {
                self.legacyMode.state = .off
                self.finish()
                paper.reopen(requested: info["requested"] as? String)
                self.window.orderOut(nil)
                return
            }
            let configs = info["configs"] as? [String] ?? []
            let other = info["workspaceFiles"] as? [String] ?? []
            if !other.isEmpty && info["workspace"] == nil && !reuse {
                let alert = NSAlert()
                alert.messageText = "Existing workspace found"
                alert.informativeText =
                    "The project contains a VS Code workspace. Open that workspace to use its author settings, or continue with the selected TeX file. Original files will not be changed."
                alert.addButton(withTitle: "Use Workspace")
                alert.addButton(withTitle: "Continue with TeX")
                alert.addButton(withTitle: "Cancel")
                let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 540, height: 28))
                popup.addItems(withTitles: other)
                alert.accessoryView = popup
                let answer = alert.runModal()
                if answer == .alertFirstButtonReturn {
                    self.finish()
                    self.openPath(other[popup.indexOfSelectedItem], preferredRoot: root)
                    return
                }
                if answer == .alertThirdButtonReturn {
                    self.finish()
                    return
                }
            }
            var mode = reuse ? (rememberedMode ?? "isolated") : "isolated"
            if !configs.isEmpty && !reuse {
                let alert = NSAlert()
                alert.messageText = "Existing project configuration"
                alert.informativeText =
                    configs.joined(separator: "\n")
                    + "\n\nKeep Project Settings runs the author's recipe / latexmk settings, including their cache folders. Isolated Output keeps engine/package settings, builds in private app storage, and publishes files directly in output/. It disables latexmk publish hooks; custom recipes are not used. Neither option edits the configuration or manuscript."
                alert.addButton(withTitle: "Keep Project Settings")
                alert.addButton(withTitle: "Use Isolated Output")
                alert.addButton(withTitle: "Cancel")
                let answer = alert.runModal()
                if answer == .alertThirdButtonReturn {
                    self.finish()
                    return
                }
                mode = answer == .alertFirstButtonReturn ? "existing" : "isolated"
            }
            self.call(["trust-status", root, info["configurationKey"] as? String ?? ""]) { accepted in
                if accepted as? Bool != true {
                    let alert = NSAlert()
                    alert.messageText = "Trust this project?"
                    alert.informativeText =
                        root
                        + "\n\nLaTeX compilation can run project recipes and latexmk configuration. Only trust projects whose authors you trust. MCP access is a separate setting for each manuscript."
                    alert.addButton(withTitle: "Trust Project and Open")
                    alert.addButton(withTitle: "Cancel")
                    if alert.runModal() != .alertFirstButtonReturn {
                        self.finish()
                        return
                    }
                }
                let legacy = self.legacyMode.state == .on
                self.status.stringValue = "Opening manuscript…"
                self.call([
                    legacy ? "launch" : "native-open", input, root, mode, self.resources, "approved",
                    info["configurationKey"] as? String ?? "",
                ]) { value in
                    self.finish()
                    guard let payload = value as? Payload else { return }
                    self.legacyMode.state = .off
                    self.refreshRecents()
                    if legacy {
                        self.status.stringValue = "Opened in VS Code."
                        return
                    }
                    do {
                        let paper = try Manuscript(app: self, payload: payload)
                        self.documents[root] = paper
                        paper.start()
                        self.window.orderOut(nil)
                    } catch { self.failure(error.localizedDescription) }
                }
            }
        }
    }
    func finish() {
        busy = false
        updateRecentActions()
        progress.stopAnimation(nil)
        status.stringValue = "Local writing · Local compilation"
    }
    func failure(_ message: String, url: String? = nil) {
        if ProcessInfo.processInfo.environment["LATEX_DESK_HOME"] != nil {
            fputs("LaTeX Desk: " + message + "\n", stderr)
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "LaTeX Desk needs attention"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        let link = url ?? (message.contains("MacTeX") ? "https://tug.org/mactex/" : nil)
        if link != nil { alert.addButton(withTitle: "Open Installation Page") }
        if alert.runModal() == .alertSecondButtonReturn, let link = link {
            NSWorkspace.shared.open(URL(string: link)!)
        }
    }
    @objc func guide() { NSWorkspace.shared.open(URL(fileURLWithPath: resources + "/USER_GUIDE.html")) }
    @objc func mcpInfo() {
        let a = NSAlert()
        a.messageText = "Connect LaTeX Desk to Codex"
        a.informativeText =
            "1. Add the local server once using the Terminal command below. Restart the MCP client.\n\n2. Open your manuscript here and switch on MCP in its writing window. Access is remembered by main file and ends when its window closes.\n\n3. Select a passage, then ask Codex to edit the selection and check the PDF. To identify one window explicitly, paste its MCP reference (⇧⌘C). Shared manuscripts are accessible to local MCP clients running under your account."
        let command =
            "codex mcp add latex-desk -- '"
            + (resources + "/runtime/latex-desk-mcp").replacingOccurrences(of: "'", with: "'\\''") + "'"
        let field = NSTextField(wrappingLabelWithString: command)
        field.frame = NSRect(x: 0, y: 0, width: 390, height: 62)
        field.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        field.isSelectable = true
        a.accessoryView = field
        a.addButton(withTitle: "Done")
        a.addButton(withTitle: "Copy Command")
        if a.runModal() == .alertSecondButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
        }
    }
    @objc func about() {
        let a = NSAlert()
        a.messageText = "LaTeX Desk 0.5.0"
        a.informativeText =
            "Native LaTeX editor and PDF preview for Apple Silicon. Local MacTeX compilation, source history and optional MCP access."
        a.runModal()
    }
}
@main
enum LaTeXDeskMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = DeskApp()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
