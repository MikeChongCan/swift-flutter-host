import CoreTransferable
import Foundation
#if os(Android)
import ImageIO
#endif
import UniformTypeIdentifiers
import _SwiftUICore

/// Which of the user's photos and videos a picker shows.
public struct PHPickerFilter: Hashable, Sendable {
    let request: MediaPickerRequest
    public static let images = PHPickerFilter(request: MediaPickerRequest(images: true, videos: false))
    public static let videos = PHPickerFilter(request: MediaPickerRequest(images: false, videos: true))
    public static func any(of subfilters: [PHPickerFilter]) -> PHPickerFilter {
        PHPickerFilter(request: MediaPickerRequest(images: subfilters.contains { $0.request.images }, videos: subfilters.contains { $0.request.videos }))
    }
}

/// A photo or a video that the user has picked. It is read only when the app asks for it.
public struct PhotosPickerItem: Hashable, Sendable {
    public enum EncodingDisambiguationPolicy: Hashable, Sendable { case automatic, current, compatible }

    private let id = UUID()
    private let media: PickedMedia
    private let encoding: EncodingDisambiguationPolicy

    init(_ media: PickedMedia, encoding: EncodingDisambiguationPolicy = .automatic) {
        self.media = media
        self.encoding = encoding
    }

    /// Each choice is a new item, also of the same photo.
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public var supportedContentTypes: [UTType] { convertsToJPEG ? [.jpeg] : media.contentTypes }

    private var needsTranscoding: Bool {
        guard encoding == .compatible, let type = media.contentTypes.first else { return false }
        return ["public.heic", "public.heif", "public.avif"].contains(type.identifier)
    }

    private var convertsToJPEG: Bool {
        #if os(Android)
        needsTranscoding
        #else
        false
        #endif
    }

    /// Nil if `type` takes none of the item's content types. A file that `type` gets is gone when its closure has returned.
    public func loadTransferable<T: Transferable>(type: T.Type) async throws -> sending T? {
        guard let contentType = supportedContentTypes.first else { return nil }
        #if canImport(ObjectiveC)
        var takesIt = true
        if #available(macOS 15.2, *) { takesIt = T.importedContentTypes().contains { contentType.conforms(to: $0) } }
        #else
        let takesIt = T._importedContentTypes.contains { contentType.conforms(to: $0) }
        #endif
        guard takesIt else { return nil }
        let (file, isTemporary) = try await media.load()
        defer { if isTemporary { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
        #if os(Android)
        if convertsToJPEG {
            let converted = try await Self.compatibleJPEG(file)
            defer { try? FileManager.default.removeItem(at: converted.deletingLastPathComponent()) }
            nonisolated(unsafe) let item = try await Self.read(type, from: converted, contentType, isOriginal: false)
            return item
        }
        #else
        if needsTranscoding { UnsupportedNotes.shared.add("PhotosPicker .compatible image transcoding") }
        #endif
        if encoding == .compatible, contentType.conforms(to: .audiovisualContent) {
            UnsupportedNotes.shared.add("PhotosPicker .compatible video transcoding")
        }
        nonisolated(unsafe) let item = try await Self.read(type, from: file, contentType, isOriginal: !isTemporary)
        return item
    }

    #if os(Android)
    private static func compatibleJPEG(_ input: URL) async throws -> URL {
        try await Task.detached {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let output = folder.appendingPathComponent(input.deletingPathExtension().lastPathComponent).appendingPathExtension("jpg")
            guard _makeCompatibleJPEG(from: input, to: output) else {
                try? FileManager.default.removeItem(at: folder)
                throw CocoaError(.fileReadCorruptFile)
            }
            return output
        }.value
    }
    #endif

    #if canImport(ObjectiveC)
    /// On a Mac, for tests: with Apple's own CoreTransferable.
    private static func read<T: Transferable>(_ type: T.Type, from file: URL, _ contentType: UTType, isOriginal: Bool) async throws -> T? {
        let provider = NSItemProvider()
        provider.registerFileRepresentation(forTypeIdentifier: contentType.identifier, visibility: .all) { done in
            done(file, false, nil)
            return nil
        }
        return try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<UncheckedSendable<T>, any Error>) in
            _ = provider.loadTransferable(type: type) { result in waiting.resume(with: result.map { UncheckedSendable($0) }) }
        }.value
    }
    #else
    private static func read<T: Transferable>(_ type: T.Type, from file: URL, _ contentType: UTType, isOriginal: Bool) async throws -> T? {
        try await T._imported(fromFile: file, contentType: contentType, isOriginalFile: isOriginal)
    }
    #endif
}

private struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// How the picker shows and returns a selection.
public enum PhotosPickerSelectionBehavior: Hashable, Sendable {
    case `default`, ordered
}

/// A button that lets the user pick photos or videos.
public struct PhotosPicker<Label: View>: View {
    @State private var isPresented = false
    private let request: MediaPickerRequest
    private let updateSelection: @MainActor ([PickedMedia]) -> Void
    private let label: Label

    /// `filter`: nil shows both. `preferredItemEncoding`: see `PhotosPickerItem.EncodingDisambiguationPolicy`.
    public init(
        selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil,
        preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic, @ViewBuilder label: () -> Label
    ) {
        request = filter?.request ?? MediaPickerRequest()
        updateSelection = { selection.wrappedValue = $0.first.map { PhotosPickerItem($0, encoding: preferredItemEncoding) } }
        self.label = label()
    }

    public init(
        selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, selectionBehavior: PhotosPickerSelectionBehavior = .default,
        matching filter: PHPickerFilter? = nil, preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic,
        @ViewBuilder label: () -> Label
    ) {
        request = mediaRequest(filter, maxSelectionCount: maxSelectionCount, selectionBehavior: selectionBehavior)
        updateSelection = { selection.wrappedValue = $0.map { PhotosPickerItem($0, encoding: preferredItemEncoding) } }
        self.label = label()
    }

    public var body: some View {
        Button { isPresented = true } label: { label }
            .modifier(_MediaPickerModifier(isPresented: $isPresented, request: request, selection: updateSelection))
    }
}

extension View {
    /// Lets the user pick a photo or a video while `isPresented` is true. See `PhotosPicker`.
    public func photosPicker(
        isPresented: Binding<Bool>, selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil,
        preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic
    ) -> some View {
        modifier(_MediaPickerModifier(isPresented: isPresented, request: filter?.request ?? MediaPickerRequest(), completion: {
            selection.wrappedValue = PhotosPickerItem($0, encoding: preferredItemEncoding)
        }))
    }

    /// Lets the user pick several photos or videos while `isPresented` is true.
    public func photosPicker(
        isPresented: Binding<Bool>, selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil,
        selectionBehavior: PhotosPickerSelectionBehavior = .default, matching filter: PHPickerFilter? = nil,
        preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic
    ) -> some View {
        modifier(_MediaPickerModifier(isPresented: isPresented, request: mediaRequest(filter, maxSelectionCount: maxSelectionCount, selectionBehavior: selectionBehavior), selection: {
            selection.wrappedValue = $0.map { PhotosPickerItem($0, encoding: preferredItemEncoding) }
        }))
    }
}

private func mediaRequest(_ filter: PHPickerFilter?, maxSelectionCount: Int?, selectionBehavior: PhotosPickerSelectionBehavior) -> MediaPickerRequest {
    var request = filter?.request ?? MediaPickerRequest()
    request.maxSelectionCount = maxSelectionCount.map { max(1, $0) }
    request.ordered = selectionBehavior == .ordered
    return request
}
