#if canImport(UniformTypeIdentifiers)
import Foundation
import UniformTypeIdentifiers

/// What `PhotosPicker` lets the user choose from.
public struct MediaPickerRequest: Hashable, Sendable {
    public var images: Bool, videos: Bool
    /// Nil means the maximum supported by the system.
    public var maxSelectionCount: Int?
    public var ordered: Bool
    public init(images: Bool = true, videos: Bool = true, maxSelectionCount: Int? = 1, ordered: Bool = false) {
        (self.images, self.videos, self.maxSelectionCount, self.ordered) = (images, videos, maxSelectionCount, ordered)
    }
}

/// A photo or a video that the user has picked. Nothing is read before `load`.
public struct PickedMedia: Sendable {
    /// The most preferred first.
    public var contentTypes: [UTType]
    /// Gives a file to read, on any thread. A temporary one is the caller's to delete, with its folder.
    public var load: @Sendable () async throws -> (file: URL, isTemporary: Bool)

    public init(contentTypes: [UTType], load: @escaping @Sendable () async throws -> (file: URL, isTemporary: Bool)) {
        self.contentTypes = contentTypes
        self.load = load
    }

    /// A file of the user, which stays where it is.
    public init(file: URL, isVideo: Bool? = nil) {
        let name = file.pathExtension, known = UTType(filenameExtension: name)
        let kind: UTType = isVideo.map { $0 ? .movie : .image } ?? (known?.conforms(to: .audiovisualContent) == true ? .movie : .image)
        self.init(contentTypes: [known.flatMap { $0.conforms(to: kind) ? $0 : nil } ?? UTType(filenameExtension: name, conformingTo: kind) ?? kind]) { (file, false) }
    }
}

/// Environment hook to the backend's picker.
public struct MediaPickerPresenter: @unchecked Sendable {
    let present: @MainActor (MediaPickerRequest, @escaping @MainActor ([PickedMedia]?) -> Void) -> Void
}

private struct MediaPickerKey: EnvironmentKey {
    static let defaultValue = MediaPickerPresenter { _, completion in completion(nil) }
}

extension EnvironmentValues {
    public var _mediaPicker: MediaPickerPresenter {
        get { self[MediaPickerKey.self] }
        set { self[MediaPickerKey.self] = newValue }
    }
}

/// Shows the picker whenever `isPresented` turns true and resets it when the picker closes.
public struct _MediaPickerModifier: ViewModifier {
    @Binding var isPresented: Bool
    let request: MediaPickerRequest
    let completion: @MainActor ([PickedMedia]) -> Void
    @Environment(\._mediaPicker) private var picker

    public init(isPresented: Binding<Bool>, request: MediaPickerRequest, completion: @escaping @MainActor (PickedMedia) -> Void) {
        self.init(isPresented: isPresented, request: request, selection: { if let media = $0.first { completion(media) } })
    }

    public init(isPresented: Binding<Bool>, request: MediaPickerRequest, selection: @escaping @MainActor ([PickedMedia]) -> Void) {
        _isPresented = isPresented
        self.request = request
        completion = selection
    }

    public func body(content: Content) -> some View {
        content.onChange(of: isPresented, initial: true) { _, presented in
            guard presented else { return }
            let binding = $isPresented
            picker.present(request) { media in
                // As on iOS: without a choice the selection stays as it is.
                if let media { completion(media) }
                binding.wrappedValue = false
            }
        }
    }
}

extension RenderBackend {
    /// A file dialog for pictures and films, for a system without a photo library.
    public func presentMediaPicker(_ request: MediaPickerRequest, completion: @escaping @MainActor (PickedMedia?) -> Void) {
        let types: [UTType] = (request.images ? [.image] : []) + (request.videos ? [.movie] : [])
        presentFileDialog(FileDialogRequest(kind: .open, contentTypes: types.map(\.identifier))) { urls in
            completion(urls?.first.map { PickedMedia(file: $0) })
        }
    }

    public func presentMediaBatch(_ request: MediaPickerRequest, completion: @escaping @MainActor ([PickedMedia]?) -> Void) {
        guard request.maxSelectionCount != 1 else {
            presentMediaPicker(request) { media in completion(media.map { [$0] }) }
            return
        }
        let types: [UTType] = (request.images ? [.image] : []) + (request.videos ? [.movie] : [])
        if request.ordered { UnsupportedNotes.shared.add("photosPicker: ordered selection") }
        presentFileDialog(FileDialogRequest(kind: .open, contentTypes: types.map(\.identifier), allowsMultipleSelection: true)) { urls in
            guard let urls, !urls.isEmpty else { return completion(nil) }
            if let limit = request.maxSelectionCount, urls.count > limit {
                UnsupportedNotes.shared.add("photosPicker: too many selected items")
                completion(nil)
                return
            }
            completion(urls.map { PickedMedia(file: $0) })
        }
    }
}
#endif
