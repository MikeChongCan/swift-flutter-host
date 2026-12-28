import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Environment hook to the backend's native file panels.
public struct FileDialogPresenter: @unchecked Sendable {
    weak var backend: (any RenderBackend)? = nil
    let present: @MainActor (FileDialogRequest, @escaping @MainActor ([URL]?) -> Void) -> Void
}

private struct FileDialogsKey: EnvironmentKey {
    static let defaultValue = FileDialogPresenter { _, completion in completion(nil) }
}

extension EnvironmentValues {
    public var _fileDialogs: FileDialogPresenter {
        get { self[FileDialogsKey.self] }
        set { self[FileDialogsKey.self] = newValue }
    }
}

/// Shows the panel whenever `isPresented` turns true and resets it when the panel closes.
struct _FileDialogModifier: ViewModifier {
    @Binding var isPresented: Bool
    let request: FileDialogRequest
    let completion: @MainActor ([URL]?, (any RenderBackend)?) -> Void
    @Environment(\._fileDialogs) private var dialogs
    @Environment(\.fileDialogOptions) private var options

    func body(content: Content) -> some View {
        content.onChange(of: isPresented, initial: true) { _, presented in
            guard presented else { return }
            let binding = $isPresented
            var request = self.request
            request.options = options
            let presenter = dialogs
            presenter.present(request) { urls in
                binding.wrappedValue = false
                completion(urls, presenter.backend)
            }
        }
    }
}

#if canImport(UniformTypeIdentifiers)
extension View {
    public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], onCompletion: @escaping @MainActor (Result<URL, any Error>) -> Void) -> some View {
        modifier(_FileDialogModifier(isPresented: isPresented, request: Self.openRequest(allowedContentTypes, multiple: false)) { urls, _ in
            if let urls { onCompletion(urls.first.map { .success($0) } ?? .failure(CocoaError(.fileReadUnknown))) }
        })
    }

    public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], allowsMultipleSelection: Bool, onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void) -> some View {
        modifier(_FileDialogModifier(isPresented: isPresented, request: Self.openRequest(allowedContentTypes, multiple: allowsMultipleSelection)) { urls, _ in
            if let urls { onCompletion(urls.isEmpty ? .failure(CocoaError(.fileReadUnknown)) : .success(urls)) }
        })
    }

    /// Android stages the bytes locally before copying them to the chosen document.
    public func fileExporter(isPresented: Binding<Bool>, contentType: UTType, defaultFilename: String? = nil, write: @escaping @MainActor (URL) throws -> Void, onCompletion: @escaping @MainActor (Result<URL, any Error>) -> Void) -> some View {
        let request = FileDialogRequest(kind: .save, contentTypes: [contentType.identifier], defaultFilename: defaultFilename)
        return modifier(_FileDialogModifier(isPresented: isPresented, request: request) { urls, backend in
            guard let urls else { return }
            guard let url = urls.first else { return onCompletion(.failure(CocoaError(.fileWriteUnknown))) }
            exportFiles(using: backend, to: url, folder: false, write: { file in
                try write(file)
                return [file]
            }) { result in onCompletion(result.map { $0[0] }) }
        })
    }

    private static func openRequest(_ types: [UTType], multiple: Bool) -> FileDialogRequest {
        FileDialogRequest(kind: .open, contentTypes: types.map(\.identifier), allowsMultipleSelection: multiple, canChooseDirectories: types.contains { $0.conforms(to: .directory) || $0 == .folder })
    }
}
#endif

// MARK: - Panel options

struct FileDialogOptionsKey: EnvironmentKey { static let defaultValue = FileDialogOptions() }

extension EnvironmentValues {
    var fileDialogOptions: FileDialogOptions {
        get { self[FileDialogOptionsKey.self] }
        set { self[FileDialogOptionsKey.self] = newValue }
    }
}

public struct FileDialogBrowserOptions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let enumeratePackages = FileDialogBrowserOptions(rawValue: 1)
    public static let includeHiddenFiles = FileDialogBrowserOptions(rawValue: 2)
    public static let displayFileExtensions = FileDialogBrowserOptions(rawValue: 4)
}

extension View {
    func _fileDialogOptions(_ edit: @escaping (inout FileDialogOptions) -> Void) -> some View {
        transformEnvironment(\.fileDialogOptions, transform: edit)
    }

