import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func menuNameAndValueTravelWithItsActivationTarget() throws {
        let host = session(VStack {
            Menu {
                Button("Landscape") {}
            } label: {
                HStack {
                    Text("Orientation")
                    Spacer()
                    Text("Portrait")
                }
            }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .accessibilityLabel("Orientation")
            .accessibilityValue("Portrait")
        })
        defer { host.tearDown() }
        host.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        let batch = Batch(host.takeBatch() ?? [])
        let named = batch.spoken.filter { $0.value.label == "Orientation" }
        #expect(named.count == 1)
        let (id, properties) = try #require(named.first)
        #expect(properties.value == "Portrait")
        #expect(batch.buttons.contains(id))
        host.handle(.primary, node: id, a: 0)
        host.frame(time: 101, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        let opened = Batch(host.takeBatch() ?? [])
        #expect(opened.texts.values.contains("Landscape"))
    }
}
