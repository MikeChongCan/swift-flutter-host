// Apple SDK 27 added Subprogress and ProgressManager in Foundation 5027.
// The same Swift compiler can target an older SDK without those declarations.
#if canImport(UniformTypeIdentifiers) && (!canImport(Darwin) || canImport(Foundation, _version: 5027))
import Foundation
import UniformTypeIdentifiers

@available(macOS 27.0, iOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public struct DocumentWriteConfiguration: Sendable {
    public let contentType: UTType
}

@available(macOS 27.0, iOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public protocol DocumentWriter<Snapshot>: SendableMetatype {
    associatedtype Snapshot
    associatedtype Destination

    @concurrent func write(snapshot: sending Snapshot, to destination: sending Destination,
                           previous: sending Snapshot?, progress: consuming Subprogress) async throws
}

@available(macOS 27.0, iOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public protocol WritableDocument: AnyObject {
    associatedtype Writer: DocumentWriter
    typealias WriteConfiguration = DocumentWriteConfiguration

    static var writableContentTypes: [UTType] { get }
    @MainActor func snapshot(contentType: UTType) async throws -> sending Writer.Snapshot
    func writer(configuration: sending WriteConfiguration) -> sending Writer
}

@available(macOS 27.0, iOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public struct FileWrapperDocumentWriter<Snapshot>: DocumentWriter {
    public typealias WriteConfiguration = DocumentWriteConfiguration
    public typealias Destination = URL
    private let makeWrapper: (Snapshot, FileWrapper?) async throws -> FileWrapper

    public init(_ configuration: sending WriteConfiguration,
                makeFileWrapper: @escaping (Snapshot, FileWrapper?) async throws -> FileWrapper) {
        makeWrapper = makeFileWrapper
    }

    @concurrent public func write(snapshot: sending Snapshot, to destination: sending URL,
                                  previous: sending Snapshot?, progress: consuming Subprogress) async throws {
        let writing = progress.start(totalCount: 1)
        let old = previous.flatMap { _ in try? FileWrapper(url: destination) }
        let contents = try await makeWrapper(snapshot, old)
        try contents.write(to: destination, options: .atomic, originalContentsURL: old == nil ? nil : destination)
        writing.complete(count: 1)
    }
}

@available(macOS 27.0, iOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension View {
    public func fileExporter<D: WritableDocument>(
        isPresented: Binding<Bool>, document: D?, contentType: UTType? = nil, defaultFilename: String? = nil,
        onCompletion: @escaping @MainActor (Result<URL, any Error>) -> Void,
        onCancellation: (@MainActor () -> Void)? = nil
    ) -> some View where D.Writer.Destination == URL {
        let types = contentType.map { [$0] } ?? D.writableContentTypes
        let request = FileDialogRequest(kind: .save, contentTypes: types.map(\.identifier), defaultFilename: defaultFilename)
        return modifier(_FileDialogModifier(isPresented: showPanel(isPresented, hasContent: document != nil), request: request) { urls, backend in
            guard let urls else {
                onCancellation?()
                return
            }
            guard let destination = urls.first, let document, let type = exportType(for: destination, from: types) else {
                return onCompletion(.failure(CocoaError(.fileWriteUnknown)))
            }
            let name = destination.isFileURL ? destination.lastPathComponent : defaultFilename
            exportDocuments([document], as: type, to: destination, folder: false, filename: name, backend: backend) { result in
                onCompletion(singleFile(result))
            }
        })
    }

    public func fileExporter<C: Collection>(
        isPresented: Binding<Bool>, documents: C, contentTypes: [UTType] = [],
        onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void,
        onCancellation: (@MainActor () -> Void)? = nil
    ) -> some View where C.Element: WritableDocument, C.Element.Writer.Destination == URL {
        let documents = Array(documents)
        let types = contentTypes.isEmpty ? C.Element.writableContentTypes : contentTypes
        return modifier(_FileDialogModifier(isPresented: showPanel(isPresented, hasContent: !documents.isEmpty),
                                            request: exportFolderRequest()) { urls, backend in
            guard let urls else {
                onCancellation?()
                return
            }
            guard let destination = urls.first, let type = types.first else { return onCompletion(.failure(CocoaError(.fileWriteUnknown))) }
            exportDocuments(documents, as: type, to: destination, folder: true, filename: nil, backend: backend,
                            completion: onCompletion)
        })
    }
}

@available(macOS 27.0, iOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
@MainActor
private func exportDocuments<D: WritableDocument>(_ documents: [D], as type: UTType, to destination: URL, folder: Bool,
                                                   filename: String?, backend: (any RenderBackend)?,
                                                   completion: @escaping @MainActor (Result<[URL], any Error>) -> Void)
where D.Writer.Destination == URL {
    Task { @MainActor in
        let manager = FileManager.default
        let staging = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: staging) }
        do {
            try manager.createDirectory(at: staging, withIntermediateDirectories: false)
            var files: [URL] = []
            let progress = ProgressManager(totalCount: documents.count)
            for (index, document) in documents.enumerated() {
                let name = safeFileName(filename) ?? (folder ? "Untitled \(index + 1)" : "Untitled")
                let proposed = staging.appendingPathComponent(name)
                let location = proposed.pathExtension.isEmpty ? addingExtension(type.preferredFilenameExtension, to: proposed) : proposed
                let snapshot = try await document.snapshot(contentType: type)
                let writer = document.writer(configuration: DocumentWriteConfiguration(contentType: type))
                try await writer.write(snapshot: snapshot, to: location, previous: nil, progress: progress.subprogress(assigningCount: 1))
                files.append(location)
            }
            publishStagedFiles(files, to: destination, folder: folder, backend: backend, completion: completion)
        } catch {
            completion(.failure(error))
        }
    }
}
#endif
