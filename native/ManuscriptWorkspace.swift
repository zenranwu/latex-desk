import Cocoa
import CryptoKit

/// One assistant turn, bound to a specific manuscript and physical project.
/// The model gets relative paths and bounded excerpts. Only text actually
/// returned by read() authorizes a replacement, never a search hit or file list.
final class ManuscriptWorkspace {
    private weak var owner: Manuscript?
    private let tree: SourceTree
    private struct Access {
        let revision: String
        var ranges = IndexSet()
    }
    // Read snapshots are an optimization only. They never authorize writes.
    // Publication, undo and resume all go through fresh, checked file reads.
    private final class Snapshot {
        let text: String
        let stamp: FileStamp
        let revision: String
        let lineCount: Int
        init(_ text: String, _ stamp: FileStamp, _ revision: String) {
            self.text = text
            self.stamp = stamp
            self.revision = revision
            // A trailing LF terminates the last line. Do not advertise
            // another, empty page after it or for a completely empty file.
            let unterminated = !text.isEmpty && text.utf8.last != 10
            lineCount = text.utf8.reduce(unterminated ? 1 : 0) { $1 == 10 ? $0 + 1 : $0 }
        }
    }
    private let snapshots = NSCache<NSString, Snapshot>()
    private var expected = [String: String]()
    #if DESK_WORKSPACE_PROBE
    private(set) var snapshotLoads = 0
    #endif
    private struct Change {
        let path: String
        let before: String
        let after: String
        var reversed: Change { Change(path: path, before: after, after: before) }
    }
    private var reads = [String: Access]()
    private var pendingReads = [String: Access]()
    private var changes = [String: Change]()
    var changedFiles: [String] { changes.keys.sorted() }
    var canRestore: Bool { !changes.isEmpty }

    init(paper: Manuscript) {
        owner = paper
        tree = SourceTree(root: paper.info.project)
        snapshots.totalCostLimit = 24 * 1024 * 1024
        snapshots.countLimit = 128
    }

    private func manuscript() throws -> Manuscript {
        guard Thread.isMainThread, let paper = owner, !paper.closed else {
            throw DeskError("The manuscript is no longer available.")
        }
        return paper
    }

    func list() throws -> [String] {
        let paper = try manuscript()
        return try tree.paths(first: [paper.info.master, paper.current])
    }

    private func checkEditors(_ path: String, _ result: String, paper: Manuscript) throws {
        let target = tree.root + "/" + path
        for open in paper.app.documents.values where !open.closed && open.info.project + "/" + open.current == target {
            guard !open.ui.editor.hasMarkedText(), !open.dirty, open.saved.utf8.elementsEqual(result.utf8) else {
                throw DeskError("Save or reload the open copy of this source before continuing.")
            }
        }
    }

    private func checked(_ path: String, paper: Manuscript) throws -> String {
        let (text, _) = try tree.source(path)
        try checkEditors(path, text, paper: paper)
        return text
    }

    private func snapshot(_ path: String) throws -> Snapshot {
        let paper = try manuscript()
        if let cached = snapshots.object(forKey: path as NSString), try tree.stamp(path) == cached.stamp {
            try checkEditors(path, cached.text, paper: paper)
            return cached
        }
        let (text, stamp) = try tree.source(path)
        try checkEditors(path, text, paper: paper)
        let page = Snapshot(text, stamp, revision(text))
        snapshots.setObject(page, forKey: path as NSString, cost: text.utf8.count)
        #if DESK_WORKSPACE_PROBE
        snapshotLoads += 1
        #endif
        return page
    }

    func releaseSnapshots() { snapshots.removeAllObjects() }

    func validateResume() throws {
        let paper = try manuscript()
        try ready(paper)
        for (path, token) in expected {
            let text = try checked(path, paper: paper)
            guard revision(text) == token, changes[path]?.after.utf8.elementsEqual(text.utf8) != false else {
                throw DeskError("A source changed while this task was paused. Start a new request to use the latest text.")
            }
        }
    }

