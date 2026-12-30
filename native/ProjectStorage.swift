import Cocoa

extension DeskApp {
    var libraryRoot: URL {
        let path = UserDefaults.standard.string(forKey: "LaTeXDesk.LibraryRoot")
            ?? NSHomeDirectory() + "/Documents/LaTeX Projects"
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    private var projectPaths: [String] {
        recents.compactMap { $0["trashed"] as? Bool == true ? nil : $0["project"] as? String }
    }
    func libraryTree() throws -> LibraryFolderTree {
        try LibraryFolderTree(root: libraryRoot, projects: projectPaths)
    }
    private func parts(_ selected: URL) -> [String] {
        Array(selected.pathComponents.dropFirst(libraryRoot.pathComponents.count))
    }
    func libraryDestination() -> URL? {
        let folder = (window as? ProjectBrowser)?.folder ?? libraryRoot
        do {
            let url = try libraryTree().checked(parts(folder))
            guard url.path == folder.path,
                  !projectPaths.contains(where: { $0 != libraryRoot.path && (url.path == $0 || url.path.hasPrefix($0 + "/")) })
            else { failure("Choose a folder in the library outside existing projects."); return nil }
            return url
        } catch {
            failure("Could not use the library folder.\n\n" + error.localizedDescription)
            return nil
        }
    }

    @objc func newLibraryFolder() {
        guard !busy, window.attachedSheet == nil, let parent = libraryDestination() else { return }
        window.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = "New folder"
        alert.informativeText = "Create a folder in “\(parent == libraryRoot ? "Library root" : parent.lastPathComponent)”."
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        input.placeholderString = "Folder name"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn, self.libraryDestination() == parent else { return }
            do {
                let tree = try self.libraryTree()
                let path = self.parts(parent)
                let name = try tree.create(input.stringValue, in: path)
                self.navigate(folder: tree.url(path + [name]))
            } catch { self.failure(error.localizedDescription) }
        }
    }
    func addFolderActions(to menu: NSMenu, for folder: URL) {
        let rename = menu.addItem(withTitle: "Rename Folder…", action: #selector(renameLibraryFolder(_:)), keyEquivalent: "")
        rename.target = self
        rename.representedObject = folder
    }

    @objc func renameLibraryFolder(_ sender: NSMenuItem) {
        guard !busy, let browser = window as? ProjectBrowser, browser.attachedSheet == nil,
              let folder = sender.representedObject as? URL, folder.path.hasPrefix(libraryRoot.path + "/"),
              let tree = try? libraryTree() else { return }
        let path = parts(folder)
        guard let original = path.last, (try? tree.checked(path))?.path == folder.path,
              let identity = try? folder.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        else { failure("This folder is no longer available. Refresh the library and try again."); return }
        let alert = NSAlert()
        alert.messageText = "Rename Folder"
        alert.informativeText = "Rename “" + path.joined(separator: " / ") +
            "” on disk, including the path to every project inside. Affected tabs will be saved and closed. " +
            "Existing MCP permissions will follow the projects."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 335, height: 26))
        field.stringValue = original
        field.setAccessibilityLabel("New folder name")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: browser) { reply in
            guard reply == .alertFirstButtonReturn, !self.busy, self.libraryRoot.path == tree.root.path else { return }
            do {
                let current = try self.libraryTree()
                let name = try current.folderName(field.stringValue)
                guard original != name else { return }
                let url = try current.checked(path)
                let latest = try url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
                guard identity.isEqual(latest) else { self.failure("The folder changed. Select it again."); return }
                let plan = try ProjectRootMove(renaming: url, to: name, in: current)
                self.withClosedProjects(under: plan.oldPath) {
                    do { try plan.move() }
                    catch { self.finishMoving(); self.failure(error.localizedDescription); return }
                    self.call(["relocate-library", plan.oldPath, plan.newPath, "1"]) { result in
                        guard result != nil else {
                            do { try plan.rollback() }
                            catch { self.failure("Check both locations before continuing.\n\n" + plan.oldPath +
                                "\n" + plan.newPath + "\n\n" + error.localizedDescription) }
                            self.finishMoving()
                            return
                        }
                        self.renameSidebarFolder(path, to: name)
                        self.finishMoving()
                        browser.folder = URL(fileURLWithPath: plan.newPath, isDirectory: true)
                        self.status.stringValue = "Folder renamed."
                    }
                }
            } catch { self.failure(error.localizedDescription) }
        }
    }

    static func locationNote(_ item: Payload) -> String {
        let previous = (item["previousRoots"] as? [String] ?? []).last
        let projectID = item["stableId"] as? String ?? ""
        let path = item["root"] as? String ?? ""
        var lines = ["LaTeX Desk · projectId=" + projectID]
        if let previous { lines.append("Previous main file: " + previous) }
        lines.append("Current main file: " + path)
        lines.append("Use list_documents to confirm the current root and documentId before editing. Do not recreate an old path.")
        return lines.joined(separator: "\n")
    }

    @objc func copyLocationForAI(_ sender: Any?) {
        guard let row = selectedProject(sender) else { return }
        copyLocation(row)
    }

    private func copyLocation(_ row: Payload) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.locationNote(row), forType: .string)
        status.stringValue = "Location copied. Paste it into the original AI conversation."
    }

    func libraryActionTitle(for root: String) -> String {
        root.hasPrefix(libraryRoot.path + "/") ? "Reveal in Library" : "Add to Library…"
    }

    func manageOpenProject(_ info: Project) {
        guard !busy, window.attachedSheet == nil else { return }
        let root = info.root
        resetLibraryFilters()
        if root.hasPrefix(libraryRoot.path + "/") {
            (window as? ProjectBrowser)?.revealRoot = root
            showProjects()
            return
        }
        showProjects()
        chooseDestination(["root":root, "project":info.project], action: .add)
    }

    func selectRevealedProject() {
        guard let browser = window as? ProjectBrowser, let root = browser.revealRoot,
              let index = browser.indices.firstIndex(where: { recents[$0]["root"] as? String == root }) else { return }
        let row = browser.folderRows.count + index
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func addRecentToLibrary(_ row: Payload) {
        guard !busy, let root = row["root"] as? String, !root.hasPrefix(libraryRoot.path + "/") else { return }
        reviewFolder(row, into: libraryRoot, action: .add)
    }

    private enum FolderAction: String {
        case add = "Add to Library", move = "Move Project", rename = "Rename Folder", copy = "Copy Project"
    }

    @objc func moveProject(_ sender: Any?) {
        guard !busy, let row = selectedProject(sender), row["trashed"] as? Bool != true else { return }
        chooseDestination(row, action: .move)
    }

    @discardableResult
    func reviewDroppedProject(_ token: String, into folder: URL) -> Bool {
        guard let row = projectForDrop(token, into: folder), let tree = try? libraryTree(),
              (try? tree.checked(parts(folder)))?.path == folder.path else { return false }
        (window as? ProjectBrowser)?.dragProject = nil
        reviewFolder(row, into: folder, action: .move)
        return true
    }

    @objc func copyProject(_ sender: Any?) {
        guard !busy, let row = selectedProject(sender), row["trashed"] as? Bool != true else { return }
        chooseDestination(row, action: .copy)
    }

    @objc func renameProjectFolder(_ sender: Any?) {
        guard !busy, let row = selectedProject(sender), row["trashed"] as? Bool != true,
              let folder = row["project"] as? String else { return }
        reviewFolder(row, into: URL(fileURLWithPath: folder, isDirectory: true).deletingLastPathComponent(), action: .rename)
    }

    private func chooseDestination(_ row: Payload, action: FolderAction) {
        let base = libraryRoot
        ProjectFolders.present(on: window, root: base, projects: projectPaths, organizing: true) { [weak self] destination in
            DispatchQueue.main.async {
                guard let self, self.libraryRoot == base else { return }
                self.reviewFolder(row, into: destination, action: action)
            }
        }
    }

    private func availableName(_ name: String, in folder: URL) -> String {
        for i in 1...1000 {
            let candidate = i == 1 ? name : name + " " + String(i)
            var info = stat()
            if lstat(folder.appendingPathComponent(candidate).path, &info) != 0 { return candidate }
        }
        return name
    }

    private func reviewFolder(_ row: Payload, into target: URL, action: FolderAction) {
        guard !busy, let root = row["root"] as? String, let old = row["project"] as? String else { return }
        let base = libraryRoot.path
        guard (action == .add ? !old.hasPrefix(base + "/") : old.hasPrefix(base + "/")),
              !projectPaths.contains(where: { $0 != base && (target.path == $0 || target.path.hasPrefix($0 + "/")) })
        else { failure("Choose a dedicated project folder and a destination outside other projects."); return }
        if action == .move && (old as NSString).deletingLastPathComponent == target.path {
            failure("This project is already in that folder. Choose Rename Folder to change its name.")
            return
        }
        let name = (old as NSString).lastPathComponent
        let proposal = availableName(action == .copy ? name + " Copy" : name, in: target)
        let plan: ProjectRelocation
        do {
            plan = try ProjectRelocation(root: root, project: old, destination: target.path, library: base, name: proposal)
        } catch { failure(error.localizedDescription); return }
        busy = true
        updateRecentActions()
        status.stringValue = "Checking project folder…"
        progress.startAnimation(nil)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try ProjectContents(plan.oldFolder) }
            DispatchQueue.main.async {
                self.finish()
                guard !self.quitting, self.libraryRoot.path == base, self.window.attachedSheet == nil else { return }
                do {
                    let contents = try result.get()
                    self.confirmFolder(plan, contents: contents, action: action, target: target)
                } catch { self.failure(error.localizedDescription) }
            }
        }
    }

    private func confirmFolder(_ original: ProjectRelocation, contents: ProjectContents, action: FolderAction, target: URL) {
        let base = libraryRoot.path
        let alert = NSAlert()
        alert.messageText = action.rawValue + "?"
        let editable = action == .rename || action == .copy
        let detail: String
        switch action {
        case .copy:
            detail = "LaTeX Desk will save edits and copy the entire folder, including hidden files. The original stays in place. The copy starts with its own history and MCP off."
        case .rename:
            detail = "This renames the folder on disk for every manuscript inside. Custom titles stay unchanged. To change only one title, choose Rename Manuscript instead. LaTeX Desk will save and close affected tabs."
        default:
            detail = "This moves the entire folder, including other manuscripts, subfolders and hidden files. Close other editors first. LaTeX Desk will save and close affected tabs."
        }
        alert.informativeText = "From  " + original.oldFolder + "\n\nTo  " + (editable ? target.path : original.newFolder)
            + "\n\n" + contents.summary + "\n\n" + detail
        let keep = NSButton(checkboxWithTitle: "Keep MCP access and share previous paths", target: nil, action: nil)
        keep.state = .on
        let field = NSTextField(string: ((action == .rename ? original.oldFolder : original.newFolder) as NSString).lastPathComponent)
        field.setAccessibilityLabel("Folder name")
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        if editable {
            stack.addArrangedSubview(NSTextField(labelWithString: action == .rename ? "New folder name" : "Copy name"))
            stack.addArrangedSubview(field)
            field.widthAnchor.constraint(equalToConstant: 365).isActive = true
            alert.window.initialFirstResponder = field
        }
        if action != .copy { stack.addArrangedSubview(keep) }
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack
        alert.addButton(withTitle: action.rawValue)
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { reply in
            guard reply == .alertFirstButtonReturn, !self.busy, self.libraryRoot.path == base else { return }
            do {
                try original.validateMain()
                let plan = editable ? try ProjectRelocation(root: original.oldRoot, project: original.oldFolder,
                    destination: target.path, library: base, name: field.stringValue) : original
                if action == .copy {
                    self.performCopy(plan, contents: contents)
                } else {
                    self.performMove(plan, keepAccess: keep.state == .on, reviewed: contents) { _ in
                        (self.window as? ProjectBrowser)?.revealRoot = plan.newRoot
                        self.status.stringValue = action == .rename ? "Folder renamed." :
                            "Moved to \(target.lastPathComponent). Reopen shared manuscripts to update Codex."
                    }
                }
            } catch { self.failure(error.localizedDescription) }
        }
    }

    @objc func trashProject(_ sender: NSMenuItem) {
        guard !busy, let item = selectedProject(sender), item["trashed"] as? Bool != true,
              let root = item["root"] as? String, let project = item["project"] as? String,
              project.hasPrefix(libraryRoot.path + "/") else { return }
        let alert = NSAlert()
        alert.messageText = "Move “\((project as NSString).lastPathComponent)” to Trash?"
        alert.informativeText = """
            The entire folder, including all manuscripts and supporting files, will move to the library’s Trash. LaTeX Desk will save and close affected windows and revoke their MCP access. You can restore the folder later.
            """
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { reply in
            guard reply == .alertFirstButtonReturn else { return }
            do {
                let slot = try self.makeTrashSlot()
                do {
                    let plan = try ProjectRelocation(root: root, project: project, destination: slot.path,
                        library: self.libraryRoot.path, name: (project as NSString).lastPathComponent, operation: .trash)
                    self.performMove(plan, keepAccess: false) { _ in self.status.stringValue = "Project moved to Trash." }
                } catch { _ = rmdir(slot.path); throw error }
            } catch { self.failure(error.localizedDescription) }
        }
    }

    private func makeTrashSlot() throws -> URL {
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY
        let base = Darwin.open(libraryRoot.path, flags)
        guard base >= 0 else { throw POSIXError(.EACCES) }
        defer { Darwin.close(base) }
        guard mkdirat(base, ".Trash", 0o700) == 0 || errno == EEXIST else { throw POSIXError(.EACCES) }
        let bin = openat(base, ".Trash", flags)
        guard bin >= 0 else { throw POSIXError(.EACCES) }
        defer { Darwin.close(bin) }
        let name = UUID().uuidString
        guard mkdirat(bin, name, 0o700) == 0 else { throw POSIXError(.EACCES) }
        return libraryRoot.appendingPathComponent(".Trash").appendingPathComponent(name, isDirectory: true)
    }

    @objc func restoreButton(_ sender: NSButton) {
        let item = NSMenuItem()
        item.representedObject = sender.identifier?.rawValue
        restoreProject(item)
    }
    @objc func restoreProject(_ sender: NSMenuItem) {
        guard !busy, let row = selectedProject(sender), row["trashed"] as? Bool == true,
              let root = row["root"] as? String, let origin = row["trashOrigin"] as? String,
              origin.hasPrefix(libraryRoot.path + "/"), root.hasPrefix(libraryRoot.path + "/.Trash/") else { return }
        let path = parts(URL(fileURLWithPath: root))
        guard path.count >= 4 else { return }
        do {
            let tree = try libraryTree()
            let old = tree.url(Array(path.prefix(3)))
            let original = URL(fileURLWithPath: origin, isDirectory: true)
            let parent = original.deletingLastPathComponent()
            let destination = (try? tree.checked(parts(parent))) ?? libraryRoot
            let name = availableName(original.lastPathComponent, in: destination)
            let plan = try ProjectRelocation(root: root, project: old.path, destination: destination.path,
                library: libraryRoot.path, name: name, operation: .restore)
            let alert = NSAlert()
            alert.messageText = "Restore project?"
            alert.informativeText = "Restore the entire folder to\n\n" + plan.newFolder + "\n\nMCP access will stay off."
            alert.addButton(withTitle: "Restore")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { reply in
                if reply == .alertFirstButtonReturn {
                    self.performMove(plan, keepAccess: false) { _ in
                        _ = rmdir(old.deletingLastPathComponent().path)
                        self.status.stringValue = "Project restored."
                    }
                }
            }
        } catch { failure(error.localizedDescription) }
    }

    private func affectedProjects(under path: String) -> [Manuscript] {
        documents.values.filter { paper in
            paper.info.root.hasPrefix(path + "/") ||
                (path.hasPrefix(paper.info.project + "/") &&
                    paper.files.contains { (paper.info.project + "/" + $0).hasPrefix(path + "/") })
        }
    }

    func withClosedProjects(under path: String, proceed: @escaping () -> Void) {
        guard !busy else { return }
        let affected = affectedProjects(under: path)
        guard affected.allSatisfy({ !$0.building && $0.ui.window?.attachedSheet == nil }) else {
            failure("Finish the current build or close the dialog in the affected manuscript, then try again.")
            return
        }
        guard affected.allSatisfy({ $0.save() }) else { return }
        busy = true
        movingProject = true
        updateRecentActions()
        progress.startAnimation(nil)
        status.stringValue = "Moving projects…"
        for paper in affected { paper.ui.window?.close() }
        libraryIndexing.notify(queue: .main) {
            if !DeskHistory.finishPending(proceed) { proceed() }
        }
    }

    func finishMoving() {
        movingProject = false
        finish()
        resetLibraryFilters()
        recents = []
        (window as? ProjectBrowser)?.indexReady = false
        reloadProjects(refreshNav: false)
        refreshRecents()
    }

    private func pendingMain(_ plan: ProjectRelocation) -> Data? {
        affectedProjects(under: plan.oldFolder).first {
            $0.dirty &&
                (try? $0.info.url($0.current).path) == plan.oldRoot
        }.map { Data($0.ui.editor.string.utf8) }
    }

    func performCopy(_ plan: ProjectRelocation, contents: ProjectContents) {
        guard !busy, plan.operation == .move, plan.oldFolder.hasPrefix(libraryRoot.path + "/") else { return }
        do { try plan.validateMain() }
        catch { failure(error.localizedDescription); return }
        let affected = affectedProjects(under: plan.oldFolder)
        guard affected.allSatisfy({ !$0.building && $0.ui.window?.attachedSheet == nil }) else {
            failure("Finish the current build or close the dialog in the affected manuscript, then try again.")
            return
        }
        let draft = pendingMain(plan)
        guard affected.allSatisfy({ $0.save() }) else { return }
        busy = true
        movingProject = true
        updateRecentActions()
        status.stringValue = "Copying project…"
        progress.startAnimation(nil)
        let args = ["register-copy", plan.oldRoot, plan.oldFolder, plan.newFolder, libraryRoot.path]
        libraryIndexing.notify(queue: .main) {
            self.call(args + ["check"]) { value in
                guard value != nil else { self.finishMoving(); return }
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = Result { try contents.duplicate(plan, savedMain: draft) }
                    DispatchQueue.main.async {
                        switch result {
                        case .failure(let error):
                            self.finishMoving()
                            self.failure(error.localizedDescription)
                        case .success(let receipt):
                            self.call(args + ["commit"]) { value in
                                guard value != nil else {
                                    let path = receipt.park()
                                    self.finishMoving()
                                    self.failure("The original is unchanged. The unregistered copy is at:\n\n" + path)
                                    return
                                }
                                self.finishMoving()
                                (self.window as? ProjectBrowser)?.revealRoot = plan.newRoot
                                self.status.stringValue = "Project copied. MCP access is off for the copy."
                            }
                        }
                    }
                }
            }
        }
    }

    func performMove(_ plan: ProjectRelocation, keepAccess: Bool, reviewed: ProjectContents? = nil,
                     done: @escaping (Payload) -> Void) {
        do { try plan.validateMain() }
        catch { failure(error.localizedDescription); return }
        let savedMain = pendingMain(plan)
        withClosedProjects(under: plan.oldFolder) {
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try reviewed?.checkScope(plan.oldFolder)
                    try plan.move(savedMain: savedMain)
                } catch {
                    DispatchQueue.main.async { self.finishMoving(); self.failure(error.localizedDescription) }
                    return
                }
                DispatchQueue.main.async {
                    var args = ["relocate-project", plan.oldRoot, plan.oldFolder, plan.newFolder, keepAccess ? "1" : "0"]
                    if plan.operation != .move { args.append(plan.operation.rawValue) }
                    self.call(args) { value in
                        guard let items = value as? [Payload],
                              let selected = items.first(where: { $0["root"] as? String == plan.newRoot }) else {
                            do { try plan.rollback() }
                            catch { self.failure("Check the project location before continuing.\n\n" + plan.newFolder + "\n" + error.localizedDescription) }
                            self.finishMoving()
                            return
                        }
                        self.finishMoving()
                        done(selected)
                    }
                }
            }
        }
    }
}
