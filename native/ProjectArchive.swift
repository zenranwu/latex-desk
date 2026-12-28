import Foundation
import Darwin

/// Stage the complete selection before publishing any project. Each invocation
/// has an independent, owner-only scratch directory on the destination volume.
enum ProjectArchive {
    struct ImportError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static let fileLimit = 256 * 1024 * 1024
    private static let invalid = ImportError("This ZIP is damaged, encrypted, or uses an unsupported format.")
    private static let unsafe = ImportError("The ZIP contains an unsafe path, link or special file.")
    private static let duplicate = ImportError("The ZIP contains duplicate or conflicting paths.")
    private static let tooLarge = ImportError(
        "This import exceeds the limit of 256 MB per file, 1 GB expanded, 20,000 entries or 200 projects.")

    private struct Budget {
        var entries = 20_000
        var remaining = 1024 * 1024 * 1024
        var folders = 20_000
    }

    private struct Contents {
        let folder: URL
        var files = [String]()
        var hasSource: Bool {
            files.contains { path in
                path.lowercased().hasSuffix(".tex") && !path.split(separator: "/").contains { part in
                    part.hasPrefix(".") || ["build", "dist", "output", "node_modules"].contains(part)
                }
            }
        }

        var root: URL {
            // Remove a redundant wrapper directory, but keep any sibling
            // source, configuration and resource directories together.
            guard let first = files.first?.split(separator: "/").first,
                  files.allSatisfy({ $0.hasPrefix(first + "/") }) else { return folder }
            return folder.appendingPathComponent(String(first), isDirectory: true)
        }
    }

    static func importZIP(_ url: URL, into destination: URL) throws -> [URL] {
        guard url.isFileURL, destination.isFileURL else { throw ImportError("Choose a downloaded ZIP and a local folder.") }
        let target = destination.standardizedFileURL.resolvingSymlinksInPath()
        let scratch = target.appendingPathComponent(".latex-desk-import-" + UUID().uuidString, isDirectory: true)
        guard mkdir(scratch.path, 0o700) == 0 else { throw ImportError("Choose a writable folder for these projects.") }
        defer { try? FileManager.default.removeItem(at: scratch) }

        // libarchive uses the C locale when decoding paths. Change only the
        // worker thread's locale, including when launched by an English CLI.
        guard let utf8 = newlocale(LC_CTYPE_MASK, "en_US.UTF-8", nil) else { throw invalid }
        let original = uselocale(utf8)
        defer { uselocale(original); freelocale(utf8) }

        var budget = Budget()
        let outer = try unpack(url, in: scratch, budget: &budget)
        var projects = [(folder: URL, title: String)]()
        if outer.hasSource {
            projects.append((outer.root, title(url)))
        } else {
            // An Overleaf bulk export contains one ZIP per project. A ZIP
            // embedded in a normal manuscript is just another attachment.
            guard !outer.files.isEmpty, outer.files.allSatisfy({ $0.lowercased().hasSuffix(".zip") }) else {
                throw ImportError("No LaTeX source found. Choose a source ZIP or a collection of project ZIPs.")
            }
            guard outer.files.count <= 200 else { throw tooLarge }
            for item in outer.files {
                let inner = outer.folder.appendingPathComponent(item)
                let contents = try unpack(inner, in: scratch, budget: &budget)
                guard contents.hasSource else { throw ImportError("No .tex source in “\(inner.lastPathComponent)”.") }
                projects.append((contents.root, title(inner)))
            }
        }

        var published = [(from: URL, to: URL, inode: ino_t)]()
        do {
            for project in projects {
                var st = stat()
                guard lstat(project.folder.path, &st) == 0 else { throw invalid }
                let output = try publish(project.folder, title: project.title, destination: target)
                published.append((project.folder, output, st.st_ino))
            }
        } catch {
            // Only roll back our own directories, without replacing anything
            // that appeared at either path during publication.
            for item in published.reversed() {
                var st = stat()
                if lstat(item.to.path, &st) == 0, st.st_ino == item.inode {
                    _ = renamex_np(item.to.path, item.from.path, UInt32(RENAME_EXCL))
                }
            }
            throw error
        }
        return published.map { $0.to }
    }

