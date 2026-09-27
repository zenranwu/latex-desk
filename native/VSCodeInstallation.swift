import Foundation

enum VSCodeInstallation {
    static func executable(in app: String) throws -> URL {
        let contents = URL(fileURLWithPath: app).appendingPathComponent("Contents")
        let message = "VS Code's executable is missing or its app bundle is incomplete.\nReinstall Visual Studio Code in Applications, then reopen LaTeX Desk.\n\nLocation: " + app
        let invalid = NSError(domain: "LaTeXDesk", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        guard let data = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let name = plist["CFBundleExecutable"] as? String,
              !name.isEmpty, name != ".", name != "..", !name.contains("/") else { throw invalid }
        // VS Code has shipped with different executable names. The bundle is authoritative.
        let executable = contents.appendingPathComponent("MacOS").appendingPathComponent(name)
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: executable.path, isDirectory: &directory),
              !directory.boolValue, FileManager.default.isExecutableFile(atPath: executable.path) else { throw invalid }
        return executable
    }
}
