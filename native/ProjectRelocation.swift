import Foundation
import Darwin

/// A preflight plan, not an instruction to create missing paths. The caller
/// confirms the whole folder and checks open windows and other library records.
struct ProjectRelocation {
    let oldRoot: String
    let oldFolder: String
    let newRoot: String
    let newFolder: String

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private struct Identity: Equatable {
        let volume: dev_t
        let inode: ino_t
        let birth: timespec

        init(_ value: stat) {
            volume = value.st_dev
            inode = value.st_ino
            birth = value.st_birthtimespec
        }

        static func == (lhs: Identity, rhs: Identity) -> Bool {
            lhs.volume == rhs.volume && lhs.inode == rhs.inode
                && lhs.birth.tv_sec == rhs.birth.tv_sec && lhs.birth.tv_nsec == rhs.birth.tv_nsec
        }
    }

    private let parent: String
    private let destination: String
    private let library: String
    private let folderID, rootID, parentID, destinationID, libraryID: Identity
    private static let changed = Failure("A file or folder changed after selection. Review the project paths and try again.")
    private static let linked = Failure("Choose an existing, local path without symbolic links or relative components.")
    private static let shared = Failure("Choose a dedicated project folder. This location may contain unrelated files.")
    private static let volume = Failure(
        "Moving a project requires the source and destination to be on the same volume. Choose a location on the same disk volume.")

    enum Operation: String { case move, trash, restore }
    let operation: Operation

    init(root: String, project: String, destination: String, library: String, name: String,
         operation: Operation = .move) throws {
        self.operation = operation
        if operation == .move && ["build", "dist", "output", "node_modules", "__macosx"].contains(name.lowercased()) {
            throw Failure("Choose a name other than a build or output directory.")
        }
        guard !name.isEmpty, name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"), !name.contains(":"),
              name.rangeOfCharacter(from: .controlCharacters) == nil, name.utf8.count <= NAME_MAX else {
            throw Failure("Enter a single visible folder name without slashes, colons or leading or trailing spaces.")
        }
        oldFolder = try Self.physical(project)
        oldRoot = try Self.physical(root)
        self.library = try Self.physical(library)
        self.destination = try Self.physical(destination)
        parent = (oldFolder as NSString).deletingLastPathComponent
        guard oldRoot.lowercased().hasSuffix(".tex"), oldRoot.hasPrefix(oldFolder + "/") else {
            throw Failure("The main .tex file must be inside this project folder.")
        }
        guard Self.contains(self.library, self.destination) else {
            throw Failure("Select the library folder or a folder inside it.")
        }
        guard !Self.contains(oldFolder, self.library), !Self.contains(oldFolder, self.destination) else {
            throw Failure("The library itself cannot be moved. Choose a destination outside the project being moved.")
        }
        // A managed Trash slot is the only allowed hidden location. Require an
        // exact parent and a UUID, never a system Trash or an arbitrary link.
        let bin = self.library + "/.Trash/"
        let sourceParent = (oldFolder as NSString).deletingLastPathComponent
        func slot(_ path: String) -> Bool {
            path.hasPrefix(bin) && UUID(uuidString: String(path.dropFirst(bin.count))) != nil
        }
        let restoring = operation == .restore && slot(sourceParent)
        let trashing = operation == .trash && slot(self.destination) && oldFolder.hasPrefix(self.library + "/")
        guard (operation == .move || restoring || trashing),
              Self.safeFolder(oldFolder, source: true, allowSlot: restoring), Self.safeFolder(self.library, source: false),
              Self.safeFolder(self.destination, source: false, allowSlot: trashing) else { throw Self.shared }
        newFolder = self.destination + "/" + name
        newRoot = newFolder + oldRoot.dropFirst(oldFolder.count)
        guard Self.safeFolder(newFolder, source: true, allowSlot: trashing) else {
            throw Failure("Choose a dedicated project name, not an application bundle or a standard system folder name.")
        }
        // The metadata transaction runs after the directory rename. Its own
        // location and ancestors must remain untouched throughout the move.
        let data = ProcessInfo.processInfo.environment["LATEX_DESK_HOME"]
            ?? NSHomeDirectory() + "/Library/Application Support/LaTeX Desk"
        let dataFolder = URL(fileURLWithPath: data).resolvingSymlinksInPath().path
        let resolvedData = (try? Self.physical(dataFolder)) ?? dataFolder
        for path in [oldFolder, newFolder] {
            guard !Self.contains(path, resolvedData), !Self.contains(resolvedData, path) else {
                throw Failure("Project files must stay separate from LaTeX Desk’s application data.")
            }
        }
        guard newRoot.utf8.count < PATH_MAX else { throw Failure("The new path is too long. Choose a shorter folder name.") }

        parentID = try Self.identity(parent)
        folderID = try Self.identity(oldFolder)
        rootID = try Self.identity(oldRoot, file: true)
        libraryID = try Self.identity(self.library)
        destinationID = try Self.identity(self.destination)
        guard [parentID, rootID, libraryID, destinationID].allSatisfy({ $0.volume == folderID.volume }) else {
            throw Self.volume
        }
        try Self.requireVacant(newFolder)
        try checkParents()
    }

