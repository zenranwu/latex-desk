import Foundation

/// Run only in response to the user's setup action, on a background queue.
/// Codex owns all writes to its configuration, including path repairs.
struct CodexSetup {
    enum Result { case added, alreadyInstalled, repaired, needsRepair, disabled, conflict }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static let lock = NSLock()
    private static let name = "latex-desk"
    private let command: String

    init(command: String) { self.command = command }

    private static var home: String {
        if let path = ProcessInfo.processInfo.environment["HOME"], path.hasPrefix("/") { return path }
        return NSHomeDirectory()
    }

    private static func executable(_ path: String) -> Bool {
        let files = FileManager.default
        var directory: ObjCBool = false
        return path.hasPrefix("/") && files.fileExists(atPath: path, isDirectory: &directory)
            && !directory.boolValue && files.isExecutableFile(atPath: path)
    }

    private static func cli() throws -> String {
        let home = NSHomeDirectory()
        var locations: [String] = []
        for applications in ["/Applications", home + "/Applications"] {
            for app in ["ChatGPT.app", "Codex.app"] {
                let resources = applications + "/" + app + "/Contents/Resources/"
                locations.append(resources + "codex-cli/CodexCLI.app/Contents/MacOS/codex")
                locations.append(resources + "codex")
            }
        }
        locations += [
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex", home + "/.local/bin/codex",
            home + "/.npm-global/bin/codex",
        ]
        guard let path = locations.first(where: executable) else {
            throw Failure("Install ChatGPT with Codex, the Codex app, or the Codex CLI, then try again.")
        }
        return path
    }

    private enum Registration { case missing, installed, stale, disabled, conflict }

    func run(repair: Bool = false) throws -> Result {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard command.hasSuffix(".app/Contents/Resources/runtime/latex-desk-mcp"), Self.executable(command) else {
            throw Failure("The bundled MCP launcher is missing or cannot run. Reinstall LaTeX Desk.")
        }
        let cli = try Self.cli()
        let state = try registration(cli)
        switch state {
        case .installed: return .alreadyInstalled
        case .disabled: return .disabled
        case .conflict: return .conflict
        case .stale: if !repair { return .needsRepair }
        case .missing: if repair { return .conflict }
        }

        let add = try Self.capture(cli, ["mcp", "add", Self.name, "--", command])
        guard add.status == 0 else {
            throw Failure("Codex could not save the MCP entry. Check your Codex settings and try again.")
        }
        guard try registration(cli) == .installed else {
            throw Failure("Codex did not confirm the new entry. Check your Codex settings before trying again.")
        }
        return state == .missing ? .added : .repaired
    }

