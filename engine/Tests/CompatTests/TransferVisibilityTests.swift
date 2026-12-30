#if !canImport(ObjectiveC)
import CoreTransferable
import Foundation
@_spi(FlutterBackend) import SwiftUIPortability
import Testing
import UniformTypeIdentifiers

@Suite
struct TransferVisibilityTests {
    @Test func filtersBeforeChoosingBetweenLoadersOfTheSameType() async throws {
        let provider = NSItemProvider()
        provider.registerObject("private", visibility: .ownProcess)
        provider.registerObject("same team", visibility: .team)
        provider.registerObject("same group", visibility: .group)
        #expect(provider.publicRepresentations() == nil)
        provider.registerObject("shared", visibility: .all)
        let exported = try #require(provider.publicRepresentations())
        let type = UTType.utf8PlainText.identifier
        let external = try await exported.loadItem(forTypeIdentifier: type)
        let local = try await provider.loadItem(forTypeIdentifier: type)
        #expect(external as? NSString == "shared")
        #expect(local as? NSString == "private")
    }

    @Test func refusesAnUndeclaredObjectAndMismatchedTypes() async {
        let provider = NSItemProvider(object: NSObject())
        #expect(provider.publicRepresentations() == nil)
        provider.registerDataRepresentation(for: .data) { done in done(Data([65]), nil); return nil }
        let accepted: Bool = await withCheckedContinuation { result in
            provider.loadTransferable(type: String.self) { loaded in
                result.resume(returning: (try? loaded.get()) != nil)
            }
        }
        #expect(!accepted)
    }

    private struct Document: Transferable, Sendable {
        let file: URL
        var original: Bool
        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation<Document>(contentType: .pdf, shouldAttemptToOpenInPlace: true) { value in
                SentTransferredFile(value.file, allowAccessingOriginalFile: value.original)
            } importing: { value in
                await Task.yield()
                guard try Data(contentsOf: value.file) == Data([5, 7]) else { throw CocoaError(.fileReadCorruptFile) }
                return Document(file: value.file, original: value.isOriginalFile)
            }
            .suggestedFileName("copied.pdf")
        }
    }

    @Test(arguments: [true, false])
    func typedFileImportHonorsTheProvidersOriginalFileGrant(allow: Bool) async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: source) }
        try Data([5, 7]).write(to: source)
        let provider = NSItemProvider()
        provider.register(Document(file: source, original: allow))
        let result: Document = try await withCheckedThrowingContinuation { continuation in
            provider.loadTransferable(type: Document.self) { continuation.resume(with: $0) }
        }
        #expect(result.original == allow)
        #expect((result.file == source.resolvingSymlinksInPath()) == allow)
        if !allow { #expect(result.file.lastPathComponent == "copied.pdf") }
        #expect(try Data(contentsOf: source) == Data([5, 7]))
    }

    @Test func fileURLTransfersKeepTheirFileType() async throws {
        let url = URL(fileURLWithPath: "/tmp/note.txt")
        let provider = NSItemProvider()
        provider.register(url)
        #expect(provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier))
        #expect(provider.hasItemConformingToTypeIdentifier(UTType.url.identifier))
        let item = try await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier)
        #expect((item as? NSURL)?.path == url.path)
    }

    private struct PrivateValue: Transferable {
        let data: Data
        static var transferRepresentation: some TransferRepresentation {
            DataRepresentation<PrivateValue>(exportedContentType: .data) { $0.data }
                .visibility(.ownProcess)
        }
    }

    @Test func respectsVisibilityOfTransferableValuesAndFiles() {
        let provider = NSItemProvider()
        provider.register(PrivateValue(data: Data([1, 2])))
        provider.registerFileRepresentation(forTypeIdentifier: UTType.pdf.identifier, visibility: .group) { _ in
            Issue.record("A local representation was loaded while preparing an external drag")
            return nil
        }
        #expect(provider.hasItemConformingToTypeIdentifier(UTType.data.identifier))
        #expect(provider.publicRepresentations() == nil)
    }
}
#endif
