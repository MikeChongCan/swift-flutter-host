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

    @Test func anUnknownNameHasNoGlyph() {
        #expect(SymbolGlyph.find("nothing.like.it") == nil)
        #expect(SymbolGlyph.find("") == nil)
    }
}
