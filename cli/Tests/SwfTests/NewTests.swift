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
        #expect(paths == files.map { root.appendingPathComponent($0).path }.sorted())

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
        let icon = "flutter/app/windows/runner/resources/app_icon.ico"
        #expect(try Data(contentsOf: root.appendingPathComponent(icon)) == Data(contentsOf: todo.appendingPathComponent(icon)))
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
