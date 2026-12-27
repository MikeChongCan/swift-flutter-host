import ArgumentParser
import Foundation

let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)

// ArgumentParser adds usage to ValidationError. Operational errors already give a remedy.
struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

// Compare whole components. This is for display only, never for building destinations.
func displayPath(_ url: URL) -> String {
    var target = url.pathComponents[...]
    var origin = cwd.pathComponents[...]
    #if os(Windows)
    if target.first != origin.first { return url.path }
    #endif
    while let component = origin.first, component == target.first {
        origin.removeFirst()
        target.removeFirst()
    }
    let parts = origin.map { _ in ".." } + Array(target)
    return parts.isEmpty ? "." : parts.joined(separator: "/")
}

func resource(_ path: String) -> URL {
    (Bundle.module.resourceURL ?? Bundle.module.bundleURL).appendingPathComponent(path)
}

// Helpers called directly by framework and share, outside the platform build scripts.
func installCommand(for tool: String) -> String? {
    #if os(Windows)
    switch tool {
    case "python": return "winget install --id Python.Python.3.13"
    case "curl": return "winget install --id cURL.cURL"
    case "tar", "certutil", "cmd": return "sfc /scannow to restore Windows system tools"
    default: return nil
    }
    #elseif os(macOS)
    switch tool {
    case "python3": return "brew install python"
    case "curl": return "brew install curl && export PATH=\"$(brew --prefix curl)/bin:$PATH\""
    case "tar": return "brew install gnu-tar && export PATH=\"$(brew --prefix gnu-tar)/libexec/gnubin:$PATH\""
    case "shasum": return "brew install perl"
    default: return nil
    }
    #else
    switch tool {
    case "python3", "curl", "tar": return "sudo apt-get install \(tool)"
    case "sha256sum": return "sudo apt-get install coreutils"
    default: return nil
    }
    #endif
}

let toolName = (try? String(contentsOf: resource("name.txt"), encoding: .utf8))?
    .trimmingCharacters(in: .whitespacesAndNewlines) ?? URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent

@main
struct Command: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: toolName, abstract: "Build a shared Swift app for iOS, Android and Windows.",
        subcommands: [New.self, Doctor.self, Framework.self, Build.self, Run.self, Check.self, Share.self]
    )
}

func repository() throws -> URL {
    // Keep the tool in its checkout so check and share always use the same data as the scripts.
    var root = Bundle.module.bundleURL
    while root.pathComponents.count > 1 {
        root.deleteLastPathComponent()
        if FileManager.default.fileExists(atPath: root.appendingPathComponent("tools/share").path) {
            return root
        }
    }
    throw CLIError("Missing checkout. Run swift build --package-path cli in the repository and use that executable.")
}

func execute(_ args: [String], at directory: URL = cwd, pipe: Pipe? = nil) throws -> String {
    let process = Process()
    #if os(Windows)
    let executable = args[0]
    let env = ProcessInfo.processInfo.environment
    let candidates = (env["PATH"] ?? env["Path"] ?? "").split(separator: ";")
    guard let binary = candidates.map({ URL(fileURLWithPath: String($0)).appendingPathComponent(executable + ".exe") })
        .first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
        let fix = installCommand(for: executable) ?? "\(toolName) doctor windows"
        throw CLIError("Missing \(executable). Run \(fix).")
    }
    process.executableURL = binary
    process.arguments = Array(args.dropFirst())
    #else
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = args
    #endif
    process.currentDirectoryURL = directory
    if let pipe {
        process.standardOutput = pipe
        process.standardError = pipe
    }
    try process.run()
    let output = pipe.map { String(decoding: $0.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) } ?? ""
    process.waitUntilExit()
    // On Unix env launches successfully even when it cannot find the requested tool.
    if process.terminationStatus == 127, let fix = installCommand(for: args[0]) {
        throw CLIError("Missing \(args[0]). Run \(fix).")
    }
    guard process.terminationStatus == 0 else {
        throw CLIError("\(args[0]) exited with \(process.terminationStatus). \(output)")
    }
    return output
}

func capture(_ args: [String], at directory: URL = cwd) throws -> String {
    try execute(args, at: directory, pipe: Pipe())
}

struct Share: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Count shared and platform-specific lines with tools/share.")
    @Argument var folder = "."
    @Flag var markdown = false

    func run() throws {
        #if os(Windows)
        let python = "python"
        #else
        let python = "python3"
        #endif
        let script = try repository().appendingPathComponent("tools/share")
        _ = try execute([python, script.path, folder] + (markdown ? ["--markdown"] : []))
    }
}
