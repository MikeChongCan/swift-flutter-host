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

    func run() throws {
        for path in try generate() {
            print(path)
        }
    }

    func generate() throws -> [String] {
        guard name.wholeMatch(of: /[A-Za-z][A-Za-z0-9]*/) != nil else {
            throw ValidationError("Start with a letter and use only ASCII letters and digits. Try \(toolName) new TrailGuide.")
        }
        let project = name.prefix(1).uppercased() + name.dropFirst()
        let identifier = id ?? "com.example.\(project.lowercased())"
        guard identifier.wholeMatch(of: /[A-Za-z][A-Za-z0-9]*(\.[A-Za-z][A-Za-z0-9]*)+/) != nil else {
            throw ValidationError("Invalid bundle and application ID. Try \(toolName) new \(name) --id com.example.trails.")
        }
        let folder = directory ?? name
        guard !folder.isEmpty else {
            throw ValidationError("Empty destination. Try \(toolName) new \(name) --directory \(name).")
        }
        let root = URL(fileURLWithPath: folder, isDirectory: true, relativeTo: cwd).standardizedFileURL
        let template = resource("Templates/Project")
        let manager = FileManager.default
        guard let files = manager.enumerator(at: template, includingPropertiesForKeys: [.isRegularFileKey]) else {
            throw ValidationError("Missing project template. Rebuild with swift build --package-path cli.")
        }

        var outputs: [(url: URL, data: Data)] = []
        for case let source as URL in files {
            guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let relative = source.path.dropFirst(template.path.count + 1)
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
        let paths = outputs.map { $0.url.path }
        if dryRun { return paths }

        // Check the entire tree before writing, including links that point outside the project.
        for output in outputs {
            var current = output.url
            while current.path != root.path {
                if let type = try? manager.attributesOfItem(atPath: current.path)[.type] as? FileAttributeType {
                    if current == output.url && type == .typeRegular {
                        guard force else {
                            throw ValidationError("\(current.path) exists. Run \(toolName) new \(name) --directory <new-folder> or retry with --force.")
                        }
                    } else if current == output.url || type != .typeDirectory {
                        throw ValidationError("Blocked by \(current.path). Run \(toolName) new \(name) --directory <new-folder>.")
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
                throw ValidationError("Cannot write \(output.url.path). \(error.localizedDescription) Try \(toolName) new \(name) --directory <new-folder>.")
            }
        }
        return paths
    }
}
