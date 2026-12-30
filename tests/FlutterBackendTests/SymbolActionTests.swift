import CHost
import Testing
@testable import FlutterBackend
@testable import _SwiftUICore

extension SessionTests {
    @Test(arguments: [
        ("calendar.badge.clock", "calendar_clock", "calendar.badge.plus"),
        ("link.badge.plus", "add_link", "link"),
        ("pencil.tip.crop.circle", "draw", "hand.draw"),
        ("person.2.badge.key", "passkey", "person.badge.key"),
        ("person.2.slash", "group_off", "person.2"),
        ("person.crop.circle.badge.minus", "person_remove", "person.badge.minus"),
        ("rectangle.stack.badge.minus", "stack_off", "rectangle.stack"),
        ("rectangle.stack.badge.plus", "library_add", "plus.rectangle.on.rectangle"),
        ("star.slash", "star_border", "star"),
        ("sun.max.trianglebadge.exclamationmark", "brightness_alert", "sun.max"),
    ])
    func actionSymbolsKeepTheirGlyphAndUseMeasuredLayout(name: String, glyph: String, reference: String) throws {
        func draw(_ name: String) -> Batch {
            let host = session(Image(systemName: name).font(.system(size: 22, weight: .bold)))
            defer { host.tearDown() }
            return frame(host, 100)
        }
        let result = draw(name)
        #expect(result.reports.isEmpty)
        #expect(result.symbols.first?.glyph == glyph)
        let geometry = try #require(result.symbolGeometry.first)
        #expect(geometry[0] > 0 && geometry[1] > geometry[2] && geometry[2] > 0)
        #expect(geometry[5] > 0 && geometry[6] > 0)
        if sf_symbol_metrics(name, 0, false, 17, nil) < 0 {
            #expect(geometry == draw(reference).symbolGeometry.first)
        }
        #expect(SymbolMetrics.contains(name + ".fill"))
    }

    @Test func unrelatedNamesHaveNoAssumedBounds() {
        #expect(!SymbolMetrics.contains("star.unknown"))
    }
}
