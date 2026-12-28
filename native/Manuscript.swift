import Cocoa

struct Project: Decodable {
    let id, name, root, project, master, selected, manifestFile, session, preview, final: String
    let files: [String]
    var access: URL { URL(fileURLWithPath: session).appendingPathComponent("mcp-access") }
    var position: URL { URL(fileURLWithPath: session).appendingPathComponent("editor-position.plist") }

    // Match Node's fs.realpathSync; Foundation abbreviates /private/tmp as /tmp.
    func canonical(_ url: URL) throws -> String {
        guard let resolved = realpath(url.path, nil) else { throw DeskError("Source is no longer available.") }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    func url(_ path: String) throws -> URL {
        let file = URL(fileURLWithPath: project).appendingPathComponent(path)
        let components = path.split(separator: "/")
        guard !path.hasPrefix("/"), !components.contains(where: { $0.hasPrefix(".") }),
            ["tex", "bib"].contains(file.pathExtension.lowercased()),
            try canonical(file) == project + "/" + path
        else {
            throw DeskError("The source has moved or points outside this manuscript.")
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
            let size = attrs[.size] as? Int, size <= 2 * 1024 * 1024
        else {
            throw DeskError("Open a regular UTF-8 source file up to 2 MB.")
        }
        return file
    }

    func read(_ path: String) throws -> String {
        let bytes = try Data(contentsOf: url(path))
        guard !bytes.contains(0), let source = String(data: bytes, encoding: .utf8) else {
            throw DeskError("This file needs UTF-8 encoding. Its contents were left unchanged.")
        }
        return source
    }
}

final class Manuscript {
    unowned let app: DeskApp
    let info: Project
    let ui: WritingWindow
    let worker: ManuscriptRuntime
    var files: [String]
    var current: String
    var saved: String
    var dirty: Bool { !ui.editor.string.utf8.elementsEqual(saved.utf8) }
    var lastFocused = Date().timeIntervalSince1970
    var documentId = ""
    var history: DeskHistory?
    var buildResult: Payload = [:]
    var building = false
    var pending = false
    var outdated = true
    var disconnected = false
    var closed = false

    init(app: DeskApp, payload: Payload) throws {
        self.app = app
        let p = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: payload))
        info = p
        files = p.files
        let position = NSDictionary(contentsOf: p.position)
        let restore = position?["path"] as? String ?? ""
        let initial =
            p.selected != p.master && p.files.contains(p.selected)
            ? p.selected : (p.files.contains(restore) ? restore : p.master)
        current = initial
        saved = try p.read(initial)
        worker = try ManuscriptRuntime(app: app, manifest: p.manifestFile)
        ui = WritingWindow(title: p.name + "  —  " + p.master, root: p.root)
        let cursor = initial == restore ? position?["offset"] as? Int ?? 0 : 0
        ui.setFiles(files, selected: current)
        ui.setSource(saved, selection: NSRange(location: max(0, min(cursor, saved.utf16.count)), length: 0))
    }

    func start() {
        worker.receive = { [weak self] in self?.receive($0) }
        ui.onFile = { [weak self] in self?.selectFile($0) }
        ui.onChange = { [weak self] in self?.update() }
        ui.onSave = { [weak self] in self?.saveAndBuild() }
        ui.onBuild = { [weak self] in
            guard let self else { return }
            if self.building {
                self.pending = false
                self.worker.send(["type": "stop"])
            } else {
                self.saveAndBuild()
            }
        }
        ui.onLog = { [weak self] in self?.showLog() }
        ui.onHistory = { [weak self] in
            guard let self else { return }
            if self.history == nil {
                self.history = DeskHistory(app: self.app, projectPath: self.info.manifestFile)
            }
            self.history?.showWindow(nil)
        }
        ui.onSync = { [weak self] in self?.forward() }
        ui.onReverse = { [weak self] in self?.reverse(page: $0, x: $1, y: $2) }
        ui.onFocus = { [weak self] in
            guard let self else { return }
            self.lastFocused = Date().timeIntervalSince1970
            self.checkDisk()
            self.worker.send(["type": "refresh"])
        }
        ui.onMCP = { [weak self] in self?.setSharing($0) }
        ui.onCopyReference = { [weak self] in
            guard let self else { return }
            guard !self.documentId.isEmpty else {
                self.app.failure("Turn on MCP in the lower-right corner to share this manuscript.")
                return
            }
            let reference =
                "LaTeX Desk · " + self.info.name + " · " + self.current + " · documentId=" + self.documentId
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(reference, forType: .string)
        }
        ui.shouldClose = { [weak self] in self?.confirmClose() ?? true }
        ui.onClose = { [weak self] in self?.close() }
        ui.showWindow(nil)
        if FileManager.default.fileExists(atPath: info.preview) { ui.showPDF(info.preview) }
        if (try? Data(contentsOf: info.access)) == Data(info.root.utf8) { setSharing(true, remember: false) }
        DeskHistory.capture(app: app, projectPath: info.manifestFile, reason: "Project opened")
        build()
    }

