import CoreTransferable
import Foundation
import SwiftUIHeadless
@testable import SwiftUIPhotosUI
import Testing
import UniformTypeIdentifiers
@testable import _SwiftUICore

/// The first bytes of a picture are enough here.
private let bytes = Data("GIF89a".utf8)

/// A picked photo as the system gives it: a copy that is made when it is read.
private final class Copies: @unchecked Sendable {
    private let lock = NSLock()
    private var made: [URL] = []
    var files: [URL] { lock.withLock { made } }

    func item(_ type: UTType, name: String = "a.gif", error: (any Error)? = nil) -> PhotosPickerItem {
        PhotosPickerItem(PickedMedia(contentTypes: [type]) { [self] in
            if let error { throw error }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(name)
            try bytes.write(to: file)
            lock.withLock { made.append(file) }
            return (file, true)
        })
    }
}

/// As apps do it: the file must be copied before the closure returns.
private enum Media: Transferable, Equatable {
    case image(Data), movie(Data)
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { .image(try Data(contentsOf: $0.file)) }
        FileRepresentation(importedContentType: .movie) { .movie(try Data(contentsOf: $0.file)) }
    }
}

@Suite struct PhotosPickerItemTests {
    @Test func anItemIsReadWhenTheAppAsksAndItsCopyIsGoneAfterwards() async throws {
        let copies = Copies(), item = copies.item(.gif)
        #expect(copies.files.isEmpty && item.supportedContentTypes == [.gif])
        #expect(try await item.loadTransferable(type: Data.self) == bytes)
        #expect(try await item.loadTransferable(type: Media.self) == .image(bytes))
        #expect(copies.files.count == 2 && !copies.files.contains { FileManager.default.fileExists(atPath: $0.deletingLastPathComponent().path) })
    }

    @Test func theRepresentationOfTheKindIsTaken() async throws {
        let film = Copies().item(.mpeg4Movie)
        #expect(try await film.loadTransferable(type: Media.self) == .movie(bytes))
    }

    @Test func aPickedPictureSurvivesDeletionOfItsTemporaryFile() async throws {
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAEElEQVR4nGP4z8AARAgKABv1Af+Oy8YUAAAAAElFTkSuQmCC")!
        let item = PhotosPickerItem(PickedMedia(contentTypes: [.png]) {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("photo.png")
            try png.write(to: file)
            return (file, true)
        })
        let image = try #require(await item.loadTransferable(type: Image.self))
        guard case .platform(let platform) = image.source else { Issue.record("no picture"); return }
        #expect(platform.size == CGSize(width: 3, height: 2))
        #expect(try await Copies().item(.mpeg4Movie).loadTransferable(type: Image.self) == nil)
    }

    @Test func aTypeThatDoesNotFitGivesNothingAndReadsNothing() async throws {
        let copies = Copies(), item = copies.item(.gif)
        #expect(try await item.loadTransferable(type: String.self) == nil)
        #expect(copies.files.isEmpty)
    }

    @Test func aFileThatCannotBeReadIsAnError() async {
        let item = Copies().item(.gif, error: CocoaError(.fileReadNoPermission))
        await #expect(throws: CocoaError.self) { try await item.loadTransferable(type: Data.self) }
    }

    @Test func aFileOfTheUserStaysWhereItIs() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        try bytes.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let item = PhotosPickerItem(PickedMedia(file: file))
        #expect(item.supportedContentTypes == [.png])
        #expect(try await item.loadTransferable(type: Data.self) == bytes)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aTypeThatNobodyKnowsKeepsItsKind() {
        let film = PickedMedia(file: URL(fileURLWithPath: "/a.nobodyknows"), isVideo: true)
        #expect(film.contentTypes.first?.conforms(to: .movie) == true)
        #expect(PickedMedia(file: URL(fileURLWithPath: "/a.mov")).contentTypes == [.quickTimeMovie])
    }

    #if !canImport(ObjectiveC)
    /// What the file dialog on Windows offers. A Mac has its own table.
    @Test func theKindComesFromTheFileName() {
        for name in ["jpg", "jpeg", "png", "gif", "webp", "bmp", "tif", "tiff", "heic", "heif", "avif", "mp4", "mov", "m4v", "avi", "mkv", "webm", "wmv", "3gp"] {
            let isFilm = ["mp4", "mov", "m4v", "avi", "mkv", "webm", "wmv", "3gp"].contains(name)
            #expect(PickedMedia(file: URL(fileURLWithPath: "/a.\(name)")).contentTypes.first?.conforms(to: isFilm ? .movie : .image) == true, "\(name)")
        }
    }
    #endif

    @Test func filtersAreJoined() {
        #expect(PHPickerFilter.any(of: [.images, .videos]).request == MediaPickerRequest())
        #expect(PHPickerFilter.any(of: [.images]) == .images)
    }

    @Test func directLibraryAccessIsRestricted() {
        #expect(PHPhotoLibrary.authorizationStatus(for: .readWrite) == .restricted)
        #expect(PHPhotoLibrary.authorizationStatus(for: .addOnly) == .restricted)
    }
}

/// Only with Objective-C: elsewhere the runner's main actor is not on the first thread.
#if canImport(ObjectiveC)
@MainActor @Suite struct PhotosPickerViewTests {
    private struct Screen: View {
        @State var item: PhotosPickerItem?
        let chosen: (PhotosPickerItem?) -> Void
        var body: some View {
            PhotosPicker(selection: $item, matching: .images) { Text("pick") }.onChange(of: item) { chosen($1) }
        }
    }

    @Test func aBackendWithoutAPickerShowsItsFileDialog() {
        var chosen: [PhotosPickerItem?] = []
        let host = TestHost(Screen { chosen.append($0) })
        host.tap("pick")
        #expect(host.backend.fileDialogs.map(\.contentTypes) == [["public.image"]] && chosen.isEmpty, "cancelled: the selection stays")
        host.backend.pickedFiles = [URL(fileURLWithPath: "/a.jpg")]
        for _ in 0..<2 { host.tap("pick") }
        #expect(chosen.map { $0?.supportedContentTypes } == [[.jpeg], [.jpeg]], "the same photo again is a new choice")
        #expect(host.backend.fileDialogs.count == 3)
    }

    private struct Several: View {
        @State var items: [PhotosPickerItem] = []
        let changed: ([PhotosPickerItem]) -> Void
        var body: some View {
            PhotosPicker(selection: $items, maxSelectionCount: 2) { Text("pick") }
                .onChange(of: items) { changed($1) }
        }
    }

    @Test func aFileDialogReceivesTheMultiSelectionRequestAndEnforcesTheLimit() {
        var chosen: [[UTType]] = []
        let host = TestHost(Several { chosen = $0.map(\.supportedContentTypes) })
        let files = ["/a.png", "/b.jpeg", "/c.gif"].map { URL(fileURLWithPath: $0) }
        host.backend.pickedFiles = files
        host.tap("pick")
        #expect(host.backend.fileDialogs.last?.allowsMultipleSelection == true && chosen.isEmpty)
        host.backend.pickedFiles = Array(files.prefix(2))
        host.tap("pick")
        #expect(chosen == [[.png], [.jpeg]])
    }
}
#endif
