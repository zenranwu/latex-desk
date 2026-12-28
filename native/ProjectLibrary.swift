import Cocoa
import UniformTypeIdentifiers

extension DeskApp {
    private var editableProjects: [Payload] {
        recents.filter { $0["inLibrary"] as? Bool == true && $0["trashed"] as? Bool != true }
    }

    func resetLibraryFilters() {
        guard let browser = window as? ProjectBrowser else { return }
        browser.section = .all
        browser.folder = nil
        browser.group = nil
        browser.revealRoot = nil
        browser.search.stringValue = ""
    }

    func selectedProject(_ sender: Any?) -> Payload? {
        if let root = (sender as? NSMenuItem)?.representedObject as? String {
            return recents.first { $0["root"] as? String == root }
        }
        let index = recentIndex(table.selectedRow)
        return recents.indices.contains(index) ? recents[index] : nil
    }

    func openLibraryItem(_ row: Payload) {
        guard !busy, row["trashed"] as? Bool != true, let root = row["root"] as? String else { return }
        openPath(
            row["input"] as? String ?? root, preferredRoot: root,
            rememberedMode: row["mode"] as? String,
            rememberedConfig: row["configurationKey"] as? String)
    }

    // Mutations return the complete history, including external files. Always
    // rebuild the visible library from its physical folder after a successful edit.
    private func libraryChange(_ args: [String], message: String, reset: Bool = false) {
        guard !busy else { return }
        busy = true
        updateRecentActions()
        call(args + [libraryRoot.path]) { value in
            self.finish()
            guard value != nil else { return }
            if reset { self.resetLibraryFilters() }
            self.refreshRecents()
            self.status.stringValue = message
        }
    }

    @objc func toggleFavorite(_ sender: NSButton) {
        guard !busy else { return }
        let row: Payload?
        if let root = sender.identifier?.rawValue, root.hasPrefix("/") {
            row = recents.first { $0["root"] as? String == root }
        } else {
            row = recents.indices.contains(sender.tag) ? recents[sender.tag] : nil
        }
        guard let row, row["inLibrary"] as? Bool == true, row["trashed"] as? Bool != true,
            let root = row["root"] as? String
        else { return }
        let add = row["favorite"] as? Bool != true
        libraryChange(
            ["favorite-project", root, add ? "1" : "0"],
            message: add ? "Added to Favorites." : "Removed from Favorites.")
    }