    func reopen(requested: String?) {
        ui.window?.makeKeyAndOrderFront(nil)
        if let requested, requested != info.root,
            let match = files.first(where: { info.project + "/" + $0 == requested })
        {
            selectFile(match)
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        documentId = ""
        worker.close()
        history?.close()
        let position: NSDictionary = ["path": current, "offset": ui.editor.selectedRange().location]
        position.write(to: info.position, atomically: true)
        app.documents.removeValue(forKey: info.root)
        if app.documents.isEmpty && !app.quitting { app.showProjects() }
    }

    func confirmClose() -> Bool {
        guard dirty else { return true }
        ui.window?.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = "Save changes to “" + current + "”?"
        alert.informativeText = "Unsaved edits will be lost if you discard them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func selectFile(_ file: String, line: Int = 1, column: Int = 1, length: Int = 0) {
        defer { ui.setFiles(files, selected: current) }
        guard files.contains(file), current == file || confirmClose() else { return }
        do { try reveal(file, line: line, column: column, length: length) } catch {
            app.failure(error.localizedDescription)
        }
    }

    func reveal(_ file: String, line: Int, column: Int = 1, length: Int = 0) throws {
        if current != file {
            let source = try info.read(file)
            current = file
            saved = source
            ui.setSource(source, selection: NSRange(location: 0, length: 0))
            ui.setFiles(files, selected: file)
            update()
        }
        let text = ui.editor.string as NSString
        var start = 0
        var row = 1
        while start < text.length && row < line {
            text.getLineStart(nil, end: &start, contentsEnd: nil, for: NSRange(location: start, length: 0))
            row += 1
        }
        let offset = min(start + max(0, column - 1), text.length)
        let range = NSRange(location: offset, length: min(length, text.length - offset))
        ui.editor.setSelectedRange(range)
        ui.editor.scrollRangeToVisible(range)
        ui.window?.makeFirstResponder(ui.editor)
    }

    func checkDisk() {
        guard !dirty, let text = try? info.read(current), !text.utf8.elementsEqual(saved.utf8) else { return }
        let cursor = min(ui.editor.selectedRange().location, text.utf16.count)
        saved = text
        ui.setSource(text, selection: NSRange(location: cursor, length: 0))
        outdated = true
        update()
        worker.send(["type": "files"])
        DeskHistory.capture(app: app, projectPath: info.manifestFile, reason: "External edit")
    }

    func store(_ text: String, file: String, expected: String, reason: String) throws {
        let bytes = Data(text.utf8)
        guard bytes.count <= 2 * 1024 * 1024, !bytes.contains(0) else {
            throw DeskError("Source must be UTF-8 text up to 2 MB.")
        }
        let url = try info.url(file)
        for other in app.documents.values
        where other !== self && other.info.project + "/" + other.current == url.path {
            if other.dirty || other.ui.editor.hasMarkedText() {
                throw DeskError(
                    "Another open manuscript has unsaved changes to this source. Save those edits first.")
            }
        }
        var failure: Error?
        var coordination: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordination) { target in
            do {
                guard try info.url(file).path == info.canonical(target),
                    try Data(contentsOf: target) == Data(expected.utf8)
                else {
                    throw DeskError(
                        "The file changed outside LaTeX Desk. Your edits were kept in the editor. Copy them before reloading the file."
                    )
                }
                try bytes.write(to: target, options: .atomic)
            } catch { failure = error }
        }
        if let failure { throw failure }
        if let coordination { throw coordination }
        DeskHistory.capture(app: app, projectPath: info.manifestFile, reason: reason, file: url.path, data: bytes)
        for other in app.documents.values
        where other !== self && other.info.project + "/" + other.current == url.path {
            other.checkDisk()
        }
        outdated = true
        worker.send(["type": "files"])
    }

