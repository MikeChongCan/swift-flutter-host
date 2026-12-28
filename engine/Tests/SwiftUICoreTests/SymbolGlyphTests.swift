import Testing
@testable import SwiftUISymbols

struct SymbolGlyphTests {
    @Test func aNameFindsItsGlyph() throws {
        let star = try #require(SymbolGlyph.find("star")), filled = try #require(SymbolGlyph.find("star.fill"))
        #expect(star.glyph == SymbolGlyph(text: "star", filled: false) && star.isExact)
        #expect(filled.glyph == SymbolGlyph(text: "star", filled: true) && filled.isExact)
    }

    @Test func aShorterNameStandsInAndSaysSo() throws {
        let found = try #require(SymbolGlyph.find("star.nothing.fill"))
        #expect(found.glyph == SymbolGlyph(text: "star", filled: true) && !found.isExact)
    }

    @Test func actionBadgesDoNotFallBackToTheirBase() throws {
        for (name, expected) in [
            ("calendar.badge.clock", "calendar_clock"), ("link.badge.plus", "add_link"),
            ("person.2.slash", "group_off"), ("person.2.badge.key", "passkey"),
            ("person.crop.circle.badge.minus", "person_remove"), ("pencil.tip.crop.circle", "draw"),
            ("rectangle.stack.badge.plus", "library_add"), ("rectangle.stack.badge.minus", "stack_off"),
            ("star.slash", "star_border"), ("sun.max.trianglebadge.exclamationmark", "brightness_alert"),
        ] {
            let found = try #require(SymbolGlyph.find(name))
            #expect(found.isExact)
            #expect(found.glyph.text == expected)
            #expect(found.glyph != SymbolGlyph.find(String(name.prefix { $0 != "." }))?.glyph)
        }
    }

    @Test func anUnknownNameHasNoGlyph() {
        #expect(SymbolGlyph.find("nothing.like.it") == nil)
        #expect(SymbolGlyph.find("") == nil)
    }
}