    private func revision(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func read(_ path: String, startLine: Int = 1, maxLines: Int = 160, startColumn: Int = 1,
              deferAccess: Bool = false) throws -> Payload {
        let page = try snapshot(path)
        let text = page.text
        guard startLine > 0, maxLines > 0, startColumn > 0 else {
            throw DeskError("Line numbers, columns and line counts start at 1.")
        }
        let ns = text as NSString
        let lineCount = page.lineCount
        // Chat reads are deferred until the model sees actual text. A guessed
        // continuation outside the source only observes its bounds, never an
        // excerpt or an edit grant. Direct workspace reads remain strict.
        func boundary(_ message: String) throws -> Payload {
            guard deferAccess else { throw DeskError(message) }
            expected[path] = page.revision
            var result: Payload = ["path": path, "revision": page.revision, "lineCount": lineCount,
                                   "startLine": startLine, "startColumn": startColumn]
            if startLine < lineCount {
                result["endOfLine"] = true
                result["nextLine"] = startLine + 1
            } else {
                result["endOfFile"] = true
            }
            return result
        }
        guard startLine <= lineCount else { return try boundary("Start line is past the end of this file.") }
        // Locate LF boundaries without allocating an array for every line.
        var start = 0
        if startLine > 1 {
            var line = 1
            for (offset, unit) in text.utf16.enumerated() where unit == 10 {
                line += 1
                if line == startLine { start = offset + 1; break }
            }
        }
        var end = start, last = startLine
        let limit = min(lineCount, startLine + min(maxLines, 240) - 1)
        var nextColumn: Int?
        for number in startLine...limit {
            let newline = ns.range(of: "\n", options: .literal, range: NSRange(location: end, length: ns.length - end))
            let next = newline.location == NSNotFound ? ns.length : NSMaxRange(newline)
            if number == startLine {
                guard startColumn - 1 < next - start else {
                    return try boundary("Column outside the requested line.")
                }
                start += startColumn - 1
                guard ns.rangeOfComposedCharacterSequence(at: start).location == start else {
                    throw DeskError("Choose a complete character boundary.")
                }
            }
            if next - start > 12_000 {
                if end > start { break }
                let stop = ns.rangeOfComposedCharacterSequence(at: start + 12_000).location
                guard stop > start else { throw DeskError("This source line is too long to return safely.") }
                nextColumn = stop - end + 1
                end = stop
                break
            }
            end = next
            last = number
        }
        let span = NSRange(location: start, length: end - start)
        let token = page.revision
        expected[path] = token
        var record = (deferAccess ? pendingReads[path] : reads[path]) ?? Access(revision: token)
        if record.revision != token { record = Access(revision: token) }
        record.ranges.insert(integersIn: start..<end)
        if deferAccess { pendingReads[path] = record } else { reads[path] = record }
        var result: Payload = ["path": path, "text": ns.substring(with: span), "revision": token,
                               "startLine": startLine, "startColumn": startColumn,
                               "offset": start, "endLine": last, "lineCount": lineCount]
        if let nextColumn {
            result["nextLine"] = last
            result["nextColumn"] = nextColumn
        } else if last < lineCount { result["nextLine"] = last + 1 }
        return result
    }

    // A failed batch or a page evicted before its first request must not
    // authorize an edit. Promote only the exact ranges included in the input.
    func grantVisibleReads(_ excerpts: [Payload]) {
        defer { pendingReads.removeAll() }
        for page in excerpts {
            guard let path = page["path"] as? String, let pending = pendingReads[path],
                  let token = page["revision"] as? String, token == pending.revision,
                  let offset = page["offset"] as? Int, let text = page["text"] as? String else { continue }
            let range = offset..<(offset + text.utf16.count)
            guard pending.ranges.contains(integersIn: range) else { continue }
            var access = reads[path] ?? Access(revision: token)
            if access.revision != token { access = Access(revision: token) }
            access.ranges.insert(integersIn: range)
            reads[path] = access
        }
    }

    func previouslyRead(_ page: Payload) -> Bool {
        guard let path = page["path"] as? String, let previous = reads[path],
              previous.revision == page["revision"] as? String, let offset = page["offset"] as? Int,
              let text = page["text"] as? String else { return false }
        return previous.ranges.contains(integersIn: offset..<(offset + text.utf16.count))
    }

    func search(_ query: String, path: String? = nil) throws -> [Payload] {
        guard !query.isEmpty, query.utf8.count <= 512, !query.contains("\n") else {
            throw DeskError("Search for a short literal phrase on one line.")
        }
        let paper = try manuscript()
        let paths = try path.map { [$0] } ?? list().filter(SourceTree.isText)
        var hits = [Payload](), bytes = 0
        for name in paths.prefix(160) {
            let text: String
            do { text = try checked(name, paper: paper) }
            catch { if path != nil { throw error }; continue }
            bytes += text.utf8.count
            let source = text as NSString
            var start = 0, line = 1
            while start < source.length {
                let match = source.range(of: query, options: [.literal, .caseInsensitive],
                                         range: NSRange(location: start, length: source.length - start))
                if match.location == NSNotFound { break }
                line += source.substring(with: NSRange(location: start, length: match.location - start))
                    .utf8.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
                let full = source.lineRange(for: match)
                let lo = max(full.location, match.location - 100)
                let hi = min(NSMaxRange(full), NSMaxRange(match) + 140)
                let snippet = source.substring(with: NSRange(location: lo, length: hi - lo))
                if expected[name] == nil { expected[name] = revision(text) }
                hits.append(["path": name, "line": line, "text": snippet])
                if hits.count == 24 { return hits }
                start = NSMaxRange(full)
                line += 1
            }
            if bytes >= 12 * 1024 * 1024 { break }
        }
        return hits
    }

    private func ready(_ paper: Manuscript) throws {
        guard !paper.building, !paper.pending, !paper.dirty, !paper.ui.editor.hasMarkedText(),
              paper.history?.isPresented != true else {
            throw DeskError("Finish the build or save the editor before changing the project.")
        }
    }

    private func plan(_ edits: [Payload]) throws -> (files: [Change], preview: String) {
        let paper = try manuscript()
        try ready(paper)
        guard (1...40).contains(edits.count) else { throw DeskError("Supply between 1 and 40 replacements.") }
        var grouped = [String: [Payload]](), total = 0
        for edit in edits {
            guard let path = edit["path"] as? String, SourceTree.editable(path), reads[path] != nil,
                  let old = edit["oldText"] as? String, !old.isEmpty, let new = edit["newText"] as? String,
                  !old.utf8.elementsEqual(new.utf8) else {
                throw DeskError("Read the .tex or .bib passage first and supply exact oldText and newText.")
            }
            total += old.utf8.count + new.utf8.count
            guard total <= 96 * 1024 else { throw DeskError("Review a smaller set of replacements at a time.") }
            grouped[path, default: []].append(edit)
        }
        guard Set(changes.keys).union(grouped.keys).count <= 12 else {
            throw DeskError("Limit one editing turn to 12 source files.")
        }
        var files = [Change](), preview = [String]()
        for path in grouped.keys.sorted() {
            let text = try checked(path, paper: paper)
            guard let access = reads[path], access.revision == revision(text),
                  changes[path]?.after.utf8.elementsEqual(text.utf8) != false else {
                throw DeskError("The source changed since it was read. Review the latest version first.")
            }
            let source = text as NSString
            var patches = [(range: NSRange, old: String, new: String)]()
            for edit in grouped[path]! {
                if let requested = edit["revision"], requested as? String != access.revision {
                    throw DeskError("The requested revision is stale. Read the file again.")
                }
                let old = edit["oldText"] as! String, new = edit["newText"] as! String
                let match = source.range(of: old, options: .literal)
                guard match.location != NSNotFound, source.range(of: old, options: [.literal, .backwards]) == match,
                      Range(match, in: text) != nil,
                      access.ranges.contains(integersIn: match.location..<NSMaxRange(match)) else {
                    throw DeskError("Read the complete passage and include enough context for one exact match.")
                }
                guard !patches.contains(where: { NSIntersectionRange($0.range, match).length > 0 }) else {
                    throw DeskError("Replacements overlap. Combine them into one change.")
                }
                patches.append((match, old, new))
            }
            patches.sort { $0.range.location < $1.range.location }
            let result = NSMutableString(string: text)
            for patch in patches.reversed() { result.replaceCharacters(in: patch.range, with: patch.new) }
            let after = result as String
            guard !after.utf8.elementsEqual(text.utf8), !after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  SourceTree.acceptable(after) else { throw DeskError("Invalid, empty or unchanged source.") }
            try SourceTree.review(before: text, after: after)
            files.append(Change(path: path, before: text, after: after))
            preview.append("── \(path) ──")
            var line = 1, from = 0
            for patch in patches {
                let span = NSRange(location: from, length: patch.range.location - from)
                line += source.substring(with: span).utf8.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
                from = patch.range.location
                preview.append("@@ Line \(line) @@")
                for (mark, value) in [("- ", patch.old), ("+ ", patch.new)] {
                    preview.append(mark + value.replacingOccurrences(of: "\n", with: "\n" + mark))
                }
            }
        }
        return (files, preview.joined(separator: "\n"))
    }

    func preview(_ edits: [Payload]) throws -> String { try plan(edits).preview }

    @discardableResult
    func apply(_ edits: [Payload]) throws -> [String] {
        let batch = try plan(edits).files
        try commit(batch, restoring: false)
        for change in batch {
            let original = changes[change.path]?.before ?? change.before
            changes[change.path] = original.utf8.elementsEqual(change.after.utf8) ? nil
                : Change(path: change.path, before: original, after: change.after)
            reads[change.path] = nil
            pendingReads[change.path] = nil
            expected[change.path] = revision(change.after)
            snapshots.removeObject(forKey: change.path as NSString)
        }
        return batch.map(\.path)
    }

    @discardableResult
    func restore() throws -> [String] {
        let batch = changedFiles.compactMap { changes[$0]?.reversed }
        guard !batch.isEmpty else { throw DeskError("No edits remain to restore.") }
        try commit(batch, restoring: true)
        changes.removeAll()
        reads.removeAll()
        pendingReads.removeAll()
        expected.removeAll()
        releaseSnapshots()
        return batch.map(\.path)
    }

    #if DESK_WORKSPACE_PROBE
    var beforeSwap: ((Int) throws -> Void)?
    #endif

    private func commit(_ batch: [Change], restoring: Bool) throws {
        let paper = try manuscript()
        try ready(paper)
        let urls = batch.map { URL(fileURLWithPath: tree.root + "/" + $0.path) }
        var issue: NSError?, failure: Error?
        let coordinator = NSFileCoordinator()
        coordinator.prepare(forReadingItemsAt: [], options: [], writingItemsAt: urls, options: [], error: &issue) { finish in
            defer { finish() }
            do {
                try ready(paper)
                let staged = try batch.map { change -> StagedSource in
                    let source = try checked(change.path, paper: paper)
                    guard source.utf8.elementsEqual(change.before.utf8) else {
                        throw DeskError("A source changed outside the assistant. No changes applied.")
                    }
                    return try StagedSource(tree, path: change.path, before: change.before, after: change.after)
                }
                do {
                    for (index, file) in staged.enumerated() {
                        #if DESK_WORKSPACE_PROBE
                        try beforeSwap?(index)
                        #endif
                        try file.publish()
                    }
                    for file in staged { try file.verify() }
                } catch {
                    var incomplete = false
                    for file in staged.reversed() where !file.rollback() { incomplete = true }
                    if incomplete {
                        throw DeskError("Another program changed a file during rollback. Review the project and the hidden .desk-backup files before continuing.")
                    }
                    throw error
                }
                for file in staged { file.finish() }
            } catch { failure = error }
        }
        if let failure { throw failure }
        if issue != nil { throw DeskError("Could not coordinate access to these source files.") }
        let reason = restoring ? "Restore AI edits" : "AI project edit"
        let affected = Dictionary(uniqueKeysWithValues: batch.map { (tree.root + "/" + $0.path, $0) })
        for open in paper.app.documents.values where !open.closed {
            let base = open.info.project + "/"
            guard open === paper || open.info.project == tree.root ||
                open.files.contains(where: { affected[base + $0] != nil }) else { continue }
            if let change = affected[base + open.current] {
                let editor = open.ui.editor
                let offset = min(editor.selectedRange().location, change.after.utf16.count)
                editor.breakUndoCoalescing()
                editor.insertText(change.after, replacementRange: NSRange(location: 0, length: change.before.utf16.count))
                editor.undoManager?.setActionName(reason)
                editor.breakUndoCoalescing()
                editor.setSelectedRange(NSRange(location: offset, length: 0))
                open.saved = change.after
            }
            open.outdated = true
            open.buildResult = [:]
            open.update()
            open.worker.send(["type": "files"])
            // A single source can be pinned to exact bytes even when the
            // history worker is queued. Record a multi-file swap as one group.
            if batch.count == 1, let change = batch.first, open.info.project == tree.root {
                let target = tree.root + "/" + change.path
                DeskHistory.capture(app: open.app, projectPath: open.info.manifestFile, reason: "Before " + reason,
                                    file: target, data: Data(change.before.utf8))
                DeskHistory.capture(app: open.app, projectPath: open.info.manifestFile, reason: reason,
                                    file: target, data: Data(change.after.utf8))
            } else {
                DeskHistory.capture(app: open.app, projectPath: open.info.manifestFile, reason: reason)
            }
        }
    }
}

/// Resolve every component through a checked directory descriptor. Do not
/// follow a Finder alias, link, mount point, hidden ancestor or device node.
private struct SourceTree {
    static let denied = DeskError("Choose an accessible project source using its exact relative path.")
    static let maxBytes = 2 * 1024 * 1024
    static let textTypes: Set<String> = ["tex", "bib", "ltx", "md", "txt", "sty", "cls", "bst", "bbx",
                                         "cbx", "lbx", "tikz", "pgf", "csv", "tsv"]
    static let images: Set<String> = ["png", "jpg", "jpeg", "pdf", "eps", "svg", "tif", "tiff", "webp"]
    static let excluded: Set<String> = [
        "output", "build", "dist", "out", "aux", "tmp", "temp", "cache", "node_modules", "__macosx",
        "__pycache__", "vendor", "target", "venv", "logs", "scripts", "config", "settings", "env"
    ]
    static let restricted = try! NSRegularExpression(pattern:
        #"(?i)(?:^|[._ -])(?:api[-_ ]?keys?|keys?|private|private[-_ ]?keys?|secrets?|credentials?|pass(?:word|wd|phrase)s?|(?:access[-_ ]?)?tokens?|auth|oauth|cookies?|login|id_rsa|id_ed25519|settings|config(?:uration)?|keychain|env|agents|claude|gemini)(?:[._ -]|$)"#)
    static let secret = try! NSRegularExpression(pattern:
        #"(?i)-----BEGIN [A-Z ]*PRIVATE KEY-----|\b(?:sk-[a-z0-9_-]{20,}|gh[pousr]_[a-z0-9]{24,}|(?:AKIA|ASIA)[A-Z0-9]{16}|bearer\s+\S{12,})|(?:api[_ -]?key|password|passwd|access[_ -]?token|client[_ -]?secret)\s*["']?\s*[:=]\s*\S+"#)

    static func isText(_ path: String) -> Bool { textTypes.contains((path as NSString).pathExtension.lowercased()) }
    static func editable(_ path: String) -> Bool {
        path.utf8.count <= 768 && ["tex", "bib"].contains((path as NSString).pathExtension.lowercased())
    }
    static func acceptable(_ text: String) -> Bool {
        text.utf8.count <= maxBytes && !text.utf8.contains(0)
            && secret.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) == nil
    }

    // Defense in depth for automatic edits. These checks supplement, and
    // cannot substitute for, the compiler's isolated no-shell-escape mode.
    private static let directives = try! NSRegularExpression(
        pattern: #"(?im)^[ \t]*%[ \t]*![ \t]*(?:tex|latex|bibtex)[^\r\n]*"#)
    private static let commands = try! NSRegularExpression(
        pattern: #"(?i)(?:\\(?:directlua|latelua|luaexec|luadirect|openin|openout|newread|newwrite|readline|read|write\s*18|write|immediate|shellescape|delayedShellEscape|special|pdfobj|pdffiledump|pdffilesize|pdfximage|catcode|csname|scantokens|inputminted|verbatiminput|lstinputlisting|sys_shell_[a-z_:]+)(?![a-z@])|\^\^)[^\r\n]*"#)
    private static let inputs = try! NSRegularExpression(
        pattern: #"(?i)\\(?:input|include|includegraphics|subfile|bibliography|addbibresource|inputiffileexists|import|subimport|usepackage|documentclass)(?![a-z@])\*?\s*(?:\[[^\]]*\]\s*)?(?:\{([^{}]*)\}|([^\s%{}]+))"#)

    static func review(before: String, after: String) throws {
        func findings(_ source: String) -> [String] {
            let text = source as NSString
            let range = NSRange(location: 0, length: text.length)
            var flags = [String]()
            for expression in [directives, commands] {
                flags += expression.matches(in: source, range: range).map { text.substring(with: $0.range) }
            }
            for match in inputs.matches(in: source, range: range) {
                let argument = match.range(at: 1).location == NSNotFound ? match.range(at: 2) : match.range(at: 1)
                let names = text.substring(with: argument).components(separatedBy: ",")
                for name in names {
                    let value = name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
                    if value.hasPrefix("/") || value.hasPrefix("~") || value.hasPrefix("|") ||
                        value.hasPrefix("\\") || value.contains(":") || value.split(separator: "/").contains("..") {
                        flags.append(text.substring(with: match.range))
                        break
                    }
                }
            }
            return flags
        }
        guard findings(before) == findings(after) else {
            throw DeskError("Project edits cannot change build directives, file operations, executable commands or external references.")
        }
    }
    static func allowed(_ part: String) -> Bool {
        !part.isEmpty && part.utf8.count <= 255 && !part.hasPrefix(".") && !part.contains("\\") && !part.contains(":")
            && part.rangeOfCharacter(from: .controlCharacters) == nil && !excluded.contains(part.lowercased())
            && !["app", "bundle", "framework", "keychain"].contains((part as NSString).pathExtension.lowercased())
            && restricted.firstMatch(in: part, range: NSRange(location: 0, length: part.utf16.count)) == nil
    }

    let root: String
    private let rootID: FileID?
    private static let flags = O_DIRECTORY | O_RDONLY | O_NONBLOCK | O_CLOEXEC
    init(root: String) {
        self.root = root
        var st = stat()
        let fd = root.hasPrefix("/") && root != "/" ? Darwin.open(root, Self.flags | O_NOFOLLOW_ANY) : -1
        defer { if fd >= 0 { Darwin.close(fd) } }
        rootID = fd >= 0 && fstat(fd, &st) == 0 ? FileID(st) : nil
    }

    private func directory(_ components: [String]) throws -> Int32 {
        guard let rootID else { throw Self.denied }
        var fd = Darwin.open(root, Self.flags | O_NOFOLLOW_ANY)
        var info = stat()
        guard fd >= 0 else { throw Self.denied }
        do {
            guard fstat(fd, &info) == 0, FileID(info) == rootID else { throw Self.denied }
            for name in components {
                let child = openat(fd, name, Self.flags | O_NOFOLLOW)
                guard child >= 0 else { throw Self.denied }
                Darwin.close(fd)
                fd = child
                guard fstat(fd, &info) == 0, info.st_dev == rootID.device,
                      info.st_flags & UInt32(UF_HIDDEN) == 0 else { throw Self.denied }
            }
            return fd
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    func parent(_ path: String) throws -> (fd: Int32, name: String) {
        guard path.utf8.count <= 768, Self.isText(path) else { throw Self.denied }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= 16, let leaf = parts.last, parts.allSatisfy(Self.allowed) else { throw Self.denied }
        return (try directory(Array(parts.dropLast())), leaf)
    }

    func stamp(_ path: String) throws -> FileStamp {
        let (fd, name) = try parent(path)
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_flags & UInt32(UF_HIDDEN) == 0 else { throw Self.denied }
        return FileStamp(info)
    }

    func source(_ path: String) throws -> (String, FileStamp) {
        let (fd, name) = try parent(path)
        defer { Darwin.close(fd) }
        let (bytes, info) = try Self.load(fd, name, exactPath: root + "/" + path)
        guard let text = String(data: bytes, encoding: .utf8), Self.acceptable(text) else { throw Self.denied }
        return (text, FileStamp(info))
    }

    static func load(_ dir: Int32, _ name: String, exactPath: String? = nil) throws -> (Data, stat) {
        var folder = stat(), entry = stat(), file = stat()
        guard fstat(dir, &folder) == 0, fstatat(dir, name, &entry, AT_SYMLINK_NOFOLLOW) == 0,
              entry.st_mode & S_IFMT == S_IFREG, entry.st_nlink == 1, entry.st_dev == folder.st_dev,
              entry.st_flags & UInt32(UF_HIDDEN) == 0, entry.st_size <= maxBytes else { throw denied }
        let fd = openat(dir, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw denied }
        defer { Darwin.close(fd) }
        guard fstat(fd, &file) == 0, FileID(file) == FileID(entry), file.st_size == entry.st_size,
              file.st_nlink == 1 else { throw denied }
        if let exactPath {
            // Case-insensitive APFS permits several spellings of the same
            // source. A second spelling must never bypass a dirty editor.
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(fd, F_GETPATH, &path) == 0, String(validatingUTF8: path) == exactPath else { throw denied }
        }
        var bytes = Data(count: Int(file.st_size))
        try bytes.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.read(fd, buffer.baseAddress! + offset, buffer.count - offset)
                guard count > 0 else { throw denied }
                offset += count
            }
        }
        var after = stat()
        guard fstat(fd, &after) == 0, after.st_size == file.st_size, after.st_nlink == 1,
              after.st_mtimespec.tv_sec == file.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == file.st_mtimespec.tv_nsec else { throw denied }
        return (bytes, file)
    }

    func paths(first: [String]) throws -> [String] {
        var paths = [String](), inspected = 0
        let root = try directory([])
        func scan(_ fd: Int32, _ prefix: String, _ depth: Int) {
            guard let stream = fdopendir(fd) else { Darwin.close(fd); return }
            defer { closedir(stream) }
            while inspected < 10000, paths.count < 2000, let entry = readdir(stream) {
                inspected += 1
                let length = Int(entry.pointee.d_namlen) + 1
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: length) { String(validatingUTF8: $0) }
                }
                guard let name, Self.allowed(name) else { continue }
                let path = prefix + name
                var st = stat()
                guard path.utf8.count <= 768, fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0,
                      st.st_dev == rootID?.device, st.st_flags & UInt32(UF_HIDDEN) == 0 else { continue }
                if st.st_mode & S_IFMT == S_IFDIR, depth < 16 {
                    let child = openat(fd, name, Self.flags | O_NOFOLLOW)
                    if child >= 0 { scan(child, path + "/", depth + 1) }
                } else if st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1,
                          (Self.isText(path) && st.st_size <= Self.maxBytes) ||
                          Self.images.contains((path as NSString).pathExtension.lowercased()) {
                    paths.append(path)
                }
            }
        }
        scan(root, "", 1)
        paths.sort {
            let a = first.firstIndex(of: $0) ?? (Self.isText($0) ? 2 : 3)
            let b = first.firstIndex(of: $1) ?? (Self.isText($1) ? 2 : 3)
            return a == b ? $0.localizedStandardCompare($1) == .orderedAscending : a < b
        }
        var bytes = 0
        return Array(paths.prefix(512).prefix { bytes += $0.utf8.count + 3; return bytes <= 32 * 1024 })
    }
}

private struct FileStamp: Equatable {
    let id: FileID
    let size: off_t
    let modified, changed, modifiedNanos, changedNanos: Int

    init(_ info: stat) {
        id = FileID(info)
        size = info.st_size
        modified = info.st_mtimespec.tv_sec
        modifiedNanos = info.st_mtimespec.tv_nsec
        changed = info.st_ctimespec.tv_sec
        changedNanos = info.st_ctimespec.tv_nsec
    }
}

private struct FileID: Equatable {
    let device: dev_t
    let inode: ino_t
    init(_ st: stat) { device = st.st_dev; inode = st.st_ino }
}

/// Stage all data before the first replacement. A same-directory atomic swap
/// keeps the exact previous inode available until the whole group is verified.
private final class StagedSource {
    private let tree: SourceTree
    private let path, name: String
    private let dir: Int32
    private let backup = ".desk-backup-" + UUID().uuidString
    private let before, after: Data
    private let original, replacement: FileID
    private var swapped = false

    init(_ tree: SourceTree, path: String, before: String, after: String) throws {
        self.tree = tree
        self.path = path
        self.before = Data(before.utf8)
        self.after = Data(after.utf8)
        let (dir, name) = try tree.parent(path)
        let backup = self.backup
        self.dir = dir
        self.name = name
        var keep = false
        defer { if !keep { Darwin.close(dir) } }
        let (contents, current) = try SourceTree.load(dir, name)
        guard contents == self.before, current.st_mode & 0o222 != 0,
              faccessat(dir, name, W_OK, AT_EACCESS) == 0 else { throw SourceTree.denied }
        original = FileID(current)
        let fd = openat(dir, backup, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw DeskError("Cannot prepare this project for writing.") }
        defer {
            Darwin.close(fd)
            if !keep { unlinkat(dir, backup, 0) }
        }
        var st = stat()
        guard fstat(fd, &st) == 0 else { throw SourceTree.denied }
        try self.after.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                guard n > 0 else { throw DeskError("Could not stage all source files. Check available space.") }
                offset += n
            }
        }
        guard fchmod(fd, current.st_mode & 0o777) == 0, fsync(fd) == 0 else { throw SourceTree.denied }
        replacement = FileID(st)
        keep = true
    }

