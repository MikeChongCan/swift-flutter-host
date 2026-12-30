import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func alertShadowsTheCardWithoutCompositingItsEditor() throws {
        let host = session(Color.clear.alert("Rename", isPresented: .constant(true)) {
            TextField("Name", text: .constant(""))
            Button("Save") {}
        })
        defer { host.tearDown() }
        let result = frame(host, 100)
        #expect(result.fields.count == 1)
        #expect(!result.reports.contains("shadow on TextField"))
        let shadow = try #require(result.kinds.first { $0.value == .shadow }?.key)
        let size = try #require(result.frames[shadow])
        #expect(size.width == 280 && size.height > 0)
        #expect(result.shapes.contains { $0.size == size && $0.fill != nil && $0.elements > 8 })
    }
}
