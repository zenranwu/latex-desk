import Cocoa

struct ManuscriptWordCount {
    let values: [Int]
    let fileCount: Int
    let omitted: Int
    static let categories = [
        "Body text", "Titles and headings", "Captions and other float text",
        "Headings", "Figures and tables", "Inline formulas", "Displayed formulas",
    ]

    // Flatten only the static source graph already approved by the editor. Never
    // let TeXcount open filenames or load manuscript-supplied TeXcount directives.
    static func measure(_ info: Project, files: [String]) throws -> ManuscriptWordCount {
        let executable = "/Library/TeX/texbin/texcount"
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw DeskError("TeXcount is missing. Install it with MacTeX and try again.")
        }
        let allowed = Set(files.filter { $0.lowercased().hasSuffix(".tex") })
        guard allowed.contains(info.master) else { throw DeskError("Reopen this manuscript to update its source list.") }
        let pattern = try NSRegularExpression(
            pattern: #"\\[%\\]|%[^\r\n]*|\\(?:input|include|subfile)(?![a-zA-Z])\s*(?:\[[^\]]*\]\s*)?(?:\{([^{}]+)\}|([^\s{}%\\]+))"#)
        var used = Set<String>()
        var omitted = 0
        var source = ""
        var bytes = 0
        let root = (info.master as NSString).deletingLastPathComponent

        func append(_ path: String, depth: Int) throws {
            guard depth < 64, used.insert(path).inserted else { omitted += 1; return }
            let text = try info.read(path)
            bytes += text.utf8.count
            guard bytes <= 24 * 1024 * 1024 else { throw DeskError("The manuscript exceeds the 24 MB counting limit.") }
            let string = text as NSString
            var start = 0
            let matches = pattern.matches(in: text, range: NSRange(location: 0, length: string.length))
            for match in matches {
                let group = match.range(at: 1).location == NSNotFound ? match.range(at: 2) : match.range(at: 1)
                guard group.location != NSNotFound else { continue }
                source += string.substring(with: NSRange(location: start, length: match.range.location - start)) + "\n"
                start = NSMaxRange(match.range)
                var name = string.substring(with: group).trimmingCharacters(in: .whitespacesAndNewlines)
                if name.hasPrefix("\"") && name.hasSuffix("\"") { name = String(name.dropFirst().dropLast()) }
                guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("\\") else { omitted += 1; continue }
                if !name.lowercased().hasSuffix(".tex") { name += ".tex" }
                let directories = [root, (path as NSString).deletingLastPathComponent]
                let candidates = directories.map { directory in
                    ((directory as NSString).appendingPathComponent(name) as NSString).standardizingPath
                }
                guard let next = candidates.first(where: { allowed.contains($0) }) else { omitted += 1; continue }
                try append(next, depth: depth + 1)
            }
            source += string.substring(from: start) + "\n"
        }

        try append(info.master, depth: 0)
        source = source.replacingOccurrences(of: "%TC:", with: "% TC:", options: .caseInsensitive)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-utf8", "-quiet", "-noinc", "-nobib", "-template={1},{2},{3},{4},{5},{6},{7}", "-"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting
        let failure = DeskError("TeXcount could not finish. Check the source and your MacTeX installation.")
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw failure }
        do { try process.run() } catch { throw failure }
        let timeout = DispatchWorkItem {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timeout)
        defer { timeout.cancel() }
        do {
            try writer.write(contentsOf: Data(source.utf8))
            try writer.close()
        } catch {
            try? writer.close()
            if process.isRunning { process.terminate() }
            throw failure
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let values = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ",").compactMap { Int($0) }
        guard process.terminationStatus == 0, values.count == categories.count else { throw failure }
        return ManuscriptWordCount(values: values, fileCount: used.count, omitted: omitted)
    }
}

extension Manuscript {
    func showWordCount() {
        guard !closed, let window = ui.window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Word Count"
        alert.informativeText = info.master
        alert.addButton(withTitle: "Done")
        let panel = NSView(frame: NSRect(x: 0, y: 0, width: 342, height: 293))
        let status = NSTextField(wrappingLabelWithString: "Counting saved text with TeXcount…")
        status.frame = NSRect(x: 0, y: 0, width: 342, height: 56)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        panel.addSubview(status)
        var fields = [NSTextField]()
        for (index, name) in ManuscriptWordCount.categories.enumerated() {
            let label = NSTextField(labelWithString: name)
            let value = NSTextField(labelWithString: "—")
            let y = 266 - index * 29 - (index >= 3 ? 12 : 0)
            label.frame = NSRect(x: 0, y: y, width: 230, height: 22)
            value.frame = NSRect(x: 231, y: y, width: 111, height: 22)
            label.font = .systemFont(ofSize: index == 0 ? 16 : 13, weight: index == 0 ? .semibold : .regular)
            value.font = .monospacedDigitSystemFont(ofSize: index == 0 ? 16 : 13, weight: .medium)
            value.alignment = .right
            if index == 0 { value.textColor = NSColor(srgbRed: 0.09, green: 0.435, blue: 0.435, alpha: 1) }
            panel.addSubview(label)
            panel.addSubview(value)
            fields.append(value)
        }
        let divider = NSBox(frame: NSRect(x: 0, y: 198, width: 342, height: 1))
        divider.boxType = .separator
        panel.addSubview(divider)
        alert.accessoryView = panel
        alert.beginSheetModal(for: window)
        let project = info, sources = files
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try ManuscriptWordCount.measure(project, files: sources) }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.closed, self.ui.window?.attachedSheet === alert.window else { return }
                switch result {
                case .success(let count):
                    for (field, value) in zip(fields, count.values) {
                        field.stringValue = NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
                    }
                    let files = count.fileCount == 1 ? "1 source file" : "\(count.fileCount) source files"
                    status.stringValue = "TeXcount estimate · \(files)\nBody text excludes headings, captions and references."
                        + (count.omitted > 0 ? "\nSkipped \(count.omitted) repeated or unresolved inputs." : "")
                case .failure(let error):
                    status.textColor = .systemRed
                    status.stringValue = error.localizedDescription
                }
            }
        }
    }
}