    public func fileDialogMessage(_ message: Text?) -> some View { _fileDialogOptions { $0.message = message?.plainString } }
    @_disfavoredOverload public func fileDialogMessage<S: StringProtocol>(_ message: S) -> some View { _fileDialogOptions { $0.message = String(message) } }
    public func fileDialogConfirmationLabel(_ label: Text?) -> some View { _fileDialogOptions { $0.confirmationLabel = label?.plainString } }
    @_disfavoredOverload public func fileDialogConfirmationLabel<S: StringProtocol>(_ label: S) -> some View { _fileDialogOptions { $0.confirmationLabel = String(label) } }
    public func fileDialogDefaultDirectory(_ url: URL?) -> some View { _fileDialogOptions { $0.defaultDirectory = url } }
    public func fileDialogBrowserOptions(_ options: FileDialogBrowserOptions) -> some View {
        _fileDialogOptions {
            $0.treatsPackagesAsDirectories = options.contains(.enumeratePackages)
            $0.showsHiddenFiles = options.contains(.includeHiddenFiles)
            if options.contains(.displayFileExtensions) { $0.showsFileExtensions = true }
        }
    }
    /// Panels with the same id remember their size and location.
    public func fileDialogCustomizationID(_ id: String) -> some View { _fileDialogOptions { $0.customizationID = id } }
    public func fileDialogImportsUnresolvedAliases(_ imports: Bool) -> some View { _fileDialogOptions { $0.importsUnresolvedAliases = imports } }
    public func fileDialogURLEnabled(_ predicate: Predicate<URL>) -> some View {
        let box = UncheckedSendable(predicate)
        return _fileDialogOptions { $0.isURLEnabled = { (try? box.value.evaluate($0)) ?? true } }
    }
    public func fileExporterFilenameLabel(_ label: Text?) -> some View { _fileDialogOptions { $0.filenameLabel = label?.plainString } }
    @_disfavoredOverload public func fileExporterFilenameLabel<S: StringProtocol>(_ label: S) -> some View { _fileDialogOptions { $0.filenameLabel = String(label) } }
}

#if canImport(UniformTypeIdentifiers)
extension View {
    /// Exports a document with a save panel.
    public func fileExporter<D: FileDocument>(isPresented: Binding<Bool>, document: D?, contentType: UTType, defaultFilename: String? = nil, onCompletion: @escaping @MainActor (Result<URL, any Error>) -> Void) -> some View {
        fileExporter(isPresented: isPresented, contentType: contentType, defaultFilename: defaultFilename, write: { url in
            guard let document else { throw CocoaError(.fileWriteUnknown) }
            try document.fileWrapper(configuration: FileDocumentWriteConfiguration(contentType: contentType, existingFile: nil)).write(to: url, options: .atomic, originalContentsURL: nil)
        }, onCompletion: onCompletion)
    }

    /// Exports several documents into a chosen folder.
    public func fileExporter<C: Collection>(isPresented: Binding<Bool>, documents: C, contentType: UTType, onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void) -> some View where C.Element: FileDocument {
        let documents = Array(documents)
        var request = FileDialogRequest(kind: .open, contentTypes: [UTType.folder.identifier], canChooseDirectories: true)
        request.exportsFolder = true
        return modifier(_FileDialogModifier(isPresented: isPresented, request: request) { urls, backend in
            guard let urls else { return }
            guard let folder = urls.first else { return onCompletion(.failure(CocoaError(.fileWriteUnknown))) }
            exportFiles(using: backend, to: folder, folder: true, write: { folder in
                var written: [URL] = []
                for (index, document) in documents.enumerated() {
                    let url = folder.appendingPathComponent("Untitled \(index + 1)").appendingPathExtension(contentType.preferredFilenameExtension ?? "")
                    try document.fileWrapper(configuration: FileDocumentWriteConfiguration(contentType: contentType, existingFile: nil)).write(to: url, options: .atomic, originalContentsURL: nil)
                    written.append(url)
                }
                return written
            }, completion: onCompletion)
        })
    }

