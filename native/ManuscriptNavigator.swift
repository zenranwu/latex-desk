import Cocoa

// All coordinates are UTF-16, as used by NSTextView. This index only sees
// files already admitted by the manuscript. TeX arguments never trigger I/O.
struct ManuscriptIndex {
    struct Hit {
        let file: String
        let line: Int
        let column: Int
        let length: Int
        let title: String
        let kind: String
        let depth: Int
        var highlight: NSRange?
    }

    let documents: [(String, String)]
    var headings: [Hit] = []
    var skipped = 0
    private static let commands = try! NSRegularExpression(
        pattern: #"\\(?:\\|%)|%[^\r\n]*|\\begin\{(verbatim\*?|lstlisting|minted|comment)\}[\s\S]*?\\end\{\1\}|\\(part|chapter|(?:sub){0,2}section|(?:sub)?paragraph|input|include|subfile)\b\*?"#)
    private static let levels = ["part", "chapter", "section", "subsection", "subsubsection", "paragraph", "subparagraph"]

    private struct Line {
        var number = 1
        var start = 0
        var end = 0
        var stop = 0
        mutating func advance(_ text: NSString, to position: Int) {
            while end <= position && end < text.length {
                if end > 0 { number += 1 }
                start = end
                text.getLineStart(nil, end: &end, contentsEnd: &stop, for: NSRange(location: start, length: 0))
            }
        }
    }

    // Skip optional short titles, preserve nested braces, and bound malformed input.
    private static func argument(_ text: NSString, at offset: Int) -> String? {
        let limit = min(text.length, offset + 4096)
        var i = offset, result = "", depth = 0, short = false
        while i < limit {
            let c = text.character(at: i)
            if c == 37 {
                while i < limit && ![10, 13].contains(text.character(at: i)) { i += 1 }
                continue
            }
            if c == 92 && i + 1 < limit {
                if depth > 0 && !short { result += text.substring(with: NSRange(location: i, length: 2)) }
                i += 2
                continue
            }
            if c == 91 && depth == 0 { short = true }
            else if c == 93 && short && depth == 0 { short = false }
            else if c == 123 { depth += 1 }
            else if c == 125 {
                depth -= 1
                if depth == 0 && !short { return result.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
                if depth < 0 { return nil }
            } else if depth == 0 && !short && ![32, 9, 10, 13].contains(c) { return nil }
            if !short && depth > 0 && !(depth == 1 && c == 123) {
                let chunk = text.rangeOfComposedCharacterSequence(at: i)
                result += text.substring(with: chunk)
                i = NSMaxRange(chunk)
            } else { i += 1 }
        }
        return nil
    }

    init(documents: [(String, String)], cancelled: @escaping () -> Bool = { false }) {
        self.documents = documents
        let sources = Dictionary(documents, uniquingKeysWith: { first, _ in first })
        var visited = Set<String>(), output = [Hit]()
        func visit(_ file: String, _ depth: Int = 0) {
            guard depth < 32, !cancelled(), file.lowercased().hasSuffix(".tex"), let value = sources[file],
                  visited.insert(file).inserted else { return }
            let text = value as NSString
            var cursor = Line()
            Self.commands.enumerateMatches(in: value, range: NSRange(location: 0, length: text.length)) { match, _, stop in
                if cancelled() || output.count >= 5000 { stop.pointee = true; return }
                guard let match, match.range(at: 2).location != NSNotFound,
                      let title = Self.argument(text, at: NSMaxRange(match.range)), !title.isEmpty else { return }
                let name = text.substring(with: match.range(at: 2))
                if let level = Self.levels.firstIndex(of: name) {
                    cursor.advance(text, to: match.range.location)
                    output.append(Hit(file: file, line: cursor.number, column: match.range.location - cursor.start + 1,
                                      length: match.range.length, title: title, kind: name.capitalized, depth: level))
                } else {
                    let child = title.lowercased().hasSuffix(".tex") ? title : title + ".tex"
                    let base = (documents.first?.0 as NSString?)?.deletingLastPathComponent ?? ""
                    for dir in [base, (file as NSString).deletingLastPathComponent] {
                        let path = (dir as NSString).appendingPathComponent(child)
                        if sources[path] != nil { visit(path, depth + 1); break }
                    }
                }
            }
        }
        for (file, _) in documents { visit(file) }
        headings = output
    }

    func results(search: Bool, query: String, cancelled: () -> Bool = { false }) -> [Hit] {
        if !search {
            return query.isEmpty ? headings : headings.filter {
                $0.title.localizedCaseInsensitiveContains(query) || $0.file.localizedCaseInsensitiveContains(query)
            }
        }
        guard !query.isEmpty, query.rangeOfCharacter(from: .newlines) == nil else { return [] }
        var output = [Hit]()
        for (file, value) in documents {
            let source = value as NSString
            var line = Line(), offset = 0
            while offset < source.length {
                if cancelled() { return [] }
                let hit = source.range(of: query, options: .caseInsensitive,
                                       range: NSRange(location: offset, length: source.length - offset))
                guard hit.location != NSNotFound, hit.length > 0 else { break }
                line.advance(source, to: hit.location)
                let start = max(line.start, hit.location - 40)
                let end = min(line.stop, hit.location + min(150, hit.length) + 100)
                let span = source.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: max(0, end - start)))
                let prefix = start > line.start ? "…" : ""
                let title = prefix + source.substring(with: span) + (end < line.stop ? "…" : "")
                let emphasis = NSRange(location: prefix.utf16.count + hit.location - span.location, length: min(hit.length, end - hit.location))
                output.append(Hit(file: file, line: line.number, column: hit.location - line.start + 1, length: hit.length,
                                  title: title, kind: "", depth: 0, highlight: emphasis))
                if output.count == 500 { return output }
                offset = NSMaxRange(hit)
            }
        }
        return output
    }
}

