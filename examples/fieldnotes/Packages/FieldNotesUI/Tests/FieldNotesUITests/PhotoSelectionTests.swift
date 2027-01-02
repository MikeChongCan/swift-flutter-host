import Testing
@testable import FieldNotesUI

@Suite struct PhotoSelectionTests {
    @Test func saveWaitsForTheLatestSelection() throws {
        var selection = PhotoSelection<String>()
        selection.item = "first"
        let first = try #require(selection.requestID)
        #expect(selection.isLoading)
        selection.item = "second"
        let second = try #require(selection.requestID)
        let stale = selection.finish(first)
        #expect(!stale)
        #expect(selection.isLoading)
        let current = selection.finish(second)
        #expect(current)
        #expect(!selection.isLoading)
        let late = selection.finish(first)
        #expect(!late)
    }

    @Test func removalAndTaskCancellationDiscardLatePhotos() async throws {
        var selection = PhotoSelection<String>()
        selection.item = "removed"
        let removed = try #require(selection.requestID)
        selection.item = nil
        #expect(!selection.isLoading)
        let late = selection.finish(removed)
        #expect(!late)

        selection.item = "cancelled"
        let cancelled = try #require(selection.requestID)
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            let accepted = selection.finish(cancelled)
            #expect(!accepted)
            #expect(!selection.isLoading)
        }.value
    }
}
