import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func listButtonSendsPressAndPaintsTheCellWhileHeld() throws {
        var calls = 0
        let host = session(List {
            Button("Automatic") { calls += 1 }
                .accessibilityLabel("Run task")
                .accessibilityIdentifier("list-task")
            Button("Borderless") {}.buttonStyle(.borderless)
        }.listStyle(.insetGrouped))
        let size = CGSize(width: 393, height: 700)
        host.frame(time: 100, size: size, pixelRatio: 3)
        let first = Batch(try #require(host.takeBatch()))
        let button = try #require(first.spoken.first { $0.value.identifier == "list-task" }?.key)
        let buttonSize = try #require(first.frames[button])
        #expect(buttonSize == CGSize(width: 361, height: 52))
        #expect(first.buttons.count == 2)
        #expect(first.spoken.values.filter { $0.label == "Run task" }.count == 1)
        #expect(first.buttonFlags[button] == Wire.ButtonFlags.enabled | Wire.ButtonFlags.hearsPress)
        let borderless = try #require(first.buttons.first { $0 != button })
        #expect(first.buttonFlags[borderless] == Wire.ButtonFlags.enabled | Wire.ButtonFlags.dims)
        #expect(first.frames[borderless]?.width == 100)

        host.handle(.pressed, node: button, a: 1)
        host.frame(time: 101, size: size, pixelRatio: 3)
        let held = Batch(try #require(host.takeBatch()))
        let highlight = try #require(held.colorValues.first { (held.frames[$0.key] ?? first.frames[$0.key]) == buttonSize })
        #expect(highlight.value == 0xFFD1_D1D6)
        #expect(calls == 0)

        host.handle(.pressed, node: button, a: 0)
        host.frame(time: 102, size: size, pixelRatio: 3)
        let released = Batch(try #require(host.takeBatch()))
        #expect(released.kinds[highlight.key] == .container)
        host.handle(.primary, node: button, a: 0)
        #expect(calls == 1)
    }
}
