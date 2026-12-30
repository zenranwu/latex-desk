import Foundation
import Darwin

/// Moves the complete library as one directory. The selected empty destination
/// is parked intact until metadata commits, so failure can restore both inodes.
struct ProjectRootMove {
    let oldPath: String
    let newPath: String
    var usesSubfolder: Bool { placeholder == nil }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
    private struct Directory: Equatable {
        let device: dev_t
        let inode: ino_t
        let birth: Int
        let nanos: Int

        init(_ path: String) throws {
            var st = stat()
            guard try ProjectRootMove.physical(path) == path, lstat(path, &st) == 0,
                  st.st_mode & S_IFMT == S_IFDIR else { throw changed }
            device = st.st_dev
            inode = st.st_ino
            birth = st.st_birthtimespec.tv_sec
            nanos = st.st_birthtimespec.tv_nsec
        }
    }

    private static let changed = Failure("One of the selected folders changed. Review the location and try again.")
    private static let unsafe = Failure("Choose a dedicated library folder. The home directory, system folders and application data are protected.")
    private static let volume = Failure("Choose a folder on the same volume as the current library. A move between volumes cannot be undone safely.")
    private let source, sourceParent, targetParent: Directory
    private let placeholder: Directory?
    private let oldParent, newParent, staging: String

    // The same identity checks, exclusive rename and rollback also work for
    // a library subtree. A rename must never adopt an existing empty directory.
    init(renaming folder: URL, to rawName: String, in tree: LibraryFolderTree) throws {
        guard folder.isFileURL, folder.path.hasPrefix(tree.root.path + "/") else { throw Self.unsafe }
        let parts = Array(folder.pathComponents.dropFirst(tree.root.pathComponents.count))
        for i in parts.indices {
            guard try tree.organizationFolders(Array(parts.prefix(i))).contains(parts[i]) else { throw Self.changed }
        }
        oldPath = try Self.physical(tree.checked(parts).path)
        let parent = Array(parts.dropLast())
        let name = try tree.folderName(rawName)
        guard !name.lowercased().hasSuffix(".app") else { throw Self.unsafe }
        newPath = tree.url(parent + [name]).path
        oldParent = tree.url(parent).path
        newParent = oldParent
        placeholder = nil
        staging = ""
        source = try Directory(oldPath)
        sourceParent = try Directory(oldParent)
        targetParent = sourceParent
        guard source.device == sourceParent.device, source.device == (try Directory(tree.root.path)).device else {
            throw Self.volume
        }
        try preflight()
    }

    init(source: URL, selection: URL) throws {
        guard source.isFileURL, selection.isFileURL else { throw Self.unsafe }
        oldPath = try Self.physical(source.path)
        let selected = try Self.physical(selection.path)
        guard !Self.contains(oldPath, selected) else {
            throw Failure("Choose a folder outside the current library.")
        }
        let selectedID = try Directory(selected)
        if try Self.empty(selected) {
            newPath = selected
            placeholder = selectedID
        } else {
            newPath = selected + "/" + (oldPath as NSString).lastPathComponent
            placeholder = nil
        }
        guard !Self.contains(newPath, oldPath), !Self.contains(oldPath, newPath) else {
            throw Failure("The old and new library folders cannot overlap.")
        }
        try Self.validate(oldPath)
        try Self.validate(newPath)
        oldParent = (oldPath as NSString).deletingLastPathComponent
        newParent = (newPath as NSString).deletingLastPathComponent
        staging = newParent + "/.latex-desk-empty-" + UUID().uuidString
        self.source = try Directory(oldPath)
        sourceParent = try Directory(oldParent)
        targetParent = try Directory(newParent)
        guard [sourceParent, targetParent, selectedID].allSatisfy({ $0.device == self.source.device }) else {
            throw Self.volume
        }
        try preflight()
    }

    func preflight() throws {
        try checkParents()
        guard try Directory(oldPath) == source else { throw Self.changed }
        if let placeholder {
            guard try Directory(newPath) == placeholder, try Self.empty(newPath) else { throw Self.changed }
            try Self.vacant(staging)
        } else {
            try Self.vacant(newPath)
        }
    }

    func move() throws {
        try preflight()
        if let placeholder { try Self.rename(newPath, to: staging, matching: placeholder) }
        do {
            if let placeholder {
                guard try Directory(staging) == placeholder, try Self.empty(staging) else { throw Self.changed }
            }
            try Self.rename(oldPath, to: newPath, matching: source)
        } catch {
            try restoreEmptyFolder()
            throw error
        }
    }

