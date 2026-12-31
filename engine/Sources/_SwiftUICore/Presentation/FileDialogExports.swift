import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
#if canImport(CoreTransferable)
import CoreTransferable
#endif

#if canImport(UniformTypeIdentifiers)
extension View {
    public func fileExporter<D: FileDocument>(
        isPresented: Binding<Bool>, document: D?, contentTypes: [UTType] = [], defaultFilename: String? = nil,
        onCompletion: @escaping @MainActor (Result<URL, any Error>) -> Void,
        onCancellation: @escaping @MainActor () -> Void = {}
    ) -> some View {
        let types = contentTypes.isEmpty ? D.writableContentTypes : contentTypes
        let request = FileDialogRequest(kind: .save, contentTypes: types.map(\.identifier), defaultFilename: defaultFilename)
        return modifier(_FileDialogModifier(isPresented: showPanel(isPresented, hasContent: document != nil), request: request) { urls, backend in
            guard let urls else { return onCancellation() }
            guard let destination = urls.first, let document, let type = exportType(for: destination, from: types) else {
                return onCompletion(.failure(CocoaError(.fileWriteUnknown)))
            }
            exportFiles(using: backend, to: destination, folder: false, write: { file in
                try write(document, as: type, to: file)
                return [file]
            }) { result in onCompletion(singleFile(result)) }
        })
    }

    public func fileExporter<Documents: Collection>(
        isPresented: Binding<Bool>, documents: Documents, contentTypes: [UTType] = [],
        onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void,
        onCancellation: @escaping @MainActor () -> Void = {}
    ) -> some View where Documents.Element: FileDocument {
        let documents = Array(documents)
        let types = contentTypes.isEmpty ? Documents.Element.writableContentTypes : contentTypes
        return modifier(_FileDialogModifier(isPresented: showPanel(isPresented, hasContent: !documents.isEmpty),
                                            request: exportFolderRequest()) { urls, backend in
            guard let urls else { return onCancellation() }
            guard let destination = urls.first, let type = types.first else {
                return onCompletion(.failure(CocoaError(.fileWriteUnknown)))
            }
            exportFiles(using: backend, to: destination, folder: true, write: { folder in
                // Finish rendering in private before checking the user's folder
                // for collisions. A document provider already gets a scratch folder.
                let manager = FileManager.default
                let provider = destination.scheme == "content"
                let staging = provider ? folder : manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                if !provider { try manager.createDirectory(at: staging, withIntermediateDirectories: false) }
                defer { if !provider { try? manager.removeItem(at: staging) } }
                let files = try documents.enumerated().map { index, document in
                    let target = addingExtension(type.preferredFilenameExtension,
                                                 to: staging.appendingPathComponent("Untitled \(index + 1)"))
                    try write(document, as: type, to: target)
                    return target
                }
                return provider ? files : try copyNewFiles(files, to: folder)
            }, completion: onCompletion)
        })
    }

    public func fileMover(
        isPresented: Binding<Bool>, file: URL?,
        onCompletion: @escaping @MainActor (Result<URL, any Error>) -> Void,
        onCancellation: @escaping @MainActor () -> Void
    ) -> some View {
        fileMover(isPresented: isPresented, files: file.map { [$0] } ?? [], onCompletion: { result in
            onCompletion(singleFile(result))
        }, onCancellation: onCancellation)
    }

    public func fileMover<Files: Collection>(
        isPresented: Binding<Bool>, files: Files,
        onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void,
        onCancellation: @escaping @MainActor () -> Void
    ) -> some View where Files.Element == URL {
        let sources = Array(files)
        var request = FileDialogRequest(kind: .open, contentTypes: [UTType.folder.identifier], canChooseDirectories: true)
        request.options.confirmationLabel = "Move"
        request.exportsFolder = true
        return modifier(_FileDialogModifier(isPresented: showPanel(isPresented, hasContent: !sources.isEmpty), request: request) { urls, backend in
            guard let urls else { return onCancellation() }
            guard let destination = urls.first else { return onCompletion(.failure(CocoaError(.fileWriteUnknown))) }
            if destination.scheme == "content" {
                return moveFilesToProvider(sources, directory: destination, backend: backend, completion: onCompletion)
            }
            guard destination.isFileURL, sources.allSatisfy(\.isFileURL) else {
                backend?.reportUnsupported("fileMover: unsupported source or destination URL", path: ViewPath("File dialog"))
                return onCompletion(.failure(CocoaError(.featureUnsupported)))
            }
            #if canImport(Darwin)
            let scoped = (sources + [destination]).filter { $0.startAccessingSecurityScopedResource() }
            defer { for url in scoped { url.stopAccessingSecurityScopedResource() } }
            #endif
            onCompletion(Result { try moveLocalFiles(sources, to: destination) })
        })
    }
}