    private func matches(_ name: String, _ id: FileID, _ data: Data) -> Bool {
        guard let (bytes, st) = try? SourceTree.load(dir, name) else { return false }
        return FileID(st) == id && data == bytes
    }
    private func attached() throws -> Bool {
        let fresh = try tree.parent(path).fd
        defer { Darwin.close(fresh) }
        var a = stat(), b = stat()
        return fstat(fresh, &a) == 0 && fstat(dir, &b) == 0 && FileID(a) == FileID(b)
    }
    private func swap() -> Bool {
        renameatx_np(dir, backup, dir, name, UInt32(RENAME_SWAP)) == 0
    }
    func publish() throws {
        guard try attached(), matches(name, original, before), matches(backup, replacement, after),
              swap() else { throw DeskError("Source changed or could not be replaced. Check access and read again.") }
        swapped = true
    }
    func verify() throws {
        guard try attached(), matches(name, replacement, after), matches(backup, original, before)
        else { throw DeskError("A source changed during the edit.") }
    }
    func rollback() -> Bool {
        guard swapped else { return true }
        guard matches(name, replacement, after), matches(backup, original, before), swap() else { return false }
        swapped = false
        return true
    }
    func finish() {
        if swapped && matches(backup, original, before) { unlinkat(dir, backup, 0) }
    }
    deinit {
        if !swapped && matches(backup, replacement, after) { unlinkat(dir, backup, 0) }
        Darwin.close(dir)
    }
}