    func validateMain() throws {
        try checkParents()
        guard try Self.identity(oldFolder) == folderID,
              try Self.identity(oldRoot, file: true) == rootID else { throw Self.changed }
    }

    func validateSavedMain(_ savedMain: Data?) throws {
        if let savedMain {
            // A coordinated atomic save replaces the main file's inode.
            // Accept that replacement only when it is the exact saved draft.
            try checkParents()
            guard try Self.identity(oldFolder) == folderID else { throw Self.changed }
            let current = try Self.identity(oldRoot, file: true)
            let fd = Darwin.open(oldRoot, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
            guard fd >= 0 else { throw Self.changed }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            guard try handle.read(upToCount: savedMain.count + 1) ?? Data() == savedMain,
                  try Self.identity(oldRoot, file: true) == current else { throw Self.changed }
        } else { try validateMain() }
    }

    func move(savedMain: Data? = nil) throws {
        try validateSavedMain(savedMain)
        try renameFolder(oldFolder, to: newFolder)
    }

    func rollback() throws {
        try checkParents()
        try renameFolder(newFolder, to: oldFolder)
    }

    private func checkParents() throws {
        guard try Self.identity(parent) == parentID, try Self.identity(library) == libraryID,
              try Self.identity(destination) == destinationID else { throw Self.changed }
        guard access(parent, W_OK | X_OK) == 0, access(destination, W_OK | X_OK) == 0 else {
            throw Failure("Both the original parent folder and the destination must be writable.")
        }
    }

    private func renameFolder(_ source: String, to target: String) throws {
        try Self.requireVacant(target)
        guard try Self.identity(source) == folderID else { throw Self.changed }
        // The kernel also checks every path component for symlinks and
        // refuses even an empty pre-existing directory at the target.
        if renamex_np(source, target, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) != 0 {
            let code = errno
            if code == EXDEV { throw Self.volume }
            throw Failure("Could not move the project to “" + target + "”. " + String(cString: strerror(code)))
        }
    }

    private static func identity(_ path: String, file: Bool = false) throws -> Identity {
        var st = stat()
        guard try physical(path) == path, lstat(path, &st) == 0, st.st_mode & S_IFMT == (file ? S_IFREG : S_IFDIR),
              !file || st.st_nlink == 1 else { throw changed }
        return Identity(st)
    }

    private static func requireVacant(_ path: String) throws {
        var st = stat()
        guard lstat(path, &st) != 0, errno == ENOENT else {
            throw Failure("This location is occupied or inaccessible. No existing files will be replaced.\n\n" + path)
        }
    }

    private static func physical(_ path: String) throws -> String {
        guard path.hasPrefix("/"), !path.utf8.contains(0), path.utf8.count < PATH_MAX,
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { throw linked }
        var literal = path
        while literal.count > 1 && literal.hasSuffix("/") { literal.removeLast() }
        // Foundation shortens these two system aliases in file URLs.
        if literal.hasPrefix("/tmp/") || literal.hasPrefix("/var/") { literal = "/private" + literal }
        guard let resolved = realpath(literal, nil) else { throw linked }
        defer { free(resolved) }
        guard let canonical = String(validatingUTF8: resolved), canonical == literal else { throw linked }
        return canonical
    }

    private static func contains(_ base: String, _ path: String) -> Bool {
        path == base || path.hasPrefix(base + "/")
    }

    private static func safeFolder(_ path: String, source: Bool, allowSlot: Bool = false) -> Bool {
        let components = path.split(separator: "/").map { $0.lowercased() }
        guard components.count >= 2, let first = components.first else { return false }
        if ["applications", "library", "system", "usr", "bin", "sbin", "dev", "etc", "opt", "cores", "network"].contains(first) {
            return false
        }
        if first == "private" {
            guard components.count > 2,
                  components[1] == "tmp" || components.starts(with: ["private", "var", "folders"]) && components.count > 6
            else { return false }
        }
        if (first == "users" || first == "volumes") && components.count <= 2 { return false }
        let env = ProcessInfo.processInfo.environment
        for home in [NSHomeDirectory(), env["HOME"], env["CFFIXED_USER_HOME"]].compactMap({ $0 }) {
            let absolute = (try? physical(home)) ?? home
            if contains(path, absolute) { return false }
            let support = absolute + "/Library"
            if contains(support, path) && !contains(support + "/CloudStorage", path)
                && !contains(support + "/Mobile Documents", path) { return false }
        }
        if source {
            let standard = ["documents", "desktop", "downloads", "library", "applications", "pictures", "movies",
                            "music", "sites", "public", "mobile documents", "cloudstorage", "com~apple~clouddocs"]
            guard let last = components.last, !last.hasPrefix("."), !standard.contains(last) else { return false }
            if components.dropLast().last == "cloudstorage" { return false }
        }
        return !components.contains(where: {
            ($0.hasPrefix(".") && !(allowSlot && $0 == ".trash")) || $0.hasSuffix(".app")
        })
    }
}
