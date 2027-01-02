import Foundation
import LocalData
@testable import Notes
import Testing

@Suite(.timeLimit(.minutes(1)))
struct NoteStoreTests {
    private let first = Note(id: 1, text: "Field notes")
    private let changed = Note(id: 1, text: "100%_O'Brien 🦉")

    private func withStore(_ body: (NoteStore, String) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("notes.sqlite").path
        let store = try await openNotes(path: path)
        do {
            try await body(store, path)
        } catch {
            await store.close()
            throw error
        }
        await store.close()
    }

    @Test func snapshotsFollowCommits() async throws {
        try await withStore { store, _ in
            var rows = await store.watch().makeAsyncIterator()
            #expect(try await rows.next() == [])
            try await store.insert(first)
            #expect(try await rows.next() == [first])
            try await store.update(changed)
            #expect(try await rows.next() == [changed])
            try await store.delete(changed)
            #expect(try await rows.next() == [])
        }
    }

    @Test func literalSearchSurvivesReopenAndTracksMatches() async throws {
        try await withStore { store, path in
            try await store.insert(changed)
            try await store.insert(Note(id: 2, text: "100xyO'Brien"))
            await store.close()
            let reopened = try await openNotes(path: path)
            var rows = await reopened.watch(search: "%_O'Brien").makeAsyncIterator()
            #expect(try await rows.next() == [changed])
            try await reopened.update(first)
            #expect(try await rows.next() == [])
            await reopened.close()
        }
    }

    @Test func failedWritesAndClosedQueriesThrow() async throws {
        try await withStore { store, _ in
            try await store.insert(first)
            await #expect(throws: DatabaseError.self) { try await store.insert(first) }
            var rows = await store.watch().makeAsyncIterator()
            #expect(try await rows.next() == [first])
            await store.close()
            await #expect(throws: DatabaseError.self) { try await rows.next() }
        }
    }

    @Test func cancellingAReaderLeavesTheStoreUsable() async throws {
        try await withStore { store, _ in
            let reader = Task {
                var rows = await store.watch().makeAsyncIterator()
                #expect(try await rows.next() == [])
                withUnsafeCurrentTask { $0?.cancel() }
                return try await rows.next()
            }
            #expect(try await reader.value == nil)
            try await store.insert(first)
            var next = await store.watch().makeAsyncIterator()
            #expect(try await next.next() == [first])
        }
    }
}
