import ArgumentParser
import Foundation

enum ArchiveTarget: String, ExpressibleByArgument {
    case android, windows
    var triple: String { self == .android ? "android-arm64" : "windows-x64" }
    var suffix: String { self == .android ? ".tar.gz" : ".zip" }

    func accepts(_ archive: String) -> Bool {
        self == .android ? AndroidABI.allCases.contains { $0.archive == archive } : archive == triple
    }
}

enum AndroidABI: String, CaseIterable, ExpressibleByArgument {
    case arm64 = "arm64-v8a"
    case x86_64
    case armv7 = "armeabi-v7a"

    var archive: String {
        switch self {
        case .arm64: "android-arm64"
        case .x86_64: "android-x86_64"
        case .armv7: "android-armv7"
        }
    }
}

struct Manifest: Decodable {
    let commit, version, swift, target: String

    static func read(_ folder: URL) throws -> Self {
        try JSONDecoder().decode(Self.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
    }
}

func projectInfo(_ root: URL) throws -> [String: Any] {
    let file = root.appendingPathComponent("project.json")
    guard let data = try? Data(contentsOf: file),
          let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          info["name"] is String, info["id"] is String else {
        throw CLIError("Missing or invalid project.json. Change to the folder created by \(toolName) new.")
    }
    return info
}

// A canary can disappear between requests. Always fetch the pair again.
func verifiedDownload(version: String, archive: String, stage: URL, attempts: Int,
                      fetch: (String) throws -> Void) throws -> String {
    for attempt in 1...attempts {
        do {
            try fetch("SHA256SUMS")
            let lines = try String(contentsOf: stage.appendingPathComponent("SHA256SUMS"), encoding: .utf8)
                .split(whereSeparator: \.isNewline)
            let header = lines.first?.split(separator: " ") ?? []
            let matches = lines.filter { $0.hasSuffix("  " + archive) }
            guard header.count == 3, header[0] == "#", header[1] == version,
                  header[2].count == 40, header[2].allSatisfy(\.isHexDigit),
                  matches.count == 1, let entry = matches.first, entry.count == 66 + archive.count,
                  entry.prefix(64).allSatisfy(\.isHexDigit) else {
                throw CLIError("Invalid SHA256SUMS or missing \(archive).")
            }
            try fetch(archive)
            #if os(Windows)
            let args = ["certutil", "-hashfile", archive, "SHA256"]
            #elseif os(macOS)
            let args = ["shasum", "-a", "256", archive]
            #else
            let args = ["sha256sum", archive]
            #endif
            let hashes = try capture(args, at: stage).lowercased().split(whereSeparator: \.isWhitespace)
            guard hashes.contains(entry.prefix(64)) else { throw CLIError("SHA256 mismatch for \(archive).") }
            return String(header[2])
        } catch {
            if attempt == attempts { throw error }
            print("Canary may have changed. Retrying both downloads.")
            Thread.sleep(forTimeInterval: Double(attempt))
        }
    }
    throw CLIError("No download attempts.")
}

struct Framework: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Verify and install a release in flutter/framework.")
    @Argument var target: ArchiveTarget
    @Option(help: "Android ABI: arm64-v8a, x86_64 or armeabi-v7a. Defaults to arm64-v8a.") var abi: AndroidABI?
    @Option(help: "Release tag, for example v1.2.3.") var release = "canary"
    @Option(help: "Local directory containing the archive and SHA256SUMS.") var from: String?
    @Flag(help: "Replace the installed framework.") var force = false
    @Flag(help: "Verify and list files without installing.") var dryRun = false

    func run() throws { try install(in: cwd) }

    func install(in root: URL) throws {
        guard abi == nil || target == .android else { throw CLIError("--abi is supported only for Android.") }
        let selectedTarget = abi?.archive ?? target.triple
        let retryTarget = target.rawValue + (abi.map { " --abi " + $0.rawValue } ?? "")
        guard release == "canary" || release.wholeMatch(of: /v[0-9][0-9A-Za-z.-]*/) != nil,
              let swift = try versions()["SWIFT_VERSION"] else {
            throw CLIError("Expected a release such as --release v1.2.3 or --release canary.")
        }
        var info = try projectInfo(root)
        let fm = FileManager.default
        let flutter = root.appendingPathComponent("flutter")
        let destination = flutter.appendingPathComponent("framework")
        guard (try? flutter.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else {
            throw CLIError("Expected a flutter directory. Run \(toolName) new in a fresh directory.")
        }
        let existing = fm.fileExists(atPath: destination.path)
        if existing && !force && !dryRun {
            throw CLIError("flutter/framework exists. To replace it run \(toolName) framework \(retryTarget) --release \(release) --force.")
        }
        let version = release == "canary" ? release : String(release.dropFirst())
        let base = "swift-flutter-host-\(version)-\(selectedTarget)-swift\(swift)"
        let archive = base + target.suffix
        let stage = (dryRun ? fm.temporaryDirectory : flutter).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        let previous = stage.appendingPathComponent("previous")
        defer {
            if !fm.fileExists(atPath: previous.path) { try? fm.removeItem(at: stage) }
        }

        func fetch(_ name: String) throws {
            if let from {
                let url = URL(fileURLWithPath: from, isDirectory: true).appendingPathComponent(name)
                try fm.copyItem(at: url, to: stage.appendingPathComponent(name))
            } else {
                let url = "https://github.com/MikeChongCan/swift-flutter-host/releases/download/\(release)/\(name)"
                _ = try capture(["curl", "-fsSL", "-o", name, url], at: stage)
            }
        }

        let commit: String
        do {
            commit = try verifiedDownload(version: version, archive: archive, stage: stage,
                                          attempts: release == "canary" && from == nil ? 3 : 1, fetch: fetch)
            _ = try capture(["tar", "-xf", archive], at: stage)
        } catch {
            throw CLIError("\(error) Check the release files and retry \(toolName) framework \(retryTarget) --release \(release).")
        }
        let unpacked = stage.appendingPathComponent(base)
        guard let manifest = try? Manifest.read(unpacked), manifest.commit == commit,
              manifest.version == version, manifest.target == selectedTarget, manifest.swift == "swift-\(swift)-RELEASE" else {
            throw CLIError("Manifest disagrees with SHA256SUMS or the target. Retry \(toolName) framework \(retryTarget).")
        }
        if dryRun {
            for file in try fm.subpathsOfDirectory(atPath: unpacked.path).sorted() {
                print("flutter/framework/\(file)")
            }
            print("project.json")
            return
        }

        info["framework"] = ["commit": commit, "target": selectedTarget, "release": release]
        let data = try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]) + Data([10])
        if existing { try fm.moveItem(at: destination, to: previous) }
        do {
            try fm.moveItem(at: unpacked, to: destination)
            do {
                try data.write(to: root.appendingPathComponent("project.json"), options: .atomic)
            } catch {
                try fm.removeItem(at: destination)
                throw error
            }
        } catch {
            if existing { try fm.moveItem(at: previous, to: destination) }
            throw error
        }
        if existing { try fm.removeItem(at: previous) }
        print("Installed \(selectedTarget) \(release) at \(commit).")
    }
}