    private static func title(_ archive: URL) -> String {
        let stem = archive.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.isEmpty || stem.hasPrefix(".") || stem.contains(":") || stem.rangeOfCharacter(from: .controlCharacters) != nil {
            return "Imported Project"
        }
        return stem
    }

    private static func publish(_ folder: URL, title: String, destination: URL) throws -> URL {
        for index in 1...10000 {
            let suffix = index == 1 ? "" : " \(index)"
            let output = destination.appendingPathComponent(title + suffix, isDirectory: true)
            if renamex_np(folder.path, output.path, UInt32(RENAME_EXCL)) == 0 { return output }
            guard errno == EEXIST || errno == ENOTEMPTY else { break }
        }
        throw ImportError("Could not create a new project folder. Check the destination permissions and free space.")
    }

    private static func components(_ name: String, directory: Bool) throws -> [String] {
        var path = name
        while path.hasPrefix("./") { path.removeFirst(2) }
        if directory && path.hasSuffix("/") { path.removeLast() }
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains(":"),
              path.rangeOfCharacter(from: .controlCharacters) == nil else { throw unsafe }
        let segments = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard segments.count <= 32, segments.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 })
        else { throw unsafe }
        return segments
    }

    // Inspect ZIP32 metadata before libarchive allocates its index. Some
    // versions of the system reader report a FIFO as an ordinary file and
    // sanitize path components. Reject ambiguous entries at the source.
    private static func checkDirectory(fd: Int32, size: Int, budget: Budget) throws {
        func read(_ offset: Int, _ length: Int) throws -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: length)
            let count = bytes.withUnsafeMutableBytes { pread(fd, $0.baseAddress, length, off_t(offset)) }
            guard count == length else { throw invalid }
            return bytes
        }
        func u16(_ bytes: [UInt8], _ i: Int) -> Int {
            Int(bytes[i]) | Int(bytes[i + 1]) << 8
        }
        func u32(_ bytes: [UInt8], _ i: Int) -> Int {
            u16(bytes, i) | u16(bytes, i + 2) << 16
        }
        guard size >= 22 else { throw invalid }
        let length = min(size, 22 + 65535)
        let tail = try read(size - length, length)
        guard let end = stride(from: length - 22, through: 0, by: -1).first(where: {
            u32(tail, $0) == 0x06054b50 && $0 + 22 + u16(tail, $0 + 20) == length
        }) else { throw invalid }
        let entries = u16(tail, end + 10)
        let indexSize = u32(tail, end + 12), offset = u32(tail, end + 16)
        guard entries <= budget.entries, indexSize <= 32 * 1024 * 1024 else { throw tooLarge }
        guard entries > 0, u32(tail, end + 4) == 0, u16(tail, end + 8) == entries,
              offset + indexSize == size - length + end else { throw invalid }
        let data = try read(offset, indexSize)
        var position = 0, bytesLeft = budget.remaining
        for _ in 0..<entries {
            guard position + 46 <= indexSize, u32(data, position) == 0x02014b50,
                  u16(data, position + 8) & 0x41 == 0 else { throw invalid }
            let type = u16(data, position + 40) & 0xf000
            guard type == 0 || type == S_IFDIR || type == S_IFREG else { throw unsafe }
            let size = u32(data, position + 24)
            bytesLeft -= size
            guard size <= fileLimit, bytesLeft >= 0 else { throw tooLarge }
            let start = position + 46
            let stop = start + u16(data, position + 28)
            guard stop <= indexSize, let path = String(bytes: data[start..<stop], encoding: .utf8) else { throw invalid }
            _ = try components(path, directory: path.hasSuffix("/"))
            position = stop + u16(data, position + 30) + u16(data, position + 32)
        }
        guard position == indexSize else { throw invalid }
    }

    private static func unpack(_ input: URL, in scratch: URL, budget: inout Budget) throws -> Contents {
        let fd = open(input.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw ImportError("Cannot read the selected ZIP.") }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { throw unsafe }
        guard st.st_size <= fileLimit else { throw tooLarge }
        try checkDirectory(fd: fd, size: Int(st.st_size), budget: budget)
        guard let reader = archive_read_new() else { throw invalid }
        defer { archive_read_free(reader) }
        // The seekable reader sees UNIX type bits in the central directory,
        // so symlink entries cannot be mistaken for plain text files.
        guard archive_read_support_format_zip_seekable(reader) == 0,
              archive_read_set_format_option(reader, "zip", "mac-ext", nil) == 0,
              archive_read_open_fd(reader, fd, 65536) == 0 else { throw invalid }

        let folder = scratch.appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard mkdir(folder.path, 0o700) == 0 else { throw ImportError("Cannot create a temporary project folder.") }
        var result = Contents(folder: folder)
        var seen = Set<String>(), directories = [String: String]()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            var raw: OpaquePointer?
            let state = archive_read_next_header(reader, &raw)
            if state == 1 { break } // ARCHIVE_EOF
            guard state == 0, let entry = raw else { throw invalid }
            budget.entries -= 1
            guard budget.entries >= 0 else { throw tooLarge }
            let kind = archive_entry_filetype(entry)
            let directory = kind == S_IFDIR
            guard (directory || kind == S_IFREG), archive_entry_hardlink(entry) == nil, archive_entry_symlink(entry) == nil,
                  let bytes = archive_entry_pathname_utf8(entry), let name = String(validatingUTF8: bytes) else { throw unsafe }
            guard archive_entry_is_encrypted(entry) == 0, archive_entry_size_is_set(entry) != 0 else { throw invalid }
            let expected = archive_entry_size(entry)
            guard expected >= 0, !directory || expected == 0 else { throw invalid }
            guard expected <= fileLimit, expected <= budget.remaining else { throw tooLarge }
            let parts = try components(name, directory: directory)
            let path = parts.joined(separator: "/")
            guard seen.insert(path.lowercased()).inserted else { throw duplicate }
            if parts.first == "__MACOSX" || parts.last == ".DS_Store" || parts.last?.hasPrefix("._") == true { continue }
            var parent = folder
            for part in parts.prefix(directory ? parts.count : parts.count - 1) {
                parent.appendPathComponent(part, isDirectory: true)
                let key = parent.path.lowercased()
                if let original = directories[key] {
                    guard original == parent.path else { throw duplicate }
                } else {
                    budget.folders -= 1
                    guard budget.folders >= 0 else { throw tooLarge }
                    guard mkdir(parent.path, 0o700) == 0 else { throw duplicate }
                    directories[key] = parent.path
                }
            }
            if directory { continue }
            let output = parent.appendingPathComponent(parts.last!)
            guard directories[output.path.lowercased()] == nil else { throw duplicate }
            let handle = open(output.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard handle >= 0 else { throw duplicate }
            do {
                var written = 0
                while true {
                    let count = buffer.withUnsafeMutableBytes { archive_read_data(reader, $0.baseAddress, $0.count) }
                    if count == 0 { break }
                    guard count > 0, written + count <= expected else { throw invalid }
                    var offset = 0
                    while offset < count {
                        let n = buffer.withUnsafeBytes { Darwin.write(handle, $0.baseAddress! + offset, count - offset) }
                        if n < 0 && errno == EINTR { continue }
                        guard n > 0 else { throw ImportError("Could not write the project. Check available disk space.") }
                        offset += n
                    }
                    written += count
                }
                guard written == expected else { throw invalid }
                budget.remaining -= written
            } catch {
                close(handle)
                throw error
            }
            guard close(handle) == 0 else { throw ImportError("Could not finish writing the project.") }
            result.files.append(path)
        }
        return result
    }
}
