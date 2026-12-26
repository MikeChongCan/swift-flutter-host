import CoreTransferable
import Foundation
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
    /// Nothing here converts a picture or a film: the app always gets the file as it is.
    public enum EncodingDisambiguationPolicy: Hashable, Sendable { case automatic, current }

    private let id = UUID()
    private let media: PickedMedia

    init(_ media: PickedMedia) { self.media = media }

    /// Each choice is a new item, also of the same photo.
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public var supportedContentTypes: [UTType] { media.contentTypes }

    /// Nil if `type` takes none of the item's content types. A file that `type` gets is gone when its closure has returned.
    public func loadTransferable<T: Transferable>(type: T.Type) async throws -> sending T? {
        guard let contentType = media.contentTypes.first else { return nil }
        #if canImport(ObjectiveC)
        var takesIt = true
        if #available(macOS 15.2, *) { takesIt = T.importedContentTypes().contains { contentType.conforms(to: $0) } }
        #else
        let takesIt = T._importedContentTypes.contains { contentType.conforms(to: $0) }
        #endif
        guard takesIt else { return nil }
        let (file, isTemporary) = try await media.load()
        defer { if isTemporary { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
        nonisolated(unsafe) let item = try await Self.read(type, from: file, contentType, isOriginal: !isTemporary)
        return item
    }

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

/// A button that lets the user pick a photo or a video.
public struct PhotosPicker<Label: View>: View {
    @State private var isPresented = false
    @Binding private var selection: PhotosPickerItem?
    private let filter: PHPickerFilter?
    private let label: Label

    /// `filter`: nil shows both. `preferredItemEncoding`: see `PhotosPickerItem.EncodingDisambiguationPolicy`.
    public init(
        selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil,
        preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic, @ViewBuilder label: () -> Label
    ) {
        _selection = selection
        self.filter = filter
        self.label = label()
    }

    public var body: some View {
        Button { isPresented = true } label: { label }.photosPicker(isPresented: $isPresented, selection: $selection, matching: filter)
    }
}

extension View {
    /// Lets the user pick a photo or a video while `isPresented` is true. See `PhotosPicker`.
    public func photosPicker(
        isPresented: Binding<Bool>, selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil,
        preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy = .automatic
    ) -> some View {
        modifier(_MediaPickerModifier(isPresented: isPresented, request: filter?.request ?? MediaPickerRequest()) { selection.wrappedValue = PhotosPickerItem($0) })
    }
}
