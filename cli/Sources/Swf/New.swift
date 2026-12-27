import ArgumentParser
import Foundation

struct New: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Create a Swift project for iOS, Android and Windows."
    )

    @Argument(help: "Project name, such as TrailGuide.")
    var name: String

    @Option(help: "Bundle and application ID. Defaults to com.example.<lowercase name>.")
    var id: String?

    @Option(help: "Destination folder. Defaults to the project name.")
    var directory: String?

    @Flag(help: "Replace existing project files.")
    var force = false

    @Flag(help: "List the files without writing them.")
    var dryRun = false

    private var destination: URL {
        // Normalize dot components lexically. File-system standardization can
        // change a symlink prefix as soon as the destination exists.
        URL(fileURLWithPath: directory ?? name, isDirectory: true, relativeTo: cwd).absoluteURL.standardized
    }

    func run() throws {
        for path in try generate() {
            print(path)
        }
        guard !dryRun else { return }
        print("\nNext steps")
        let folder = displayPath(destination)
        #if os(Windows)
        print("  cd /d \"\(folder)\"")
        let platform = "windows"
        #else
        let quoted = folder.wholeMatch(of: /[A-Za-z0-9_.\/-]+/) != nil
            ? folder : "'" + folder.replacingOccurrences(of: "'", with: "'\\''") + "'"
        print("  cd \(folder.hasPrefix("-") ? "./" : "")\(quoted)")
        #if os(macOS)
        let platform = "ios"
        #else
        let platform = "android"
        #endif
        #endif
        print("  \(toolName) doctor \(platform)")
        #if !os(macOS)
        print("  \(toolName) framework \(platform)")
        #endif
        print("  \(toolName) build \(platform)")
    }

    func generate(template: URL = resource("Templates/Project")) throws -> [String] {
        guard name.wholeMatch(of: /[A-Za-z][A-Za-z0-9]*/) != nil else {
            throw CLIError("Start with a letter and use only ASCII letters and digits. Try \(toolName) new TrailGuide.")
        }
        let project = name.prefix(1).uppercased() + name.dropFirst()
        let identifier = id ?? "com.example.\(project.lowercased())"
        guard identifier.wholeMatch(of: /[A-Za-z][A-Za-z0-9]*(\.[A-Za-z][A-Za-z0-9]*)+/) != nil else {
            throw CLIError("Invalid bundle and application ID. Try \(toolName) new \(name) --id com.example.trails.")
        }
        guard directory != "" else {
            throw CLIError("Empty destination. Try \(toolName) new \(name) --directory \(name).")
        }
        let root = destination
        let manager = FileManager.default
        guard let files = try? manager.subpathsOfDirectory(atPath: template.path), files.contains("project.json") else {
            throw CLIError("Missing project template. Rebuild with swift build --package-path cli.")
        }

        var outputs: [(url: URL, data: Data)] = []
        for relative in files {
            let source = template.appendingPathComponent(relative)
            guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let path = relative
                .replacingOccurrences(of: "__NAME__", with: project)
                .replacingOccurrences(of: "__ID_PATH__", with: identifier.replacingOccurrences(of: ".", with: "/"))
            var destination = root.appendingPathComponent(path)
            if destination.lastPathComponent == "gitignore" {
                destination = destination.deletingLastPathComponent().appendingPathComponent(".gitignore")
            }
            var data = try Data(contentsOf: source)
            if let text = String(data: data, encoding: .utf8) {
                data = Data(text
                    .replacingOccurrences(of: "__NAME__", with: project)
                    .replacingOccurrences(of: "__ID__", with: identifier).utf8)
            }
            outputs.append((destination, data))
        }
        outputs.sort { $0.url.path < $1.url.path }
        let paths = outputs.map { displayPath($0.url) }
        if dryRun { return paths }

        // Check the entire tree before writing, including links that point outside the project.
        for output in outputs {
            var current = output.url
            while current.path != root.path {
                if let type = try? manager.attributesOfItem(atPath: current.path)[.type] as? FileAttributeType {
                    if current == output.url && type == .typeRegular {
                        guard force else {
                            throw CLIError("\(displayPath(current)) exists. Run \(toolName) new \(name) --directory <new-folder> or retry with --force.")
                        }
                    } else if current == output.url || type != .typeDirectory {
                        throw CLIError("Blocked by \(displayPath(current)). Run \(toolName) new \(name) --directory <new-folder>.")
                    }
                }
                current.deleteLastPathComponent()
            }
        }
        for output in outputs {
            do {
                try manager.createDirectory(at: output.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try output.data.write(to: output.url, options: force ? .atomic : .withoutOverwriting)
            } catch {
                throw CLIError("Cannot write \(displayPath(output.url)). \(error.localizedDescription) Try \(toolName) new \(name) --directory <new-folder>.")
            }
        }
        return paths
    }
}
