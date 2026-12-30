import Foundation
import Testing
@testable import Swf

struct NewTests {
    private let manager = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    @Test func projectMatchesTodoLayout() throws {
        defer { try? manager.removeItem(at: root) }
        let args = ["Hike", "--directory", root.path, "--id", "org.example.hike"]
        let preview = try New.parse(args + ["--dry-run"]).generate()
        #expect(!manager.fileExists(atPath: root.path))
        let paths = try New.parse(args).generate()
        #expect(preview == paths)
        let files = try manager.subpathsOfDirectory(atPath: root.path).filter {
            try root.appendingPathComponent($0).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }
        #expect(paths.allSatisfy { !$0.hasPrefix("/") })
        let printed = paths.map { URL(fileURLWithPath: $0, relativeTo: cwd).standardizedFileURL.path }
        #expect(printed == files.map { root.appendingPathComponent($0).standardizedFileURL.path }.sorted())

        let todo = try repository().appendingPathComponent("examples/todo")
        // Ignore local builds, unpacked frameworks and IDE files in the example.
        let reference = try capture(["git", "ls-files", "--", "."], at: todo)
            .split(whereSeparator: \.isNewline).map(String.init)
        // The starter has fewer screens and models. Compare each of their source directories once.
        func layout(_ files: [String]) -> Set<String> {
            Set(files.map { file in
                if file.hasPrefix("Packages/") && !file.hasSuffix("/Package.swift") {
                    return (file as NSString).deletingLastPathComponent
                }
                return file
            })
        }
        let expected = reference.filter { $0 != "README.md" }.map {
            $0.replacingOccurrences(of: "Todo", with: "Hike")
                .replacingOccurrences(of: "dev/swifthost/examples/todo", with: "org/example/hike")
        }
        #expect(layout(files) == layout(expected).union(["project.json", ".gitignore"]))

        for path in files {
            let data = try Data(contentsOf: root.appendingPathComponent(path))
            if let text = String(data: data, encoding: .utf8) {
                #expect(!text.contains("__NAME__"))
                #expect(!text.contains("__ID__"))
            }
        }
        let metadata = try Data(contentsOf: root.appendingPathComponent("project.json"))
        #expect(try JSONDecoder().decode([String: String].self, from: metadata) == ["name": "Hike", "id": "org.example.hike"])
        let gradle = root.appendingPathComponent("flutter/app/android/gradle.properties")
        let settings = try String(contentsOf: gradle, encoding: .utf8)
        #expect(settings.split(whereSeparator: \.isNewline).contains("swiftHostBackgroundTransfers=false"))
        let icon = "flutter/app/windows/runner/resources/app_icon.ico"
        #expect(try Data(contentsOf: root.appendingPathComponent(icon)) == Data(contentsOf: todo.appendingPathComponent(icon)))
    }

    #if !os(Windows)
    @Test func nextStepsMatchPathsThroughLinkedParent() throws {
        defer { try? manager.removeItem(at: root) }
        let real = root.appendingPathComponent("output")
        try manager.createDirectory(at: real, withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: real)
        // SwiftPM places the resources beside the products or inside the test bundle.
        var products = Bundle.module.bundleURL.deletingLastPathComponent()
        let testBundle = products.deletingLastPathComponent().deletingLastPathComponent()
        if testBundle.pathExtension == "xctest" { products = testBundle.deletingLastPathComponent() }
        let binary = products.appendingPathComponent(toolName)
        let args = [binary.path, "new", "Hike", "--directory", "link/My App"]
        let preview = try capture(args + ["--dry-run"], at: root)
        #expect(preview.contains("link/My App/project.json\n"))
        #expect(!preview.contains("Next steps"))
        let result = try capture(args, at: root)
        #expect(result.hasPrefix(preview))
        #expect(result.contains("cd 'link/My App'\n"))
        #if os(macOS)
        #expect(result.hasSuffix("  \(toolName) doctor ios\n  \(toolName) build ios\n"))
        #else
        #expect(result.hasSuffix("  \(toolName) doctor android\n  \(toolName) framework android\n  \(toolName) build android\n"))
        #endif
    }

    @Test func linkedResourcesAndDestinationKeepProjectRoot() throws {
        defer { try? manager.removeItem(at: root) }
        let real = root.appendingPathComponent("real output")
        let output = root.appendingPathComponent("dest")
        let templates = root.appendingPathComponent("templates link")
        try manager.createDirectory(at: real, withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: output, withDestinationURL: real)
        try manager.createSymbolicLink(at: templates, withDestinationURL: resource("Templates"))

        let command = try New.parse(["Hike", "--directory", output.path])
        let paths = try command.generate(template: templates.appendingPathComponent("Project"))
        #expect(try projectInfo(real)["name"] as? String == "Hike")
        #expect(manager.fileExists(atPath: real.appendingPathComponent("Packages/HikeCore/Package.swift").path))
        #expect(!manager.fileExists(atPath: real.appendingPathComponent("Project").path))
        #expect(paths.contains(displayPath(output.appendingPathComponent("project.json"))))
        #expect(paths.allSatisfy { manager.fileExists(atPath: $0) })
        let sources = try Check.swiftFiles(at: output)
        #expect(sources.contains { $0.path == "apple/Sources/HikeApp.swift" })
    }
    #endif

    @Test func errorsShowTheRemedyWithoutUsage() throws {
        let invalid = try New.parse(["123"])
        do {
            _ = try invalid.generate()
            Issue.record("Expected an invalid project name")
        } catch {
            let message = Command.fullMessage(for: error, columns: 100)
            #expect(message.contains("\(toolName) new TrailGuide"))
            #expect(!message.contains("Usage:"))
        }
    }

    @Test func relativeDryRunPaths() throws {
        let preview = try New.parse(["Hike", "--directory", "sample apps/Hike", "--dry-run"]).generate()
        #expect(preview.contains("sample apps/Hike/project.json"))
        #expect(preview.allSatisfy { $0.hasPrefix("sample apps/Hike/") })
    }

    @Test func collisionRequiresForce() throws {
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let metadata = root.appendingPathComponent("project.json")
        let userFile = root.appendingPathComponent("notes.txt")
        let original = Data("existing".utf8)
        try original.write(to: metadata)
        try original.write(to: userFile)

        let args = ["hike", "--directory", root.path]
        #expect(throws: (any Error).self) { try New.parse(args).generate() }
        #expect(try Data(contentsOf: metadata) == original)
        #expect(!manager.fileExists(atPath: root.appendingPathComponent("Packages").path))

        _ = try New.parse(args + ["--force"]).generate()
        #expect(try Data(contentsOf: userFile) == original)
        #expect(try String(contentsOf: metadata, encoding: .utf8).contains("com.example.hike"))
    }

    @Test func invalidNamesAndIDs() throws {
        for args in [["../bad"], ["123"], ["Hike", "--id", "com...bad"], ["Hike", "--id", "com.bad/path"]] {
            #expect(throws: (any Error).self) { try New.parse(args + ["--dry-run"]).generate() }
        }
    }
}