    /// Imports with a cancellation callback.
    public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], allowsMultipleSelection: Bool, onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void, onCancellation: @escaping @MainActor () -> Void) -> some View {
        modifier(_FileDialogModifier(isPresented: isPresented, request: Self.openRequest(allowedContentTypes, multiple: allowsMultipleSelection)) { urls, _ in
            if let urls { onCompletion(urls.isEmpty ? .failure(CocoaError(.fileReadUnknown)) : .success(urls)) } else { onCancellation() }
        })
    }

    /// Moves a file to a folder the user chooses.
    public func fileMover(isPresented: Binding<Bool>, file: URL?, onCompletion: @escaping @MainActor (Result<URL, any Error>) -> Void) -> some View {
        fileMover(isPresented: isPresented, files: file.map { [$0] } ?? []) { result in onCompletion(result.map { $0.first ?? URL(fileURLWithPath: "/") }) }
    }

    public func fileMover<C: Collection>(isPresented: Binding<Bool>, files: C, onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void) -> some View where C.Element == URL {
        let files = Array(files)
        var request = FileDialogRequest(kind: .open, contentTypes: [UTType.folder.identifier], canChooseDirectories: true)
        request.options.confirmationLabel = "Move"
        return modifier(_FileDialogModifier(isPresented: isPresented, request: request) { urls, _ in
            guard let folder = urls?.first else { return }
            #if os(Android)
            UnsupportedNotes.shared.add("fileMover")
            onCompletion(.failure(CocoaError(.featureUnsupported)))
            #else
            do {
                var moved: [URL] = []
                for file in files {
                    let destination = folder.appendingPathComponent(file.lastPathComponent)
                    try FileManager.default.moveItem(at: file, to: destination)
                    moved.append(destination)
                }
                onCompletion(.success(moved))
            } catch {
                onCompletion(.failure(error))
            }
            #endif
        })
    }
}
#endif

/// Opens files and links for code outside a view (`openURL` inside one), through the most recently created window's
/// backend: `NSWorkspace` on the Mac (SwiftUI extension).
@MainActor
public enum SystemFiles {
    /// Opens a link in the browser, a file in the app the user has for it.
    public static func open(_ url: URL) { FileDialogs.backend?.openURL(url) }
    /// Shows a file in its folder in the system's file manager.
    public static func reveal(_ url: URL) { FileDialogs.backend?.revealFile(url) }
}

/// File panels for code outside a view (a menu command's helper, a library), shown by the most recently
/// created window's backend: what `NSOpenPanel` and `NSSavePanel` are on the Mac (SwiftUI extension).
///
/// ```swift
/// var request = FileDialogRequest(kind: .open, contentTypes: [UTType.folder.identifier], canChooseDirectories: true)
/// request.options.confirmationLabel = "Add"
/// if let folders = await FileDialogs.present(request) { add(folders) }
/// ```
@MainActor
public enum FileDialogs {
    weak static var backend: (any RenderBackend)?

    /// The chosen URLs, or nil when cancelled (or no window can show a panel).
    public static func present(_ request: FileDialogRequest) async -> [URL]? {
        guard let backend else { return nil }
        return await withCheckedContinuation { continuation in
            backend.presentFileDialog(request) { continuation.resume(returning: $0) }
        }
    }
}

@MainActor private func exportFiles(using backend: (any RenderBackend)?, to destination: URL, folder: Bool, write: (URL) throws -> [URL],
                                    completion: @escaping @MainActor (Result<[URL], any Error>) -> Void) {
    guard destination.scheme == "content" else { return completion(Result { try write(destination) }) }
    let manager = FileManager.default
    let scratch = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    do {
        try manager.createDirectory(at: scratch, withIntermediateDirectories: true)
        let files = try write(folder ? scratch : scratch.appendingPathComponent("export"))
        let options = ["destination": [destination.absoluteString], "files": files.map(\.path), "folder": [String(folder)]]
        guard backend?.systemActivity("write", options: options, completion: { values in
            try? manager.removeItem(at: scratch)
            let urls = values?.compactMap { URL(string: $0) }
            if let urls, urls.count == files.count { completion(.success(urls)) }
            else { completion(.failure(CocoaError(.fileWriteUnknown))) }
        }) == true else { throw CocoaError(.fileWriteUnknown) }
    } catch {
        try? manager.removeItem(at: scratch)
        completion(.failure(error))
    }
}