    func rollback() throws {
        try checkParents()
        try Self.rename(newPath, to: oldPath, matching: source)
        try restoreEmptyFolder()
    }

    func commit() throws {
        guard let placeholder else { return }
        // No recursive deletion. Unexpected new data is always left in place.
        guard (try? Directory(staging)) == placeholder, rmdir(staging) == 0 else {
            throw Failure("Your library moved successfully. Check this reserved folder before removing it:\n\n" + staging)
        }
    }

    private func restoreEmptyFolder() throws {
        guard let placeholder else { return }
        do { try Self.rename(staging, to: newPath, matching: placeholder) }
        catch {
            throw Failure("The selected folder could not be put back. It is reserved at:\n\n" + staging)
        }
    }

    private func checkParents() throws {
        guard try Directory(oldParent) == sourceParent, try Directory(newParent) == targetParent else { throw Self.changed }
        guard access(oldParent, W_OK | X_OK) == 0, access(newParent, W_OK | X_OK) == 0 else {
            throw Failure("The original and destination parent folders both need write access.")
        }
    }

    private static func rename(_ from: String, to: String, matching identity: Directory) throws {
        try vacant(to)
        guard try Directory(from) == identity else { throw changed }
        if renamex_np(from, to, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) != 0 {
            let code = errno
            if code == EXDEV { throw volume }
            throw Failure("Could not move “" + from + "”. " + String(cString: strerror(code)))
        }
    }

    private static func vacant(_ path: String) throws {
        var st = stat()
        guard lstat(path, &st) != 0, errno == ENOENT else {
            throw Failure("This location is already occupied or unavailable. Choose another name or location.\n\n" + path)
        }
    }

    private static func empty(_ path: String) throws -> Bool {
        // Include hidden entries. Even a .DS_Store means we must not replace
        // this directory. Read only until the first non-dot entry.
        guard let dir = opendir(path) else { throw Failure("Choose a readable folder.") }
        defer { closedir(dir) }
        errno = 0
        while let entry = readdir(dir) {
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { String(cString: $0.baseAddress!.assumingMemoryBound(to: CChar.self)) }
            if name != "." && name != ".." { return false }
            errno = 0
        }
        guard errno == 0 else { throw changed }
        return true
    }

    private static func physical(_ path: String) throws -> String {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw unsafe }
        let literal = path.hasPrefix("/tmp/") || path.hasPrefix("/var/") ? "/private" + path : path
        guard let raw = realpath(literal, nil) else {
            throw Failure("Folder unavailable. Check that the drive is connected and this folder still exists.\n\n" + path)
        }
        defer { free(raw) }
        guard let actual = String(validatingUTF8: raw), actual == literal else {
            throw Failure("Use the original folder instead of a path through a symbolic link.")
        }
        return actual
    }

    private static func contains(_ base: String, _ path: String) -> Bool {
        base == "/" || path == base || path.hasPrefix(base + "/")
    }

    private static func validate(_ path: String) throws {
        let parts = path.lowercased().split(separator: "/")
        let protected = ["system", "library", "applications", "usr", "sbin", "bin", "opt", "etc", "dev", "cores", "network"]
        let reserved = ["documents", "desktop", "downloads", "applications", "music", "movies", "pictures", "public",
                        "mobile documents", "com~apple~clouddocs", "cloudstorage"]
        guard path.utf8.count < PATH_MAX, parts.count > 1, let first = parts.first, let last = parts.last,
              !protected.contains(String(first)), !reserved.contains(String(last)),
              !parts.contains(where: { $0.hasPrefix(".") || $0.hasSuffix(".app") }),
              !((first == "users" || first == "volumes") && parts.count == 2),
              !(first == "private" && !(parts[1] == "tmp" && parts.count > 2 ||
                  parts.starts(with: ["private", "var", "folders"]) && parts.count > 6)),
              parts.dropLast().last != "cloudstorage" else { throw unsafe }

        let env = ProcessInfo.processInfo.environment
        let homes = [NSHomeDirectory(), env["HOME"], env["CFFIXED_USER_HOME"]].compactMap { $0 }
        for home in homes {
            let user = (try? physical(home)) ?? home
            let support = user + "/Library"
            if contains(path, user) || (contains(support, path)
                && !contains(support + "/CloudStorage", path) && !contains(support + "/Mobile Documents", path)) {
                throw unsafe
            }
        }
        let data = env["LATEX_DESK_HOME"] ?? NSHomeDirectory() + "/Library/Application Support/LaTeX Desk"
        let state = (try? physical(data)) ?? data
        guard !contains(path, state), !contains(state, path) else { throw unsafe }
    }
}
