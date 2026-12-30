#if canImport(UniformTypeIdentifiers) && (!canImport(Darwin) || canImport(Foundation, _version: 5027))
import Foundation
import SwiftUIHeadless
import Testing
import UniformTypeIdentifiers
import _SwiftUICore

@MainActor
@Suite(.serialized)
struct WritableDocumentTests {
    @available(macOS 27.0, iOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
    private final class Note: WritableDocument {
        static let writableContentTypes = [UTType.plainText]
        let title: String
        init(_ title: String) { self.title = title }

        @MainActor func snapshot(contentType: UTType) async throws -> sending String {
            try #require(contentType == .plainText)
            return title
        }

        func writer(configuration: sending WriteConfiguration) -> sending FileWrapperDocumentWriter<String> {
            let type = configuration.contentType
            return FileWrapperDocumentWriter(configuration) { title, _ in
                FileWrapper(regularFileWithContents: Data((title + " as " + type.identifier).utf8))
            }
        }
    }

    @Test @available(macOS 27.0, iOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
    func writableDocumentExportsSnapshotsToTheSelectedLocation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let destination = directory.appendingPathComponent("Named.txt")
        try Data("Previous bytes".utf8).write(to: destination)
        var result: Result<URL, any Error>?
        var presented = true
        let binding = Binding(get: { presented }, set: { presented = $0 })
        let view = Text("Writer").fileExporter(isPresented: binding, document: Note("Snapshot"), contentType: .plainText,
                                                onCompletion: { result = $0 })
        let host = TestHost(graph: { backend in
            (backend as? HeadlessBackend)?.pickedFiles = [destination]
            return ViewGraph(rootView: view, backend: backend)
        })
        for _ in 0..<100 where result == nil { try await Task.sleep(for: .milliseconds(20)) }
        let receipt = try #require(result)
        #expect(try receipt.get() == destination)
        #expect(!presented && host.backend.fileDialogs.count == 1)
        #expect(try String(contentsOf: destination, encoding: .utf8) == "Snapshot as public.plain-text")
    }

    @Test @available(macOS 27.0, iOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
    func writableDocumentCollectionExportsAllSnapshots() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        var result: Result<[URL], any Error>?
        let view = Text("Writer").fileExporter(isPresented: .constant(true), documents: [Note("First"), Note("Second")],
                                                onCompletion: { result = $0 })
        let host = TestHost(graph: { backend in
            (backend as? HeadlessBackend)?.pickedFiles = [directory]
            return ViewGraph(rootView: view, backend: backend)
        })
        for _ in 0..<100 where result == nil { try await Task.sleep(for: .milliseconds(20)) }
        let receipt = try #require(result)
        let outputs = try receipt.get()
        #expect(outputs.map(\.lastPathComponent) == ["Untitled 1.txt", "Untitled 2.txt"])
        #expect(try outputs.map { try String(contentsOf: $0, encoding: .utf8) } == ["First as public.plain-text", "Second as public.plain-text"])
        #expect(host.backend.fileDialogs.first?.exportsFolder == true)
    }
}
#endif
