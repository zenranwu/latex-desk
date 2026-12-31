import Cocoa
import UniformTypeIdentifiers

final class DeskApp: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var window: NSWindow!
    private var userGuide: WritingGuide?
    let table = NSTableView()
    let status = NSTextField(labelWithString: "")
    let progress = NSProgressIndicator()
    private var libraryRevision = 0
    // The indexer can discover and register new files. Never let it observe
    // the gap between a directory rename and the metadata transaction.
    let libraryIndexing = DispatchGroup()
    var recents: [[String: Any]] = [] {
        didSet {
            libraryRevision += 1
            (window as? ProjectBrowser)?.indexReady = true
        }
    }
    var busy = false {
        didSet { if busy { libraryRevision += 1 } }
    }
    var quitting = false
    var movingProject = false
    let legacyMode = NSButton(checkboxWithTitle: "Use VS Code for this project", target: nil, action: nil)
    var documents: [String: Manuscript] = [:] {
        didSet {
            if !quitting, window?.isVisible == true, documents.count < oldValue.count { prepareLibrary() }
        }
    }
    let codexButton = NSButton()
    var connectingCodex = false
    #if DESK_BUTTON_PROBE
    var resources: String { ProcessInfo.processInfo.environment["DESK_PROBE_RESOURCES"]! }
    #else
    var resources: String { Bundle.main.resourcePath! }
    #endif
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
        // A Dock click activates the current workspace. It is not a Home command.
        // Leave visible windows (including sheets and the guide) in AppKit's order.
        if flag { return true }
        restoreWorkspace()
        return false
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
        let revision = libraryRevision
        if window.isMiniaturized { window.deminiaturize(nil) }
        prepareLibrary()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if revision == libraryRevision { refreshRecents() }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if movingProject { return .terminateCancel }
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
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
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
        menu.addItem(withTitle: "Home — Project Library", action: #selector(showProjects), keyEquivalent: "0").target = self
        menu.addItem(withTitle: "Open Another Tab…", action: #selector(newWindowForTab(_:)), keyEquivalent: "t").target = self
        menu.addItem(withTitle: "Open Recent…", action: #selector(showRecents), keyEquivalent: "").target = self
        menu.delegate = self
        menu.addItem(withTitle: "Add to Library…", action: #selector(WritingWindow.showInLibrary(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Import Overleaf ZIP…", action: #selector(importZIP), keyEquivalent: "I").target = self
        menu.addItem(withTitle: "New Folder…", action: #selector(newLibraryFolder), keyEquivalent: "").target = self
        let legacy = NSMenuItem()
        legacy.view = legacyMode
        legacyMode.frame = NSRect(x: 0, y: 0, width: 235, height: 26)
        legacyMode.title = "Open next project in VS Code"
        menu.addItem(legacy)
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Save and Build", action: #selector(WritingWindow.saveDocument(_:)), keyEquivalent: "s")
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Show Source in Finder", action: #selector(WritingWindow.showSourceInFinder(_:)),
            keyEquivalent: "r")
        menu.addItem(
            withTitle: "Show PDF in Finder", action: #selector(WritingWindow.showPDFInFinder(_:)),
            keyEquivalent: "r"
        ).keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(
            withTitle: "Open Project Folder", action: #selector(WritingWindow.openProjectFolder(_:)),
            keyEquivalent: "")
        menu.addItem(
            withTitle: "Open Project Data Folder", action: #selector(WritingWindow.openProjectDataFolder(_:)),
            keyEquivalent: "")
        menu.addItem(.separator())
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
        dm.addItem(withTitle: "Project Files…", action: #selector(WritingWindow.openFiles(_:)), keyEquivalent: "B")
        dm.addItem(withTitle: "Outline…", action: #selector(WritingWindow.outline(_:)), keyEquivalent: "o")
            .keyEquivalentModifierMask = [.command, .option]
        dm.addItem(withTitle: "Find in Manuscript…", action: #selector(WritingWindow.searchManuscript(_:)), keyEquivalent: "F")
        dm.addItem(withTitle: "Word Count…", action: #selector(WritingWindow.wordCount(_:)), keyEquivalent: "")
        dm.addItem(.separator())
        dm.addItem(
            withTitle: "Build or Stop PDF", action: #selector(WritingWindow.buildPDF(_:)), keyEquivalent: "b"
        ).keyEquivalentModifierMask = [.command, .option]
        dm.addItem(withTitle: "Show in PDF", action: #selector(WritingWindow.syncPDF(_:)), keyEquivalent: "j")
            .keyEquivalentModifierMask = [.command, .option]
        dm.addItem(withTitle: "Back in PDF", action: #selector(ManuscriptPDFView.backInPDF(_:)), keyEquivalent: "[")
        dm.addItem(withTitle: "Forward in PDF", action: #selector(ManuscriptPDFView.forwardInPDF(_:)), keyEquivalent: "]")
        dm.addItem(.separator())
        dm.addItem(withTitle: "Project Chat", action: #selector(WritingWindow.openAssistant(_:)),
                   keyEquivalent: "a").keyEquivalentModifierMask = [.command, .option]
        dm.addItem(withTitle: "Edit Selection…", action: #selector(WritingWindow.selectionTools(_:)), keyEquivalent: "")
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
        wm.addItem(.separator())
        wm.addItem(withTitle: "Show Previous Tab", action: #selector(NSWindow.selectPreviousTab(_:)),
                   keyEquivalent: "[").keyEquivalentModifierMask = [.command, .shift]
        wm.addItem(withTitle: "Show Next Tab", action: #selector(NSWindow.selectNextTab(_:)),
                   keyEquivalent: "]").keyEquivalentModifierMask = [.command, .shift]
        NSApp.windowsMenu = wm
        let help = NSMenuItem()
        bar.addItem(help)
        let hm = NSMenu(title: "Help")
        help.submenu = hm
        hm.addItem(withTitle: "User Guide", action: #selector(guide), keyEquivalent: "?").target = self
        hm.addItem(withTitle: "Connect Codex", action: #selector(connectCodex), keyEquivalent: "").target = self
        NSApp.mainMenu = bar
        NSApp.helpMenu = hm
    }
    func label(_ value: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSTextField {
        let l = NSTextField(labelWithString: value)
        l.font = NSFont.systemFont(ofSize: size, weight: weight)
        l.lineBreakMode = .byWordWrapping
        return l
    }
    func updateRecentActions() {
        (window as? ProjectBrowser)?.newButton.isEnabled = !busy
        (window as? ProjectBrowser)?.importButton.isEnabled = !busy
    }
    @objc func renameRecent(_ sender: Any?) {
        guard !busy, let row = selectedProject(sender), let root = row["root"] as? String,
              let project = row["project"] as? String, row["trashed"] as? Bool != true else { return }
        let count = recents.filter { $0["project"] as? String == project && $0["trashed"] as? Bool != true }.count
        let alert = NSAlert()
        alert.messageText = "Rename Manuscript"
        alert.informativeText = "Choose a title for “" + (root as NSString).lastPathComponent
            + "” in the library and tabs. Files and folders on disk will keep their names."
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Use Folder Name")
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: count > 1 ? 58 : 28))
        let field = NSTextField(string: row["name"] as? String ?? "")
        field.frame = NSRect(x: 0, y: form.bounds.height - 27, width: 420, height: 26)
        field.placeholderString = "Manuscript title"
        field.setAccessibilityLabel("Manuscript title")
        form.addSubview(field)
        let all = NSButton(checkboxWithTitle: "Apply to all \(count) manuscripts in this project", target: nil, action: nil)
        all.state = .off
        if count > 1 {
            all.frame = NSRect(x: 0, y: 0, width: 420, height: 23)
            all.toolTip = "Replace all manuscript titles in “" + (project as NSString).lastPathComponent + "”"
            form.addSubview(all)
        }
        alert.accessoryView = form
        alert.window.initialFirstResponder = field
        busy = true
        updateRecentActions()
        alert.beginSheetModal(for: window) { answer in
            guard answer == .alertFirstButtonReturn || answer == .alertThirdButtonReturn else {
                self.finish()
                return
            }
            let name = answer == .alertThirdButtonReturn ? "" : field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if answer == .alertFirstButtonReturn && name.isEmpty {
                self.finish()
                self.failure("Enter a title, or choose Use Folder Name.")
                return
            }
            let scope = all.state == .on ? "folder" : "one"
            self.call(["rename-recent", root, name, scope, self.libraryRoot.path]) { value in
                self.finish()
                guard let rows = value as? [Payload] else { return }
                for entry in rows {
                    guard let file = entry["root"] as? String, let paper = self.documents[file],
                          let title = entry["name"] as? String, let custom = entry["hasDisplayName"] as? Bool,
                          paper.info.name != title || paper.info.hasDisplayName != custom else { continue }
                    paper.setDisplayName(title, custom: custom)
                }
                if self.window.isVisible { self.prepareLibrary() }
                self.refreshRecents()
                self.status.stringValue = "Manuscript title updated."
            }
        }
    }
    @objc func openTex() { choose(folder: false) }
    @objc func openProject() { choose(folder: true) }
    @objc func newTex() { createDocument(project: false) }
    @objc func newProject() { createDocument(project: true) }
    func createDocument(project: Bool) {
        guard !busy, let destination = libraryDestination() else { return }
        let alert = NSAlert()
        alert.messageText = project ? "New LaTeX Project" : "New LaTeX Document"
        let file = project ? "main.tex" : "a matching .tex file"
        alert.informativeText = "Create a folder with \(file) in “\(destination.lastPathComponent)”."
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 355, height: 68))
        let field = NSTextField(frame: NSRect(x: 0, y: 40, width: 355, height: 26))
        field.placeholderString = project ? "Project name" : "Document name"
        field.setAccessibilityLabel(field.placeholderString)
        field.stringValue = project ? "Untitled Paper" : "Untitled"
        let caption = label("Engine", 13)
        caption.frame = NSRect(x: 0, y: 5, width: 72, height: 20)
        let engine = NSPopUpButton(frame: NSRect(x: 72, y: 0, width: 283, height: 28))
        engine.addItems(withTitles: ["pdfLaTeX", "XeLaTeX", "LuaLaTeX"])
        engine.setAccessibilityLabel("LaTeX engine")
        for view in [field, caption, engine] as [NSView] { form.addSubview(view) }
        alert.accessoryView = form
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: NSApp.keyWindow ?? window) { answer in
            guard answer == .alertFirstButtonReturn, !self.busy,
                  let folder = self.libraryDestination(), folder == destination else { return }
            var name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !project, name.lowercased().hasSuffix(".tex") {
                name = name.dropLast(4).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let reserved = ["build", "dist", "output", "node_modules", "__MACOSX"]
            guard !name.isEmpty, !name.hasPrefix("."), !reserved.contains(name),
                  !name.contains("/"), !name.contains("\\"), !name.contains(":"),
                  name.rangeOfCharacter(from: .controlCharacters) == nil,
                  name.utf8.count <= (project ? 255 : 251) else {
                self.failure("Use a short, visible name without a path, control characters or a reserved build folder name.")
                return
            }
            let target = folder.appendingPathComponent(name, isDirectory: true)
            guard !FileManager.default.fileExists(atPath: target.path) else {
                self.failure("“\(name)” already exists. Choose another name.")
                return
            }
            let url = project ? target : folder.appendingPathComponent(name + ".tex", isDirectory: false)
            self.busy = true
            self.status.stringValue = "Creating document…"
            self.progress.startAnimation(nil)
            self.call([
                "create", project ? "project" : "article", url.path,
                ["pdflatex", "xelatex", "lualatex"][engine.indexOfSelectedItem],
            ]) { value in
                self.finish()
                if let created = value as? [String: Any], let file = created["file"] as? String {
                    self.resetLibraryFilters()
                    if folder.path != self.libraryRoot.path { (self.window as? ProjectBrowser)?.folder = folder }
                    self.openPath(file)
                    // Index even if the user cancels the trust dialog. Starting
                    // the open first keeps it from invalidating this refresh.
                    self.refreshRecents()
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
    func applicationDidBecomeActive(_ notification: Notification) {
        if !busy, let browser = window as? ProjectBrowser, browser.libraryIssue != nil,
            browser.attachedSheet == nil { refreshRecents() }
    }

    @objc func reconnectLibrary() {
        guard !busy, window.attachedSheet == nil else { return }
        let root = libraryRoot
        if (try? libraryTree().checked([])) != nil { refreshRecents(); return }
        reopenDirectory(root, library: true) {
            guard root == self.libraryRoot else { return }
            self.refreshRecents()
        }
    }

    // Reopening a known folder is independent of changing the library path.
    // Use a native picker so users can grant access to just this directory.
    private func reopenDirectory(_ directory: URL, library: Bool, then: @escaping () -> Void) {
        guard window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.title = library ? "Reconnect Library" : "Reopen Project Folder"
        panel.prompt = library ? "Reconnect" : "Open Folder"
        panel.message = "Select the original folder “" + directory.lastPathComponent
            + "” to restore access. Your files will stay in place."
        panel.directoryURL = directory
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.resolvesAliases = false
        window.makeKeyAndOrderFront(nil)
        panel.beginSheetModal(for: window) { response in
            DispatchQueue.main.async {
                guard response == .OK, let url = panel.url else { return }
                guard url.standardizedFileURL.path == directory.standardizedFileURL.path else {
                    self.failure("Select the original folder. No files were moved.\n\n" + directory.path)
                    return
                }
                guard Self.directoryError(directory) == 0 else {
                    self.failure("Check this folder and its permissions in System Settings → Privacy & Security → Files and Folders → LaTeX Desk.\n\n" + directory.path)
                    return
                }
                then()
            }
        }
    }
    private static func directoryError(_ url: URL) -> Int32 {
        let fd = Darwin.open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if fd < 0 { return errno }
        Darwin.close(fd)
        return 0
    }

    func refreshRecents() {
        libraryRevision += 1
        let revision = libraryRevision
        guard !movingProject, let browser = window as? ProjectBrowser else { return }
        guard (try? libraryTree().checked([])) != nil else {
            let code = Self.directoryError(libraryRoot)
            browser.libraryIssue = (code == EPERM || code == EACCES)
                ? "Allow access to your library" : "Library unavailable"
            recents = []
            reloadProjects()
            return
        }
        libraryIndexing.enter()
        call(["library-index", libraryRoot.path], onAccessDenied: {
            guard revision == self.libraryRevision else { return }
            browser.libraryIssue = "Allow access to your library"
            self.recents = []
            self.reloadProjects()
        }) { value in
            defer { self.libraryIndexing.leave() }
            guard revision == self.libraryRevision, let rows = value as? [Payload] else { return }
            browser.libraryIssue = nil
            self.recents = rows.filter { $0["inLibrary"] as? Bool == true }
            self.reloadProjects()
            self.selectRevealedProject()
        }
    }
    func openPath(
        _ input: String, preferredRoot: String? = nil, rememberedMode: String? = nil,
        rememberedConfig: String? = nil, projectSource: String? = nil, retriedAccess: Bool = false
    ) {
        if busy { return }
        let sourceURL = URL(fileURLWithPath: input)
        let folder = sourceURL.hasDirectoryPath ? sourceURL : sourceURL.deletingLastPathComponent()
        func askToReopen() {
            guard !retriedAccess else {
                self.failure("Check folder permissions in System Settings → Privacy & Security → Files and Folders → LaTeX Desk.\n\n" + folder.path)
                return
            }
            self.reopenDirectory(folder, library: false) {
                self.openPath(input, preferredRoot: preferredRoot, rememberedMode: rememberedMode,
                              rememberedConfig: rememberedConfig, projectSource: projectSource, retriedAccess: true)
            }
        }
        let code = Self.directoryError(folder)
        if code == EPERM || code == EACCES { askToReopen(); return }
        busy = true
        status.stringValue = "Checking project…"
        progress.startAnimation(nil)
        call(["inspect", input], onAccessDenied: { DispatchQueue.main.async { askToReopen() } }) { value in
            guard let info = value as? [String: Any], let candidates = info["candidates"] as? [String],
                !candidates.isEmpty
            else {
                self.finish()
                return
            }
            let rememberedRoot = preferredRoot != nil && candidates.contains(preferredRoot!)
            if preferredRoot != nil && !rememberedRoot {
                self.finish()
                self.failure("The saved main file has moved or changed. Choose its new location with Open .tex…")
                return
            }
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
                if let editor = paper.ui.window { self.activateEditor(editor) }
                paper.reopen(requested: info["requested"] as? String)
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
                    self.openPath(other[popup.indexOfSelectedItem], preferredRoot: root, projectSource: projectSource)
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
                        paper.ui.libraryActionTitle = self.libraryActionTitle(for: root)
                        paper.ui.onLibrary = { [weak self, weak paper] in
                            guard let self, let paper, self.documents[root] === paper else { return }
                            self.manageOpenProject(paper.info)
                        }
                        paper.ui.onProjectFiles = { [weak self, weak paper] in
                            guard let self, let paper, let host = paper.ui.window, paper.save() else { return }
                            self.browseFiles(on: host, directory: paper.info.project, root: paper.info.root)
                        }
                        self.documents[root] = paper
                        self.attachManuscript(paper)
                        paper.start()
                        if let projectSource { paper.openProjectSource(projectSource) }
                    } catch { self.failure(error.localizedDescription) }
                }
            }
        }
    }
    func finish() {
        busy = false
        updateRecentActions()
        progress.stopAnimation(nil)
        status.stringValue = ""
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
    @objc func guide() {
        if userGuide == nil { userGuide = WritingGuide(resources: resources) }
        userGuide?.present()
    }
    @objc func about() {
        let a = NSAlert()
        a.messageText = "LaTeX Desk " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
        a.informativeText =
            "Native LaTeX editor and PDF preview for Apple Silicon. Local MacTeX compilation, source history and optional MCP access."
        a.runModal()
    }
}
#if !DESK_BUTTON_PROBE
@main
enum LaTeXDeskMain {
    static func main() {
        if CommandLine.arguments.dropFirst().contains("--configure-custom-api") {
            let result: WritingAISettings.Provisioning = CommandLine.arguments.count == 2
                ? WritingAISettings.configureCustomAPI(from: .standardInput) : .invalid
            if result == .configured || result == .existing {
                print(result.rawValue)
                return
            }
            fputs(result.rawValue + "\n", stderr)
            exit(1)
        }
        let app = NSApplication.shared
        let delegate = DeskApp()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
#endif
