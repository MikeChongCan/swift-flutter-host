#if os(Android) || os(Linux) || os(Windows)
import Foundation
#if os(Android)
import CSwiftUIAndroid
#elseif os(Windows)
import CSwiftUIWinUI
#endif
import SwiftUISymbols
import _SwiftUICore

/// `Image(systemName:)` on Android, Linux and Windows (SwiftUIGtk and SwiftUIAndroid link this
/// file): SF Symbols may only
/// be used on Apple platforms, so symbol names resolve to **Material Symbols** (Apache 2.0, a variable font with a fill axis) glyphs,
/// addressed by their ligature names. `SymbolNames.table` maps SF names to Material names;
/// variants (`.fill`, `.circle`, ...) fall back to their base symbol, and unknown names show a
/// placeholder glyph (logged once).
enum SymbolFont {
    typealias Glyph = SymbolGlyph

    static func glyphSize(_ image: ResolvedImage) -> CGFloat { image.symbolSize }

    static func glyph(for image: ResolvedImage) -> Glyph {
        if case .system(let name) = image.source { return glyph(forSystemName: name) }
        return Glyph(text: "image", filled: false)
    }

    nonisolated(unsafe) private static var cache: [String: Glyph] = [:]
    nonisolated(unsafe) private static var warned: Set<String> = []

    static func glyph(forSystemName name: String) -> Glyph {
        if let cached = cache[name] { return cached }
        let glyph = resolve(name)
        cache[name] = glyph
        return glyph
    }

    private static func resolve(_ name: String) -> Glyph {
        if let found = SymbolGlyph.find(name) { return found.glyph }
        if !warned.contains(name) {
            warned.insert(name)
            let message = "SF Symbol '\(name)' has no Material Symbols mapping (SymbolNames.table); showing a placeholder"
            #if os(Android) || os(Windows)
            sui_log(5, message)
            #else
            FileHandle.standardError.write(Data(("SwiftUI: " + message + "\n").utf8))
            #endif
        }
        return Glyph(text: "help", filled: false)
    }
}
#endif
