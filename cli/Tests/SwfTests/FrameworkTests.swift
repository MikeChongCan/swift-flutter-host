import Foundation
import Testing
@testable import Swf

struct FrameworkTests {
    let manager = FileManager.default
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let commit = String(repeating: "a", count: 40)

    @Test(arguments: AndroidABI.allCases) func installReleaseAndProtectExistingFiles(_ abi: AndroidABI) throws {
        defer { try? manager.removeItem(at: root) }
        _ = try New.parse(["Trails", "--directory", root.path]).generate()
        let swift = try #require(versions()["SWIFT_VERSION"])
        let name = "swift-flutter-host-1.2.3-\(abi.archive)-swift\(swift)"
        let archive = name + ".tar.gz"
        let folder = root.appendingPathComponent(name)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        let manifest = ["commit": commit, "target": abi.archive, "version": "1.2.3", "swift": "swift-\(swift)-RELEASE"]
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent("manifest.json"))
        _ = try capture(["tar", "-czf", archive, name], at: root)
        #if os(macOS)
        let hash = try capture(["shasum", "-a", "256", archive], at: root)
        #else
        let hash = try capture(["sha256sum", archive], at: root)
        #endif
        let sums = root.appendingPathComponent("SHA256SUMS")
        try Data("# 1.2.3 \(commit)\n\(hash)".utf8).write(to: sums)
        let args = ["android", "--release", "v1.2.3", "--from", root.path]
            + (abi == .arm64 ? [] : ["--abi", abi.rawValue])
        let installed = root.appendingPathComponent("flutter/framework")
        try Framework.parse(args + ["--dry-run"]).install(in: root)
        #expect(!manager.fileExists(atPath: installed.path))
        try Framework.parse(args).install(in: root)
        #expect(try Manifest.read(installed).commit == commit)
        #expect(try Manifest.read(installed).target == abi.archive)
        #expect(ArchiveTarget.android.accepts(abi.archive))
        let metadata = try projectInfo(root)
        #expect(metadata["name"] as? String == "Trails")
        #expect((metadata["framework"] as? [String: String])?["commit"] == commit)
        #expect(throws: (any Error).self) { try Framework.parse(args).install(in: root) }
        let forced = try Framework.parse(args + ["--force"])
        try forced.install(in: root)
        try Data("# 1.2.3 \(String(repeating: "b", count: 40))\n\(hash)".utf8).write(to: sums)
        #expect(throws: (any Error).self) { try forced.install(in: root) }
        try Data("damaged".utf8).write(to: root.appendingPathComponent(archive))
        #expect(throws: (any Error).self) { try forced.install(in: root) }
        #expect(try Manifest.read(installed).commit == commit)
    }

    @Test func replacedCanaryReloadsBothFiles() throws {
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        var calls = [String]()
        let result = try verifiedDownload(version: "canary", archive: "archive", stage: root, attempts: 2) { file in
            calls.append(file)
            let revision = calls.count == 1 ? String(repeating: "b", count: 40) : commit
            let hash = calls.count == 1 ? String(repeating: "0", count: 64)
                : "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
            let text = file == "archive" ? "abc" : "# canary \(revision)\n\(hash)  archive\n"
            try Data(text.utf8).write(to: root.appendingPathComponent(file))
        }
        #expect(calls == ["SHA256SUMS", "archive", "SHA256SUMS", "archive"])
        #expect(result == commit)
    }
}
