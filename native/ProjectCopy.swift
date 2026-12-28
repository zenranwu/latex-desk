import Darwin
import Foundation

/// Inventory the whole source, including hidden entries. Refuse broad, linked
/// or mounted trees before offering an operation on the enclosing directory.
struct ProjectContents {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
    private static let changed = Failure("The project changed or became unavailable. Check its contents and try again.")
    private static let broad = Failure("Choose a dedicated project folder. This folder contains too many files, another volume, an application or a special file.")
    private static let flags = O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW_ANY
    private struct Stamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let seconds, nanos: Int
        let directory: Bool
        init(_ value: stat) {
            device = value.st_dev
            inode = value.st_ino
            size = value.st_size
            seconds = value.st_mtimespec.tv_sec
            nanos = value.st_mtimespec.tv_nsec
            directory = value.st_mode & S_IFMT == S_IFDIR
        }
    }
    private var entries = [String:Stamp]()
    private var bytes: off_t = 0
    private var files = 0
    private var top = [String]()
    var summary: String {
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let names = top.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let preview = names.prefix(6).joined(separator: ", ") + (top.count > 6 ? " and \(top.count - 6) more" : "")
        return "\(files) files in this folder and its subfolders (\(size)).\n" + preview
    }

    init(_ folder: String) throws {
        let source = Darwin.open(folder, Self.flags)
        guard source >= 0 else { throw Self.changed }
        var info = stat()
        guard fstat(source, &info) == 0 else { close(source); throw Self.changed }
        try walk(source, device: info.st_dev)
    }

    // fdopendir takes ownership of fd on success. Each openat and fstatat
    // works relative to that checked directory, never following links.
    private mutating func walk(_ fd: Int32, device: dev_t, prefix: String = "", depth: Int = 0, copy: Int32? = nil) throws {
        guard let dir = fdopendir(fd) else { close(fd); throw Self.changed }
        defer { closedir(dir) }
        guard depth <= 24 else { throw Self.broad }
        while true {
            errno = 0
            guard let entry = readdir(dir) else {
                if errno != 0 { throw Self.changed }
                break
            }
            let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                String(validatingUTF8: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
            }
            guard let name else { throw Self.changed }
            if name == "." || name == ".." { continue }
            let relative = prefix + name
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Self.changed }
            let stamp = Stamp(info)
            if depth == 0 { top.append(name) }
            guard top.count <= 200, entries.count < 10000, entries[relative] == nil,
                  stamp.device == device, !name.lowercased().hasSuffix(".app") else { throw Self.broad }
            entries[relative] = stamp
            if stamp.directory {
                var target: Int32?
                if let copy {
                    guard mkdirat(copy, name, 0o700) == 0 else { throw Self.changed }
                    let child = openat(copy, name, Self.flags)
                    guard child >= 0 else { throw Self.changed }
                    target = child
                }
                defer { if let target { close(target) } }
                let child = openat(fd, name, Self.flags)
                guard child >= 0 else { throw Self.changed }
                var actual = stat()
                guard fstat(child, &actual) == 0, Stamp(actual) == stamp else { close(child); throw Self.changed }
                try walk(child, device: device, prefix: relative + "/", depth: depth + 1, copy: target)
            } else {
                guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
                    throw Failure("This folder contains a link or special file. Use a project folder with independent, regular files.")
                }
                files += 1
                guard stamp.size <= 4 * 1024 * 1024 * 1024 - bytes else { throw Self.broad }
                bytes += stamp.size
                if let copy {
                    let input = openat(fd, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
                    guard input >= 0 else { throw Self.changed }
                    defer { close(input) }
                    var actual = stat()
                    guard fstat(input, &actual) == 0, Stamp(actual) == stamp, actual.st_nlink == 1 else { throw Self.changed }
                    let output = openat(copy, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW_ANY,
                                        mode_t(0o600 | (info.st_mode & 0o100)))
                    guard output >= 0 else { throw Self.changed }
                    defer { close(output) }
                    guard fcopyfile(input, output, nil, copyfile_flags_t(COPYFILE_DATA | COPYFILE_XATTR)) == 0 else {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                    guard fstat(input, &actual) == 0, Stamp(actual) == stamp else { throw Self.changed }
                }
            }
        }
    }

    func checkScope(_ folder: String) throws {
        let now = try ProjectContents(folder)
        // Saving the editor can replace a file's inode. New files/directories
        // or a different tree were not part of the user's confirmation.
        guard entries.mapValues(\.directory) == now.entries.mapValues(\.directory) else { throw Self.changed }
    }

    private init() {}
    struct Receipt {
        let folder, staging: String
        let device: dev_t
        let inode: ino_t
        // Do not destroy an already-published directory if registration fails.
        // Park only our original inode, leaving edits or replacements intact.
        func park() -> String {
            var info = stat()
            guard lstat(folder, &info) == 0, info.st_dev == device, info.st_ino == inode,
                  renamex_np(folder, staging, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) == 0 else { return folder }
            return staging
        }
    }

    func duplicate(_ plan: ProjectRelocation, savedMain: Data?) throws -> Receipt {
        try plan.validateSavedMain(savedMain)
        let path = (plan.newFolder as NSString).deletingLastPathComponent
        let parent = Darwin.open(path, Self.flags)
        guard parent >= 0 else { throw Self.changed }
        defer { close(parent) }
        let name = ".latex-desk-copy-" + UUID().uuidString
        let staging = path + "/" + name
        guard mkdirat(parent, name, 0o700) == 0 else { throw Self.changed }
        let target = openat(parent, name, Self.flags)
        guard target >= 0 else { throw Self.changed }
        defer { close(target) }
        var id = stat()
        guard fstat(target, &id) == 0 else { throw Self.changed }
        func isStaged() -> Bool {
            var current = stat()
            return lstat(staging, &current) == 0 && current.st_dev == id.st_dev && current.st_ino == id.st_ino
        }
        defer { if isStaged() { try? FileManager.default.removeItem(atPath: staging) } }
        let source = Darwin.open(plan.oldFolder, Self.flags)
        guard source >= 0 else { throw Self.changed }
        var copy = ProjectContents()
        try copy.walk(source, device: id.st_dev, copy: target)
        guard entries.mapValues(\.directory) == copy.entries.mapValues(\.directory),
              try ProjectContents(plan.oldFolder).entries == copy.entries else { throw Self.changed }
        try plan.validateSavedMain(savedMain)
        guard isStaged(), renamex_np(staging, plan.newFolder, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) == 0 else {
            throw Failure("The copy destination is unavailable or occupied. No existing files were replaced.")
        }
        return Receipt(folder: plan.newFolder, staging: staging, device: id.st_dev, inode: id.st_ino)
    }
}