#if canImport(CoreTransferable)
extension View {
    public func fileExporter<Item: Transferable>(
        isPresented: Binding<Bool>, item: Item?, contentTypes: [UTType] = [], defaultFilename: String? = nil,
        onCompletion: @escaping @MainActor (Result<URL, any Error>) -> Void,
        onCancellation: @escaping @MainActor () -> Void = {}
    ) -> some View {
        let items = item.map { [TransferExportItem($0, accepts: contentTypes)] } ?? []
        let first = items.first
        let chooserTypes = contentTypes.isEmpty ? [first?.identifier].compactMap { $0 } : contentTypes.map(\.identifier)
        let filename = defaultFilename ?? first?.suggestedName
        let request = FileDialogRequest(kind: .save, contentTypes: chooserTypes, defaultFilename: filename)
        return modifier(_FileDialogModifier(isPresented: showPanel(isPresented, hasContent: !items.isEmpty), request: request) { urls, backend in
            guard let urls else { return onCancellation() }
            guard let destination = urls.first else { return onCompletion(.failure(CocoaError(.fileWriteUnknown))) }
            exportTransfers(items, to: destination, folder: false, backend: backend) { onCompletion(singleFile($0)) }
        })
    }

    public func fileExporter<Items: Collection>(
        isPresented: Binding<Bool>, items: Items, contentTypes: [UTType] = [],
        onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void,
        onCancellation: @escaping @MainActor () -> Void = {}
    ) -> some View where Items.Element: Transferable {
        let items = items.map { TransferExportItem($0, accepts: contentTypes) }
        return modifier(_FileDialogModifier(isPresented: showPanel(isPresented, hasContent: !items.isEmpty),
                                            request: exportFolderRequest()) { urls, backend in
            guard let urls else { return onCancellation() }
            guard let destination = urls.first else { return onCompletion(.failure(CocoaError(.fileWriteUnknown))) }
            exportTransfers(items, to: destination, folder: true, backend: backend, completion: onCompletion)
        })
    }
}

private struct TransferExportItem: @unchecked Sendable {
    let provider: NSItemProvider
    let identifier: String?
    let suggestedName: String?

    @MainActor init<T: Transferable>(_ value: T, accepts types: [UTType]) {
        let provider = NSItemProvider()
        let item = UncheckedSendable(value)
        provider.register(item.value)
        self.provider = provider
        suggestedName = provider.suggestedName
        let registered = provider.registeredTypeIdentifiers
        if types.isEmpty {
            identifier = registered.first
        } else {
            identifier = types.lazy.compactMap { requested in
                registered.first { candidate in
                    candidate == requested.identifier || UTType(candidate)?.conforms(to: requested) == true
                }
            }.first
        }
    }

    func stage(to target: URL) async throws {
        guard let identifier else { throw CocoaError(.fileWriteUnknown) }
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                provider.loadFileRepresentation(forTypeIdentifier: identifier) { source, failure in
                    guard let source else {
                        continuation.resume(throwing: failure ?? CocoaError(.fileReadUnknown))
                        return
                    }
                    continuation.resume(with: Result { try FileManager.default.copyItem(at: source, to: target) })
                }
            }
        } catch let fileError {
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: identifier) { data, _ in
                    if let data { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: fileError) }
                }
            }
            try data.write(to: target, options: .atomic)
        }
    }
}

@MainActor
private func exportTransfers(_ items: [TransferExportItem], to destination: URL, folder: Bool, backend: (any RenderBackend)?,
                             completion: @escaping @MainActor (Result<[URL], any Error>) -> Void) {
    let backend = UncheckedSendable(backend)
    Task.detached {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: false)
            var names: Set<String> = []
            var staged: [URL] = []
            for (offset, item) in items.enumerated() {
                let suffix = item.identifier.flatMap { UTType($0)?.preferredFilenameExtension }
                let proposed = safeFileName(item.suggestedName) ?? "Untitled \(offset + 1)"
                let raw = directory.appendingPathComponent(proposed)
                let withExtension = raw.pathExtension.isEmpty ? addingExtension(suffix, to: raw) : raw
                var target = withExtension
                var next = 2
                while !names.insert(target.lastPathComponent.lowercased()).inserted {
                    let name = withExtension.deletingPathExtension().lastPathComponent
                    target = addingExtension(withExtension.pathExtension,
                                             to: directory.appendingPathComponent(name + " " + String(next)))
                    next += 1
                }
                try await item.stage(to: target)
                staged.append(target)
            }
            let sources = staged
            // The Flutter host drains this queue inside its call from Dart.
            DispatchQueue.main.async {
                defer { try? files.removeItem(at: directory) }
                publishStagedFiles(sources, to: destination, folder: folder, backend: backend.value, completion: completion)
            }
        } catch {
            try? files.removeItem(at: directory)
            DispatchQueue.main.async { completion(.failure(error)) }
        }
    }
}
#endif

