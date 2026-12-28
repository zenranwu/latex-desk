import Cocoa

typealias Payload = [String: Any]

extension DeskApp {
    // An older installation can precede a usable Node or VS Code on the same Mac.
    // Check once per launch, before starting any compiler or window processes.
    private static let systemNode: URL? = {
        for path in ["/opt/homebrew/bin/node", "/usr/local/bin/node"]
        where FileManager.default.isExecutableFile(atPath: path) {
            let probe = Process()
            probe.executableURL = URL(fileURLWithPath: path)
            probe.arguments = ["-e", "process.exit(parseInt(process.versions.node, 10) >= 22 ? 0 : 1)"]
            probe.standardInput = FileHandle.nullDevice
            probe.standardOutput = FileHandle.nullDevice
            probe.standardError = FileHandle.nullDevice
            do { try probe.run() } catch { continue }
            probe.waitUntilExit()
            if probe.terminationStatus == 0 { return probe.executableURL }
        }
        return nil
    }()

    func runtime(_ script: String, _ args: [String]) throws -> Process {
        let process = Process()
        if let node = Self.systemNode {
            process.executableURL = node
        } else if let code {
            process.executableURL = try VSCodeInstallation.executable(in: code)
        } else {
            throw DeskError("Install Node.js 22 or newer, or Visual Studio Code, to run the local compiler.")
        }
        process.arguments = [resources + "/runtime/" + script] + args
        var env = ProcessInfo.processInfo.environment
        env["ELECTRON_RUN_AS_NODE"] = "1"
        env["LC_ALL"] = "C"
        process.environment = env
        return process
    }

    func call(_ args: [String], onAccessDenied: (() -> Void)? = nil, completion: @escaping (Any?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let process = try self.runtime("cli.cjs", args)
                let output = Pipe()
                process.standardOutput = output
                try process.run()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let response = try JSONSerialization.jsonObject(with: data) as? Payload
                guard response?["ok"] as? Bool == true else {
                    throw DeskError(response?["error"] as? String ?? "The local runtime could not start.")
                }
                DispatchQueue.main.async { completion(response?["result"]) }
            } catch {
                DispatchQueue.main.async {
                    let message = error.localizedDescription
                    if let onAccessDenied, message.hasPrefix("EPERM:") || message.hasPrefix("EACCES:") {
                        onAccessDenied()
                    } else { self.failure(message) }
                    completion(nil)
                }
            }
        }
    }
}

struct DeskError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// Newline-delimited UTF-8 for the lifetime of one window. Large replies never
// block AppKit. Closing stdin tells the worker to revoke sharing and stop TeX.
final class ManuscriptRuntime {
    private let process: Process
    private let input = Pipe()
    private let output = Pipe()
    private let writer = DispatchQueue(label: "local.latexdesk.writer")
    private var closed = false
    var receive: ((Payload) -> Void)?

    init(app: DeskApp, manifest: String) throws {
        process = try app.runtime("window.cjs", [manifest])
        // Broken workers must not take the other documents down with SIGPIPE.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        let reader = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var buffer = Data()
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 10) {
                    let line = buffer[..<end]
                    buffer.removeSubrange(...end)
                    if let event = try? JSONSerialization.jsonObject(with: line) as? Payload {
                        DispatchQueue.main.async { self?.receive?(event) }
                    }
                }
            }
            DispatchQueue.main.async { self?.receive?(["type": "disconnected"]) }
        }
    }

    func send(_ payload: Payload) {
        guard !closed else { return }
        let handle = input.fileHandleForWriting
        writer.async {
            guard var data = try? JSONSerialization.data(withJSONObject: payload) else { return }
            data.append(10)
            try? handle.write(contentsOf: data)
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        receive = nil
        let handle = input.fileHandleForWriting
        writer.async { try? handle.close() }
    }
    deinit { close() }
}
