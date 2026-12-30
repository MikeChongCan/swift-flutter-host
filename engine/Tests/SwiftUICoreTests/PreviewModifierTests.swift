import Foundation
import SwiftUIHeadless
import Testing
import _SwiftUICore

@MainActor
@Suite(.serialized)
struct PreviewModifierTests {
    private struct Fixture: PreviewModifier {
        static var creations = 0

        static func makeSharedContext() async throws -> String {
            creations += 1
            return "Fixture \(creations)"
        }

        func body(content: Content, context: String) -> some View {
            VStack { Text(verbatim: context); content }
        }
    }

    private struct Decoration: PreviewModifier {
        func body(content: Content, context: Void) -> some View {
            VStack { Text("Decoration"); content }
        }
    }

    @Test func sharedContextIsUsedByTwoRenderedPreviews() async throws {
        Fixture.creations = 0
        let store = PreviewContextStore()
        let first = try await store.preview(traits: [.modifier(Fixture()), .modifier(Decoration())]) { Text("First") }
        let second = try await store.preview(traits: [.modifier(Fixture())]) { Text("Second") }
        #expect(Fixture.creations == 1)
        #expect(TestHost(first).texts == ["Decoration", "Fixture 1", "First"])
        #expect(TestHost(second).texts == ["Fixture 1", "Second"])
    }
}