func safeFileName(_ value: String?) -> String? {
    guard let value, !value.isEmpty, value != ".", value != "..",
          !value.contains("/"), !value.contains("\\"), !value.contains(":"), !value.utf8.contains(0) else { return nil }
    return value
}

@MainActor
func publishStagedFiles(_ sources: [URL], to destination: URL, folder: Bool, backend: (any RenderBackend)?,
                        completion: @escaping @MainActor (Result<[URL], any Error>) -> Void) {
    let manager = FileManager.default
    exportFiles(using: backend, to: destination, folder: folder, write: { location in
        if folder { return try copyNewFiles(sources, to: location) }
        guard let source = sources.first else { throw CocoaError(.fileWriteUnknown) }
        if manager.fileExists(atPath: location.path) {
            try FileWrapper(url: source).write(to: location, options: .atomic, originalContentsURL: nil)
        } else {
            try manager.copyItem(at: source, to: location)
        }
        return [location]
    }, completion: completion)
}

@MainActor
func showPanel(_ presented: Binding<Bool>, hasContent: Bool) -> Binding<Bool> {
    Binding(get: { hasContent && presented.wrappedValue }, set: { presented.wrappedValue = $0 })
}

func exportFolderRequest() -> FileDialogRequest {
    var request = FileDialogRequest(kind: .open, contentTypes: [UTType.folder.identifier], canChooseDirectories: true)
    request.exportsFolder = true
    return request
}

func exportType(for file: URL, from types: [UTType]) -> UTType? {
    types.first { $0.preferredFilenameExtension?.caseInsensitiveCompare(file.pathExtension) == .orderedSame } ?? types.first
}

func addingExtension(_ suffix: String?, to url: URL) -> URL {
    guard let suffix, !suffix.isEmpty else { return url }
    return url.appendingPathExtension(suffix)
}

func singleFile(_ result: Result<[URL], any Error>) -> Result<URL, any Error> {
    result.flatMap { $0.first.map(Result.success) ?? .failure(CocoaError(.fileWriteUnknown)) }
}

@MainActor
private func write<D: FileDocument>(_ document: D, as type: UTType, to url: URL) throws {
    let configuration = FileDocumentWriteConfiguration(contentType: type, existingFile: nil)
    try document.fileWrapper(configuration: configuration).write(to: url, options: .atomic, originalContentsURL: nil)
}

private func copyNewFiles(_ sources: [URL], to folder: URL) throws -> [URL] {
    let manager = FileManager.default
    let targets = sources.map { folder.appendingPathComponent($0.lastPathComponent) }
    for target in targets where manager.fileExists(atPath: target.path) { throw CocoaError(.fileWriteFileExists) }
    var created: [URL] = []
    do {
        for (source, target) in zip(sources, targets) {
            try manager.copyItem(at: source, to: target)
            created.append(target)
        }
        return created
    } catch {
        for url in created.reversed() { try? manager.removeItem(at: url) }
        throw error
    }
}

private func moveLocalFiles(_ sources: [URL], to folder: URL) throws -> [URL] {
    let files = FileManager.default
    let targets = sources.map { folder.appendingPathComponent($0.lastPathComponent) }
    guard Set(targets.map(\.lastPathComponent)).count == targets.count else { throw CocoaError(.fileWriteFileExists) }
    for target in targets where files.fileExists(atPath: target.path) { throw CocoaError(.fileWriteFileExists) }
    var moved: [(URL, URL)] = []
    do {
        for (source, target) in zip(sources, targets) {
            try files.moveItem(at: source, to: target)
            moved.append((source, target))
        }
        return targets
    } catch {
        for (source, target) in moved.reversed() { try? files.moveItem(at: target, to: source) }
        throw error
    }
}
#endif