    @objc func assignGroup(_ sender: Any?) {
        guard !busy, let row = selectedProject(sender), row["inLibrary"] as? Bool == true,
            row["trashed"] as? Bool != true, let root = row["root"] as? String,
            let folder = row["project"] as? String
        else { return }
        let existing = row["group"] as? String ?? ""
        let projects = editableProjects
        let tags = Set(projects.compactMap { $0["group"] as? String }.filter { !$0.isEmpty })
        let same = projects.filter { $0["project"] as? String == folder }.count
        let alert = NSAlert()
        alert.messageText = "Tag “" + (root as NSString).lastPathComponent + "”"
        alert.informativeText = "Choose a tag or type a new one. Tagging keeps the files in their current folder."
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 365, height: same > 1 ? 62 : 32))
        let field = NSComboBox(frame: NSRect(x: 0, y: container.bounds.height - 29, width: 365, height: 26))
        field.addItems(withObjectValues: tags.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        field.stringValue = existing
        field.placeholderString = "Tag name"
        field.setAccessibilityLabel("Tag name")
        container.addSubview(field)
        let all = NSButton(
            checkboxWithTitle: "Apply to all \(same) manuscripts in this folder", target: nil, action: nil)
        if same > 1 {
            all.frame = NSRect(x: 0, y: 1, width: 365, height: 22)
            all.toolTip = folder
            container.addSubview(all)
        }
        alert.accessoryView = container
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Apply")
        alert.addButton(withTitle: "Cancel")
        if !existing.isEmpty { alert.addButton(withTitle: "Remove Tag") }
        alert.beginSheetModal(for: window) { answer in
            guard answer == .alertFirstButtonReturn || answer == .alertThirdButtonReturn else { return }
            let name =
                answer == .alertThirdButtonReturn
                ? "" : field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty && answer == .alertFirstButtonReturn {
                self.failure("Enter a tag name.")
                return
            }
            self.libraryChange(
                ["group-project", root, name, all.state == .on ? "folder" : "one"],
                message: name.isEmpty ? "Tag removed." : "Tagged “\(name)”.", reset: true)
        }
    }

    @objc func renameGroup() { editGroup(remove: false) }
    @objc func dissolveGroup() { editGroup(remove: true) }

    private func editGroup(remove: Bool) {
        guard !busy, let browser = window as? ProjectBrowser, let old = browser.group, !old.isEmpty,
            editableProjects.contains(where: { $0["group"] as? String == old })
        else { return }
        let alert = NSAlert()
        alert.messageText = remove ? "Delete tag “\(old)”?" : "Rename tag “\(old)”"
        alert.informativeText =
            remove
            ? "All projects will remain in your library." : "Entering an existing tag name merges the two tags."
        let field = NSTextField(string: old)
        field.frame = NSRect(x: 0, y: 0, width: 330, height: 26)
        field.setAccessibilityLabel("Tag name")
        if !remove {
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
        }
        alert.addButton(withTitle: remove ? "Delete Tag" : "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { answer in
            guard answer == .alertFirstButtonReturn else { return }
            let new = remove ? "" : field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if new.isEmpty && !remove {
                self.failure("Enter a tag name.")
                return
            }
            self.libraryChange(
                ["rename-group", old, new], message: remove ? "Tag deleted." : "Tag updated.", reset: true)
        }
    }

    @objc func libraryFiles(_ sender: Any?) {
        guard !busy, let row = selectedProject(sender), let root = row["root"] as? String,
            let folder = row["project"] as? String
        else { return }
        browseFiles(on: window, directory: folder, root: root)
    }

    func browseFiles(on host: NSWindow, directory: String, root: String) {
        ProjectFiles.present(on: host, directory: directory, main: root) { [weak self] path in
            guard let self else { return }
            // A separate master gets its own window. A new, unreferenced chapter
            // is opened under this master only by the user's explicit choice.
            let independent = path == root || self.recents.contains { $0["root"] as? String == path }
            let master = independent ? path : root
            if let paper = self.documents[master] {
                paper.ui.window?.makeKeyAndOrderFront(nil)
                paper.openProjectSource(path)
            } else {
                let row = self.recents.first { $0["root"] as? String == master }
                self.openPath(
                    row?["input"] as? String ?? master, preferredRoot: master,
                    rememberedMode: row?["mode"] as? String,
                    rememberedConfig: row?["configurationKey"] as? String, projectSource: path)
            }
        }
    }

    @objc func importZIP() {
        guard !busy, let target = libraryDestination() else { return }
        window.makeKeyAndOrderFront(nil)
        let panel = NSOpenPanel()
        panel.title = "Import Overleaf ZIP"
        panel.message =
            "Import one or more projects or a batch ZIP into “\(target.lastPathComponent)”. Each project gets its own folder."
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        panel.beginSheetModal(for: window) { answer in
            guard answer == .OK, let destination = self.libraryDestination(), destination == target else { return }
            self.importArchives(panel.urls, into: destination)
        }
    }

    func importArchives(_ archives: [URL], into folder: URL) {
        guard !busy else { return }
        busy = true
        updateRecentActions()
        status.stringValue = "Importing projects…"
        progress.startAnimation(nil)
        DispatchQueue.global(qos: .userInitiated).async {
            var projects = [URL]()
            var errors = [String]()
            for zip in archives {
                do { projects += try ProjectArchive.importZIP(zip, into: folder) } catch {
                    errors.append(zip.lastPathComponent + " — " + error.localizedDescription)
                }
            }
            let results = projects
            let failures = errors
            DispatchQueue.main.async {
                if !failures.isEmpty { self.failure(failures.prefix(5).joined(separator: "\n")) }
                guard !results.isEmpty else { self.finish(); return }
                // Register the ZIP's outer folder as the project, including
                // entries whose main TeX file is nested inside a subdirectory.
                self.call(["add-folders-to-library"] + results.map(\.path)) { result in
                    self.finish()
                    self.resetLibraryFilters()
                    if folder.path != self.libraryRoot.path { (self.window as? ProjectBrowser)?.folder = folder }
                    self.refreshRecents()
                    if result != nil {
                        self.status.stringValue =
                            results.count == 1 ? "Imported 1 project." : "Imported \(results.count) projects."
                    }
                }
            }
        }
    }
}
