#if !canImport(ObjectiveC)
import Foundation
import UniformTypeIdentifiers
@testable import SwiftUIPortability
import Testing

/// What apps use of Apple's Foundation and Dispatch and the ones here lack.
@Suite(.serialized)
struct FoundationTests {
    @Test func awaitingAnItemSelectsTheValueOverload() async throws {
        let provider = NSItemProvider(object: "plain text")
        let item = try await provider.loadItem(forTypeIdentifier: UTType.text.identifier)
        #expect(item as? String == "plain text")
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
