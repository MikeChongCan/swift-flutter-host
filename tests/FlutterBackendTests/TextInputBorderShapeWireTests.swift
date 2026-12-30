import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func textInputBorderChangesWithoutReplacingTheFocusedField() throws {
        func screen(_ border: TextInputBorderShape) -> some View {
            TextField("Name", text: .constant("Anna")).textInputBorderShape(border)
        }
        let host = session(screen(.capsule))
        defer { host.tearDown() }
        let first = frame(host, 100)
        let field = try #require(first.fields.first)
        #expect(first.fieldBorderShapes[field] == 1)
        #expect(first.fieldLines[field].map { $0 & Wire.FieldFlag.roundedBorder != 0 } == true)
        #expect(first.reports.isEmpty)

        host.handle(.focusGained, node: field, a: 0)
        host.graph.setRootView(screen(.roundedRectangle))
        let changed = frame(host, 101)
        #expect(changed.fieldBorderShapes == [field: 2])
        #expect(changed.fieldCarriesText[field] == false)

        host.graph.setRootView(screen(.automatic))
        let automatic = frame(host, 102)
        #expect(automatic.fields == [field])
        #expect(automatic.fieldBorderShapes.isEmpty)
        #expect(automatic.fieldLines[field].map { $0 & Wire.FieldFlag.roundedBorder == 0 } == true)
    }
}