final class ManuscriptNavigator: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private weak var paper: Manuscript?
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 445),
                                styleMask: [.titled], backing: .buffered, defer: false)
    private let mode = NSSegmentedControl(labels: ["Outline", "Search"], trackingMode: .selectOne, target: nil, action: nil)
    private let field = NSSearchField()
    private let table = NSTableView()
    private let status = NSTextField(labelWithString: "")
    private let empty = NSTextField(labelWithString: "")
    private let jump = NSButton()
    private let queue = DispatchQueue(label: "local.latexdesk.navigation", qos: .userInitiated)
    private var scan: Operation?
    private var pending: Operation?
    private var index: ManuscriptIndex?
    private var hits = [ManuscriptIndex.Hit]()
    private var search: Bool { mode.selectedSegment == 1 }

    init(paper: Manuscript) {
        self.paper = paper
        super.init()
        panel.title = "Navigate Manuscript"
        panel.appearance = NSAppearance(named: .aqua)
        panel.isReleasedWhenClosed = false
        mode.target = self
        mode.action = #selector(changeMode)
        mode.setContentHuggingPriority(.required, for: .horizontal)
        mode.setAccessibilityLabel("Navigation mode")
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.setAccessibilityLabel("Search or filter this manuscript")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let controls = NSStackView(views: [mode, field])
        controls.spacing = 14

        let column = NSTableColumn(identifier: .init("result"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 46
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(choose)
        table.setAccessibilityLabel("Manuscript locations")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 8
        empty.textColor = .secondaryLabelColor
        empty.translatesAutoresizingMaskIntoConstraints = false
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(dismiss))
        cancel.keyEquivalent = "\u{1b}"
        jump.title = "Go to Source"
        jump.bezelStyle = .rounded
        jump.target = self
        jump.action = #selector(choose)
        jump.keyEquivalent = "\r"
        let footer = NSStackView(views: [status, NSView(), cancel, jump])
        let stack = NSStackView(views: [controls, scroll, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        let view = panel.contentView!
        view.addSubview(stack)
        view.addSubview(empty)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            controls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
    }

    func show(search: Bool) {
        guard let paper, let parent = paper.ui.window, parent.attachedSheet == nil else { return }
        mode.selectedSegment = search ? 1 : 0
        field.stringValue = ""
        index = nil
        changeMode()
        parent.beginSheet(panel)
        panel.makeFirstResponder(field)
        let current = paper.current, active = paper.ui.editor.string, info = paper.info
        let files = paper.files
        let job = Operation()
        scan = job
        queue.async { [weak self] in
            var documents = [(String, String)](), skipped = 0, budget = 24 * 1024 * 1024
            for file in files {
                if job.isCancelled { return }
                if let text = file == current ? active : try? info.read(file), text.utf8.count <= budget {
                    documents.append((file, text))
                    budget -= text.utf8.count
                } else { skipped += 1 }
            }
            var result = ManuscriptIndex(documents: documents, cancelled: { job.isCancelled })
            result.skipped = skipped
            let snapshot = result
            DispatchQueue.main.async { [weak self] in
                guard let self, self.scan === job else { return }
                self.index = snapshot
                self.update()
            }
        }
    }

    func close() {
        scan?.cancel()
        scan = nil
        pending?.cancel()
        pending = nil
        index = nil
        panel.sheetParent?.endSheet(panel)
    }

    @objc private func dismiss() { close() }

    @objc private func changeMode() {
        field.placeholderString = search ? "Search all .tex and .bib files" : "Filter headings or filenames"
        panel.makeFirstResponder(field)
        update()
    }

    func controlTextDidChange(_ obj: Notification) { update() }

    private func update() {
        pending?.cancel()
        hits = []
        table.reloadData()
        jump.isEnabled = false
        status.stringValue = ""
        empty.isHidden = false
        empty.stringValue = "Reading manuscript…"
        guard let index else { return }
        let query = field.stringValue, search = search
        if search && query.isEmpty {
            empty.stringValue = "Enter text to find it across this manuscript."
            status.stringValue = "\(index.documents.count) source files"
            return
        }
        empty.stringValue = "Searching…"
        let job = Operation()
        pending = job
        queue.asyncAfter(deadline: .now() + (search ? 0.10 : 0)) { [weak self] in
            guard !job.isCancelled else { return }
            let rows = index.results(search: search, query: query, cancelled: { job.isCancelled })
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pending === job, !job.isCancelled else { return }
                self.hits = rows
                self.table.reloadData()
                self.empty.isHidden = !rows.isEmpty
                self.empty.stringValue = !search && query.isEmpty ? "No section headings in this manuscript." : "No matches"
                let limit = search ? 500 : 5000
                let count = rows.count == limit ? "First \(limit)" : String(rows.count)
                let kind = search ? (rows.count == 1 ? "match" : "matches") : (rows.count == 1 ? "heading" : "headings")
                let extra = index.skipped == 0 ? "" : "   ·   \(index.skipped) files skipped"
                self.status.stringValue = count + " " + kind + extra
                if !rows.isEmpty { self.select(0) }
            }
        }
    }

    private func select(_ row: Int) {
        guard hits.indices.contains(row) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
        jump.isEnabled = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): select(table.selectedRow + 1)
        case #selector(NSResponder.moveUp(_:)): select(table.selectedRow - 1)
        case #selector(NSResponder.insertNewline(_:)): choose()
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }

    @objc private func choose() {
        guard let paper, hits.indices.contains(table.selectedRow) else { return }
        let hit = hits[table.selectedRow]
        close()
        paper.selectFile(hit.file, line: hit.line, column: hit.column, length: hit.length)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { hits.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        jump.isEnabled = hits.indices.contains(table.selectedRow)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = hits[row]
        let box = NSTableCellView()
        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 14, weight: item.depth < 3 && !search ? .semibold : .regular)
        if let highlight = item.highlight {
            let marked = NSMutableAttributedString(string: item.title)
            marked.addAttributes([.font: NSFont.systemFont(ofSize: 14, weight: .bold), .underlineStyle: 1], range: highlight)
            title.attributedStringValue = marked
        }
        let path = NSTextField(labelWithString: (item.kind.isEmpty ? "" : item.kind + "   ·   ") + item.file)
        path.font = .systemFont(ofSize: 11)
        path.textColor = .secondaryLabelColor
        let number = NSTextField(labelWithString: "Line \(item.line)")
        number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        number.textColor = .secondaryLabelColor
        number.alignment = .right
        number.setContentHuggingPriority(.required, for: .horizontal)
        number.setContentCompressionResistancePriority(.required, for: .horizontal)
        for label in [title, path, number] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingTail
            box.addSubview(label)
        }
        let indent = CGFloat(max(0, item.depth - 2) * 14 + 8)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: indent),
            title.trailingAnchor.constraint(equalTo: number.leadingAnchor, constant: -12),
            title.topAnchor.constraint(equalTo: box.topAnchor, constant: 5),
            path.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            path.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            path.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
            number.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),
            number.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])
        box.toolTip = item.title + "\n" + item.file
        return box
    }
}
