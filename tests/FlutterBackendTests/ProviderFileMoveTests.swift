import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

@MainActor
private final class ProviderMoveProbe {
    struct Request {
        let id: Int32
        let fields: [String: [String]]
    }
    var requests: [Request] = []
    var result: Result<[URL], any Error>?
    var cancelled = false

    func request(_ index: Int) async throws -> Request {
        for _ in 0..<200 where !requests.indices.contains(index) { try await Task.sleep(for: .milliseconds(10)) }
        return try #require(requests.indices.contains(index) ? requests[index] : nil,
                            "Provider request \(index) had no message. The result is \(String(describing: result)).")
    }

    func answer(_ request: Request, _ reply: [String]) throws {
        let data = Array(try JSONEncoder().encode(reply))
        activityResult(request.id, data, Int32(data.count))
    }
}

private struct ProviderMoveScreen: View {
    let files: [URL]
    let probe: ProviderMoveProbe
    @State private var presented = false

    var body: some View {
        Button("Move files") { presented = true }
            .fileMover(isPresented: $presented, files: files, onCompletion: { probe.result = $0 },
                       onCancellation: { probe.cancelled = true })
    }
}

extension SessionTests {
    @Test func providerMoveKeepsSourcesUntilEveryFileHasBeenVerified() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let tree = "content://example.docs/tree/Target"
        let destinations = ["content://example.docs/tree/Target/document/One", "content://example.docs/tree/Target/document/Two"]

        for scenario in ["cancel", "collision", "partial", "duplicate", "foreign", "replacement", "success"] {
            let folder = directory.appendingPathComponent(scenario, isDirectory: true)
            try files.createDirectory(at: folder, withIntermediateDirectories: false)
            let sources = [folder.appendingPathComponent("One.txt"), folder.appendingPathComponent("Two.txt")]
            for url in sources { try Data(url.lastPathComponent.utf8).write(to: url) }
            let probe = ProviderMoveProbe()
            let host = session(ProviderMoveScreen(files: sources, probe: probe))
            defer { host.tearDown() }
            host.backend.system.startActivity = { id, data, _ in
                guard let fields = try? JSONDecoder().decode([String: [String]].self, from: data) else { return false }
                probe.requests.append(.init(id: id, fields: fields))
                return true
            }
            let button = try #require(frame(host, 100).buttons.first)
            host.handle(.primary, node: button, a: 0)
            _ = frame(host, 101)
            let pick = try await probe.request(0)
            #expect(pick.fields["action"] == ["exportFolder"])
            try probe.answer(pick, scenario == "cancel" ? [] : [tree])
            if scenario == "cancel" {
                for _ in 0..<200 where !probe.cancelled { try await Task.sleep(for: .milliseconds(10)) }
                #expect(probe.cancelled && probe.result == nil && probe.requests.count == 1)
                #expect(sources.allSatisfy { files.fileExists(atPath: $0.path) })
                continue
            }

            let write = try await probe.request(1)
            #expect(write.fields["action"] == ["write"] && write.fields["strictMove"] == ["true"])
            let copies = try #require(write.fields["files"])
            #expect(copies.count == 2 && copies != sources.map(\.path))
            for (copy, source) in zip(copies, sources) {
                #expect(try Data(contentsOf: URL(fileURLWithPath: copy)) == Data(source.lastPathComponent.utf8))
            }
            let old = folder.appendingPathComponent("Retained.txt")
            if scenario == "replacement" {
                try files.moveItem(at: sources[0], to: old)
                try Data(sources[0].lastPathComponent.utf8).write(to: sources[0])
            }
            let reply = switch scenario {
            case "collision": ["collision"]
            case "partial": Array(destinations.prefix(1))
            case "duplicate": [destinations[0], destinations[0]]
            case "foreign": [destinations[0], "content://other.docs/tree/Target/document/Two"]
            default: destinations
            }
            try probe.answer(write, reply)
            for _ in 0..<200 where probe.result == nil { try await Task.sleep(for: .milliseconds(10)) }
            let result = try #require(probe.result)
            if scenario == "success" {
                #expect(try result.get().map(\.absoluteString) == destinations)
                #expect(sources.allSatisfy { !files.fileExists(atPath: $0.path) })
            } else {
                guard case .failure = result else { Issue.record("Expected \(scenario) to fail"); continue }
                for source in sources { #expect(try Data(contentsOf: source) == Data(source.lastPathComponent.utf8)) }
                if scenario == "replacement" { #expect(try Data(contentsOf: old) == Data(sources[0].lastPathComponent.utf8)) }
            }
            #expect(!probe.cancelled && copies.allSatisfy { !files.fileExists(atPath: $0) })
        }
    }
}
