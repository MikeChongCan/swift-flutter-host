#if !canImport(ObjectiveC)
import Foundation
import Synchronization
import UniformTypeIdentifiers
@testable import SwiftUIPortability
import Testing

/// What apps use of Apple's Foundation and Dispatch and the ones here lack.
@Suite(.serialized)
struct FoundationTests {
    @Test func awaitingAnItemSelectsTheValueOverload() async throws {
        let provider = NSItemProvider(object: "plain text")
        #expect(provider.hasItemConformingToTypeIdentifier(UTType.text.identifier))
        #expect(provider.hasItemConformingToTypeIdentifier(UTType.data.identifier))
        #expect(!provider.hasItemConformingToTypeIdentifier(UTType.image.identifier))
        let item = try await provider.loadItem(forTypeIdentifier: UTType.text.identifier)
        #expect((item as? NSString).map { $0 as String } == "plain text")
    }

    @Test func aFileProviderReturnsItsURLAndRemovesItsTemporaryCopy() async throws {
        let files = FileManager.default
        let file = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        let bytes = Data("upload snapshot bytes".utf8)
        try bytes.write(to: file)
        defer { try? files.removeItem(at: file) }
        let provider = try #require(NSItemProvider(contentsOf: file))
        let item = try await provider.loadItem(forTypeIdentifier: UTType.url.identifier)
        #expect((item as? NSURL).map { $0 as URL } == file)

        let result = Mutex((url: Optional<URL>.none, valid: false))
        provider.loadFileRepresentation(forTypeIdentifier: UTType.text.identifier) { url, error in
            result.withLock {
                $0 = (url, error == nil && url?.lastPathComponent == file.lastPathComponent
                    && url.flatMap { try? Data(contentsOf: $0) } == bytes)
            }
        }
        let copy = result.withLock { $0 }
        #expect(copy.valid)
        let copyURL = try #require(copy.url)
        #expect(!files.fileExists(atPath: copyURL.path))
    }

    @Test func anItemLoadPropagatesTheProviderError() async {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .all) { finish in
            finish(nil, CocoaError(.fileReadNoPermission))
            return nil
        }
        do {
            _ = try await provider.loadItem(forTypeIdentifier: UTType.text.identifier)
            Issue.record("provider did not return its error")
        } catch {
            #expect((error as? CocoaError)?.code == .fileReadNoPermission)
        }
    }

    @Test func localSnapshotsAndBookmarksKeepTheirFileLifetimes() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try files.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: root.appendingPathComponent("empty"), withIntermediateDirectories: false)
        let file = nested.appendingPathComponent("café.txt")
        let bytes = Data("upload snapshot bytes".utf8)
        try bytes.write(to: file)

        var error: NSError?
        var snapshot: URL?
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: root, options: .forUploading, error: &error) {
            snapshot = $0
            data = try? Data(contentsOf: $0)
        }
        let archive = try #require(data)
        #expect(error == nil && archive.starts(with: [0x50, 0x4b, 3, 4]) && archive.suffix(22).starts(with: [0x50, 0x4b, 5, 6]))
        let prefix = root.lastPathComponent + "/"
        for entry in [Data((prefix + "nested/café.txt").utf8), Data((prefix + "empty/").utf8), bytes] { #expect(archive.range(of: entry) != nil) }
        let archivePath = try #require(snapshot).path
        #expect(!files.fileExists(atPath: archivePath))

        let output = root.appendingPathComponent("copy.txt")
        NSFileCoordinator().coordinate(readingItemAt: file, options: .forUploading, writingItemAt: output, error: &error) {
            snapshot = $0
            try? files.copyItem(at: $0, to: $1)
        }
        let written = try Data(contentsOf: output)
        #expect(error == nil && snapshot != file && written == bytes)
        let snapshotPath = try #require(snapshot).path
        #expect(!files.fileExists(atPath: snapshotPath))

        let bookmark = try file.bookmarkData(options: .minimalBookmark)
        var stale = true
        let restored = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        #expect(restored == file && !stale)
        #expect(file.startAccessingSecurityScopedResource())
        file.stopAccessingSecurityScopedResource()
        try files.removeItem(at: file)
        #expect(!file.startAccessingSecurityScopedResource())
        #expect(throws: CocoaError.self) { try file.bookmarkData(options: .minimalBookmark) }
        #expect(throws: CocoaError.self) { try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) }
        #expect(stale)
        NSFileCoordinator().coordinate(readingItemAt: file, options: .forUploading, error: &error) { _ in
            Issue.record("coordinated upload called its accessor for a missing item")
        }
        #expect(error != nil)
    }
}

// All tests that replace _StringLocalization.lookup must share one serialized suite.
extension LocalizedStringTests {
    private enum Problem: Error, CustomLocalizedStringResourceConvertible {
        case offline, full(Int)
        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .offline: "No connection"
            case .full(let count): "\(count) files are too many"
            }
        }
    }

    @Test func aResourceIsTranslatedWhenItIsShown() {
        let title: LocalizedStringResource = "Add Task", count = 3
        let named = LocalizedStringResource("greeting.key", defaultValue: "Hello \(count)", table: "Other")
        #expect(title.key == "Add Task" && String(localized: title) == "Add Task")
        #expect(String(localized: Problem.full(3).localizedStringResource) == "3 files are too many")
        #expect(String(localized: named) == "Hello 3")
        _StringLocalization.lookup = { _, key, table, _ in
            switch (key, table) {
            case ("Add Task", nil): "Neu"
            case ("%lld files are too many", nil): "%lld Dateien sind zu viel"
            case ("greeting.key", "Other"): "Hallo %lld"
            default: key
            }
        }
        defer { _StringLocalization.lookup = nil }
        #expect(String(localized: title) == "Neu")
        #expect(String(localized: Problem.full(3).localizedStringResource) == "3 Dateien sind zu viel")
        #expect(String(localized: named) == "Hallo 3")
        #expect(String(localized: Problem.offline.localizedStringResource) == "No connection")
        #expect("\(String(localized: title))!" == "Neu!")
    }

    @Test func aResourceOfABundleThatIsNotThereStaysAsItIs() {
        _StringLocalization.lookup = { _, _, _, _ in "wrong" }
        defer { _StringLocalization.lookup = nil }
        #expect(String(localized: LocalizedStringResource("a", bundle: .atURL(URL(fileURLWithPath: "/no/bundle")))) == "a")
    }

    @Test func resourcesWithTheirOwnLocale() {
        #expect(String(localized: LocalizedStringResource("\(0.5, specifier: "%.1f")", locale: Locale(identifier: "de_DE"))) == "0,5")
    }
}

extension FoundationTests {
    @Test func noOtherAppSharesFiles() {
        #expect(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.example") == nil)
    }

    private actor Counter {
        private let queue: DispatchSerialQueue
        private var count = 0
        nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
        init(queue: DispatchSerialQueue) { self.queue = queue }
        func add() -> Int {
            dispatchPrecondition(condition: .onQueue(queue))
            count += 1
            return count
        }
        nonisolated func addNow() -> Int { queue.sync { assumeIsolated { $0.count += 1; return $0.count } } }
    }

    @Test func anActorRunsOnItsQueue() async {
        let counter = Counter(queue: DispatchSerialQueue(label: "test", qos: .utility))
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<500 { group.addTask { _ = await counter.add() } }
        }
        #expect(counter.addNow() == 501)
        #expect(await counter.add() == 502)
    }
}
#endif
