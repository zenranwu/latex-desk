import Foundation

@main
enum CodexSetupProbe {
    static func main() throws {
        let files = FileManager.default
        let scratch = CommandLine.arguments[1]
        let home = scratch + "/Codex profile"
        // Never run this test against an existing profile, even accidentally.
        guard scratch.hasPrefix("/private/tmp/latex-desk-codex."),
            ProcessInfo.processInfo.environment["CODEX_HOME"] == home,
            ProcessInfo.processInfo.environment["HOME"] == scratch,
            !files.fileExists(atPath: home)
        else { fatalError("Isolated test directory required.") }
        try files.createDirectory(atPath: home, withIntermediateDirectories: false)
        let config = URL(fileURLWithPath: home + "/config.toml")
        let original = """
            model = "gpt-5"

            [mcp_servers.keep]
            command = "/usr/bin/true"
            args = ["preserve"]
            """ + "\n"
        func fixture(_ folder: String) throws -> String {
            let path = scratch + "/" + folder + "/LaTeX Desk.app/Contents/Resources/runtime"
            try files.createDirectory(atPath: path, withIntermediateDirectories: true)
            let command = path + "/latex-desk-mcp"
            try "#!/bin/sh\nexit 1\n".write(toFile: command, atomically: true, encoding: .utf8)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: command)
            return command
        }
        func contents() throws -> String { try String(contentsOf: config, encoding: .utf8) }
        let old = try fixture("Previous location")
        let new = try fixture("Moved app 新")
        let setup = CodexSetup(command: new)
        func expect(_ expected: CodexSetup.Result, repair: Bool = false) throws {
            let before = try contents()
            let state = try setup.run(repair: repair)
            let after = try contents()
            precondition(state == expected, "Expected \(expected), got \(state)")
            if state != .added && state != .repaired {
                precondition(before == after, "Unexpected settings mutation")
            }
            precondition(after.contains(original), "An unrelated setting changed")
        }
        precondition(!files.fileExists(atPath: config.path))
        let initial = try setup.run()
        let created = try contents()
        precondition(initial == .added && created.contains(new))
        precondition(created.components(separatedBy: "[mcp_servers.latex-desk]").count == 2)

        try original.write(to: config, atomically: true, encoding: .utf8)
        let first = try CodexSetup(command: old).run()
        precondition(first == .added)
        try expect(.conflict)
        try expect(.conflict, repair: true)
        try files.removeItem(atPath: old)
        try expect(.needsRepair)
        try expect(.repaired, repair: true)
        try expect(.alreadyInstalled)
        try expect(.alreadyInstalled, repair: true)
        let registered = try contents()
        precondition(registered.contains(new) && !registered.contains(old))
        precondition(registered.components(separatedBy: "[mcp_servers.latex-desk]").count == 2)

        let oldTable = registered.replacingOccurrences(of: new, with: old)
        for (table, expected): (String, CodexSetup.Result) in [
            (registered + "enabled = false\n", .disabled),
            (oldTable + "enabled = false\n", .disabled),
            (oldTable + "required = true\n", .conflict),
            (oldTable + "startup_timeout_sec = 8\n", .conflict),
            (oldTable + "args = [\"custom\"]\n", .conflict),
            (oldTable + "env = { CUSTOM = \"dummy\" }\n", .conflict),
            (registered + "disabled_tools = [\"read_source\"]\n", .conflict),
            (registered.replacingOccurrences(of: new, with: "/other/server"), .conflict),
        ] {
            try table.write(to: config, atomically: true, encoding: .utf8)
            try expect(expected)
            try expect(expected, repair: true)
        }

        let invalid = "invalid = ///fixture-private-value"
        try invalid.write(to: config, atomically: true, encoding: .utf8)
        do {
            _ = try setup.run()
            fatalError("Broken configuration unexpectedly accepted")
        } catch {
            precondition(!error.localizedDescription.contains("fixture-private-value"))
            precondition(!error.localizedDescription.contains(scratch))
        }
        let unchanged = try contents()
        precondition(unchanged == invalid)

        let input = Data(repeating: 65, count: 180_000)
        let echo = try CodexSetup.capture("/bin/cat", [], input: input)
        precondition(echo.status == 0 && echo.output == input)
        do {
            _ = try CodexSetup.capture("/usr/bin/yes", ["fixture-private-value"])
            fatalError("Unbounded output unexpectedly accepted")
        } catch { precondition(!error.localizedDescription.contains("fixture-private-value")) }
        let started = ProcessInfo.processInfo.systemUptime
        do {
            _ = try CodexSetup.capture("/bin/sleep", ["30"])
            fatalError("Slow child unexpectedly accepted")
        } catch {
            precondition(error.localizedDescription.contains("timed out"))
            precondition(ProcessInfo.processInfo.systemUptime - started < 15)
        }
        print("Isolated Codex setup, repeat, move, preservation, error, pipe and timeout checks passed.")
    }
}
