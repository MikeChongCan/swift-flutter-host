import Foundation
import Testing
@testable import FlutterBackend
@testable import _SwiftUICore

extension SessionTests {
    @Test func onlyNewContainersCanOmitTheirDefaults() throws {
        let backend = FlutterBackend(measurer: FixedText())
        let node = RenderNode(kind: .platform, path: nil)
        let view = backend.makeView(for: node)
        let first = try #require(backend.takeBatch(session: 7, frame: 10))
        #expect(first.count == Wire.headerLength + 5)
        #expect(Batch(first).operations == [.create])

        func update() throws -> Batch {
            backend.updateContent(of: view, node: node)
            backend.setFrame(of: view, node: node)
            return Batch(try #require(backend.takeBatch(session: 7, frame: 11)))
        }
        node.content = .color(Color.Resolved(red: 1, green: 0, blue: 0))
        node.frame = CGRect(x: 1, y: 2, width: 100, height: 40)
        let shown = try update()
        #expect(shown.kinds[1] == .color)
        #expect(shown.frames[1] == node.frame.size)
        node.content = .empty
        node.frame = .zero
        let cleared = try update()
        #expect(cleared.kinds[1] == .container)
        #expect(cleared.frames[1] == .zero)
        #expect(cleared.origins[1] == .zero)
        // Later headers and operations must not overwrite a pending buffer.
        #expect(Array(first[8..<16]) == [7, 0, 0, 0, 10, 0, 0, 0])
        #expect(Batch(first).operations == [.create])
    }
}