    private func registration(_ cli: String) throws -> Registration {
        let result = try Self.launch(cli, ["mcp", "get", "--json", Self.name], input: nil)
        // A CLI/configuration error is not evidence that the name is available.
        if result.status == 1, result.output.isEmpty,
            String(data: result.diagnostic, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                == "Error: No MCP server named 'latex-desk' found."
        {
            return .missing
        }
        guard result.status == 0,
            let settings = try? JSONSerialization.jsonObject(with: result.output) as? [String: Any],
            settings["name"] as? String == Self.name, let enabled = settings["enabled"] as? Bool
        else {
            throw Failure("Codex could not read the MCP entry. Check for an update or a configuration error.")
        }
        guard enabled else { return .disabled }
        guard let transport = settings["transport"] as? [String: Any],
            transport["type"] as? String == "stdio", let path = transport["command"] as? String,
            (transport["args"] as? [Any])?.isEmpty == true,
            settings.allSatisfy({ ["name", "enabled", "transport"].contains($0.key) || $0.value is NSNull }),
            transport.allSatisfy({ key, value in
                ["type", "command", "args"].contains(key) || value is NSNull
                    || (key == "env_vars" && (value as? [Any])?.isEmpty == true)
            })
        else { return .conflict }
        if path == command { return .installed }
        guard path.hasPrefix("/"), path.hasSuffix("/LaTeX Desk.app/Contents/Resources/runtime/latex-desk-mcp"),
            !FileManager.default.fileExists(atPath: path), Self.isPlainEntry(path)
        else { return .conflict }
        return .stale
    }

    // "mcp get --json" omits e.g. "required". "mcp add" replaces the whole
    // table. Only repair the literal, two-line stanza generated by the CLI.
    private static func isPlainEntry(_ path: String) -> Bool {
        guard !path.contains("\""), !path.contains("\\"), !path.contains("\n") else { return false }
        let directory = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? home + "/.codex"
        let file = URL(fileURLWithPath: directory).appendingPathComponent("config.toml")
        guard let data = try? String(contentsOf: file, encoding: .utf8) else { return false }
        let lines = data.components(separatedBy: .newlines).filter { !$0.isEmpty }
        let header = "[mcp_servers.latex-desk]"
        let matches = lines.indices.filter { lines[$0] == header }
        guard matches.count == 1, let row = matches.first, row + 1 < lines.count,
            lines[row + 1] == "command = \"\(path)\"",
            !lines.contains(where: { $0.hasPrefix("[mcp_servers.latex-desk.") })
        else { return false }
        return row + 2 == lines.count || lines[row + 2].hasPrefix("[")
    }

    /// Keep raw child diagnostics private. The caller may parse stdout but
    /// should present only its own messages, never CLI output or settings.
    static func capture(_ executable: String, _ args: [String], input: Data? = nil) throws -> (
        status: Int32, output: Data
    ) {
        let result = try launch(executable, args, input: input)
        return (result.status, result.output)
    }

    private static func launch(_ executable: String, _ args: [String], input: Data?) throws
        -> (status: Int32, output: Data, diagnostic: Data)
    {
        let failure = Failure("Could not run the local setup check. Check your installation and try again.")
        guard executable.hasPrefix("/") else { throw failure }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        let inherited = ProcessInfo.processInfo.environment
        var env = [
            "HOME": home, "TMPDIR": NSTemporaryDirectory(), "LC_ALL": "C",
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
        ]
        if let home = inherited["CODEX_HOME"] {
            guard home.hasPrefix("/") else { throw Failure("CODEX_HOME must be an absolute folder path.") }
            env["CODEX_HOME"] = home
        }
        process.environment = env
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        let writer = stdin.fileHandleForWriting
        let out = stdout.fileHandleForReading
        let err = stderr.fileHandleForReading
        for handle in [writer, out, err] {
            let fd = handle.fileDescriptor
            guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw failure }
        }
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw failure }
        do { try process.run() } catch { throw failure }
        defer {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            try? writer.close()
            try? out.close()
            try? err.close()
        }

        // Nonblocking pipes keep the deadline effective for both a stalled
        // reader and a child flooding either stream. Never write output to disk.
        var buffer = [UInt8](repeating: 0, count: 8192)
        func drain(_ handle: FileHandle, into data: inout Data) throws -> Bool {
            while true {
                let count = read(handle.fileDescriptor, &buffer, buffer.count)
                if count == 0 { return true }
                if count < 0 {
                    if errno == EAGAIN || errno == EINTR { return false }
                    throw failure
                }
                guard data.count + count <= 256 * 1024 else { throw failure }
                data.append(contentsOf: buffer.prefix(count))
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        var output = Data()
        var diagnostic = Data()
        var pending = input ?? Data()
        var closed = false
        while ProcessInfo.processInfo.systemUptime < deadline {
            if !pending.isEmpty {
                let count = pending.withUnsafeBytes { write(writer.fileDescriptor, $0.baseAddress, $0.count) }
                if count > 0 {
                    pending.removeFirst(count)
                } else if count < 0, errno != EAGAIN, errno != EINTR {
                    throw failure
                }
            }
            if pending.isEmpty && !closed {
                try? writer.close()
                closed = true
            }
            let outDone = try drain(out, into: &output)
            let errDone = try drain(err, into: &diagnostic)
            if outDone && errDone && !process.isRunning {
                return (process.terminationStatus, output, diagnostic)
            }
            usleep(10_000)
        }
        throw Failure("The local setup check timed out. Verify the Codex entry before trying again.")
    }
}