    func save() -> Bool {
        do {
            if dirty {
                let text = ui.editor.string
                try store(text, file: current, expected: saved, reason: "Saved " + current)
                saved = text
                update()
            } else {
                checkDisk()
            }
            return true
        } catch {
            app.failure(error.localizedDescription)
            return false
        }
    }

    func saveAndBuild() {
        if save() { build() }
    }

    func build() {
        if building {
            pending = true
            return
        }
        building = true
        outdated = false
        buildResult = [:]
        update()
        worker.send(["type": "build"])
    }

    var state: String {
        if disconnected { return "offline" }
        if building { return "building" }
        if dirty { return "unsaved" }
        if outdated { return "outdated" }
        return buildResult["state"] as? String ?? "outdated"
    }

    func update() {
        ui.setDirty(dirty)
        let label =
            [
                "building": "Building…", "success": "PDF up to date", "failed": "Build failed",
                "offline": "Compiler offline", "unsaved": "Save & Build PDF",
            ][state] ?? "Build PDF"
        let detail = buildResult["message"] as? String ?? info.final
        ui.setStatus(label, detail: detail, busy: building, failed: state == "failed" || disconnected)
    }

    func receive(_ event: Payload) {
        guard !closed else { return }
        switch event["type"] as? String {
        case "built":
            building = false
            buildResult = event["result"] as? Payload ?? [:]
            if buildResult["state"] as? String == "success", !ui.showPDF(info.preview) {
                buildResult["state"] = "failed"
                buildResult["message"] = "The compiler finished, but the PDF could not be displayed."
            }
            if pending {
                pending = false
                build()
            } else {
                update()
            }
        case "files":
            if event["external"] as? Bool == true {
                outdated = true
                checkDisk()
                update()
            }
            if let paths = event["files"] as? [String] {
                files = paths.contains(current) ? paths : paths + [current]
                ui.setFiles(files, selected: current)
            }
        case "refresh": ui.showPDF(info.preview)
        case "warning":
            ui.setStatus("Refresh failed", detail: event["message"] as? String ?? "", busy: building, failed: true)
        case "request": respond(event)
        case "shareError":
            setSharing(false)
            app.failure(event["message"] as? String ?? "Could not start sharing.")
        case "disconnected":
            worker.close()
            disconnected = true
            building = false
            documentId = ""
            ui.mcpEnabled = false
            update()
            app.failure("The local compiler stopped. Save your work and reopen this manuscript.")
        default: break
        }
    }

    func showLog() {
        let alert = NSAlert()
        let errors = buildResult["errors"] as? [Payload] ?? []
        let first = errors.first
        alert.messageText = building ? "Building PDF…" : "Build log"
        alert.informativeText = first?["message"] as? String ?? buildResult["message"] as? String ?? info.master
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 320))
        scroll.hasVerticalScroller = true
        let log = NSTextView(frame: scroll.bounds)
        log.isEditable = false
        log.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        log.string =
            (try? String(contentsOfFile: info.session + "/build.log", encoding: .utf8)) ?? "No log available."
        scroll.documentView = log
        log.scrollToEndOfDocument(nil)
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Close")
        if let path = first?["file"] as? String, let line = first?["line"] as? Int,
            let file = files.first(where: { info.project + "/" + $0 == path })
        {
            alert.addButton(withTitle: "Go to line " + String(line))
            if alert.runModal() == .alertSecondButtonReturn { selectFile(file, line: line) }
        } else {
            alert.runModal()
        }
    }

    func forward() {
        let offset = ui.editor.selectedRange().location
        let prefix = (ui.editor.string as NSString).substring(to: offset).components(separatedBy: "\n")
        let args = [current, String(prefix.count), String((prefix.last?.utf16.count ?? 0) + 1)]
        app.call(["native-tool", info.manifestFile, "forward"] + args) { [weak self] result in
            guard let value = result as? Payload, let page = value["page"] as? Int,
                let x = value["x"] as? Double, let y = value["y"] as? Double
            else { return }
            self?.ui.goToPDF(page: page, x: x, y: y)
        }
    }

    func reverse(page: Int, x: Double, y: Double) {
        var args = ["native-tool", info.manifestFile, "reverse", String(page), String(x), String(y)]
        if let c = ui.reverseContext { args += [c.before, c.word, c.after] }
        app.call(args) { [weak self] result in
            guard let value = result as? Payload, let file = value["file"] as? String,
                let line = value["line"] as? Int
            else { return }
            self?.selectFile(
                file, line: line, column: value["column"] as? Int ?? 1, length: value["length"] as? Int ?? 0)
        }
    }
}
