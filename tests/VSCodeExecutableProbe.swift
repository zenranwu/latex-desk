import Foundation

// Exercise exactly the resolver used by the native launcher, without opening a window.
@main
enum VSCodeExecutableProbe {
    static func main() {
        do { print(try VSCodeInstallation.executable(in: CommandLine.arguments[1]).path) }
        catch {
            FileHandle.standardError.write(Data(error.localizedDescription.utf8))
            exit(1)
        }
    }
}
