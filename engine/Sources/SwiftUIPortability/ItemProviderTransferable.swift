// NSItemProvider + Transferable (Apple's CoreTransferable additions), for platforms where both
// come from SwiftUI's stand-ins.
#if !canImport(ObjectiveC) && canImport(CoreTransferable)
import Foundation
import CoreTransferable
import UniformTypeIdentifiers

extension NSItemProvider {
    /// Registers every exportable representation of `transferable`.
    public func register<T: Transferable>(_ transferable: @autoclosure @escaping @Sendable () -> T) {
        let item = transferable()
        if let url = item as? URL, url.isFileURL {
            registerObject(url, visibility: .all)
            return
        }
        for entry in T._transferEntries where entry.exportData != nil || entry.exportFile != nil {
            guard entry.isExportable(item) else { continue }
            let visibility: RepresentationVisibility = switch entry.visibility {
            case .all: .all
            case .team: .team
            case .group: .group
            case .ownProcess: .ownProcess
            }
            let box = TransferableBox(entry: entry, item: item)
            if suggestedName == nil && visibility == .all { suggestedName = entry.suggestedFileName?(item) }
            if entry.exportFile != nil && entry.exportData == nil {
                registerFileRepresentation(for: entry.contentType, visibility: visibility, openInPlace: entry.openInPlace) { completion in
                    Task {
                        do {
                            let file = try await box.file()
                            completion(file.file, file.allowAccessingOriginalFile, nil)
                        }
                        catch { completion(nil, false, error) }
                    }
                    return nil
                }
                continue
            }
            registerDataRepresentation(forTypeIdentifier: entry.contentType.identifier, visibility: visibility) { completion in
                Task {
                    do { completion(try await box.export(), nil) } catch { completion(nil, error) }
                }
                return nil
            }
        }
    }

    public func canLoadObject<T: Transferable>(ofClass: T.Type) -> Bool {
        if T.self == String.self { return hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }
        let types = T._importedContentTypes
        return registeredTypeIdentifiers.contains { id in types.contains { UTType(id)?.conforms(to: $0) ?? ($0.identifier == id) } }
    }

    /// Loads the first registered representation `T` can import.
    @discardableResult
    public func loadTransferable<T: Transferable>(type: T.Type, completionHandler: @escaping @Sendable (Result<T, any Error>) -> Void) -> Progress {
        if T.self == String.self, hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            return loadObject(ofClass: String.self) { string, error in
                if let string = string as? T { completionHandler(.success(string)) }
                else { completionHandler(.failure(error ?? CocoaError(.fileReadCorruptFile))) }
            }
        }
        let imported = T._importedContentTypes
        guard let match = registeredTypeIdentifiers.first(where: { id in
            imported.contains { UTType(id)?.conforms(to: $0) ?? ($0.identifier == id) }
        }), let type = UTType(match) else {
            completionHandler(.failure(CocoaError(.fileReadUnknown)))
            return Progress(totalUnitCount: 0)
        }
        let entry = T._transferEntries.first {
            ($0.importFile != nil || $0.importData != nil) && type.conforms(to: $0.contentType)
        }
        if entry?.importFile != nil {
            return loadFileRepresentation(for: type, openInPlace: entry?.openInPlace == true) { url, original, error in
                guard let url else { return completionHandler(.failure(error ?? CocoaError(.fileReadUnknown))) }
                // The provider deletes this temporary copy on return. Move that
                // copy, never the original, to cover the async importer's lifetime.
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                let file = original ? url : directory.appendingPathComponent(url.lastPathComponent)
                if !original {
                    do {
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                        try FileManager.default.moveItem(at: url, to: file)
                    } catch {
                        try? FileManager.default.removeItem(at: directory)
                        return completionHandler(.failure(error))
                    }
                }
                Task {
                    defer { if !original { try? FileManager.default.removeItem(at: directory) } }
                    do {
                        guard let item = try await T._imported(fromFile: file, contentType: type, isOriginalFile: original)
                        else { throw CocoaError(.fileReadUnknown) }
                        completionHandler(.success(item))
                    } catch { completionHandler(.failure(error)) }
                }
            }
        }
        return loadDataRepresentation(forTypeIdentifier: match) { data, error in
            guard let data else { return completionHandler(.failure(error ?? CocoaError(.fileReadUnknown))) }
            Task {
                do {
                    if let item = try await T._imported(from: data, contentType: type) { completionHandler(.success(item)) }
                    else { completionHandler(.failure(CocoaError(.fileReadCorruptFile))) }
                } catch {
                    completionHandler(.failure(error))
                }
            }
        }
    }
}

private struct TransferableBox<T: Transferable>: @unchecked Sendable {
    let entry: _TransferEntry<T>
    let item: T

    func file() async throws -> SentTransferredFile {
        guard let exportFile = entry.exportFile else { throw CocoaError(.featureUnsupported) }
        return try await exportFile(item)
    }

    func export() async throws -> Data {
        if let exportData = entry.exportData { return try await exportData(item) }
        if let exportFile = entry.exportFile { return try Data(contentsOf: try await exportFile(item).file) }
        throw CocoaError(.featureUnsupported)
    }
}
#endif
