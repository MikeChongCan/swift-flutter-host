import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

@MainActor
@Suite(.serialized)
struct InlineSymbolTests {
    @Test func unsupportedDecorationVariantsReportTheFallback() {
        let text = Text("Item").underline(color: .red).strikethrough(true, pattern: .dashDot, color: .blue)
        let parts = text.resolve(in: EnvironmentValues()).unsupportedParts
        #expect(parts.contains("different underline and strikethrough styles, using strikethrough for both"))
        #expect(parts.contains("text decoration pattern, using solid"))
    }

    @Test func interpolationUsesUTF16OffsetsAndStandaloneGlyphs() {
        var environment = EnvironmentValues()
        environment.layoutDirection = .rightToLeft
        let text = Text("😀\(Image(systemName: "star.fill"))B").font(.system(size: 17)).resolve(in: environment)
        #expect(text.string == "😀\u{FFFC}B")
        #expect(text.unsupportedParts.isEmpty)
        var writer = ByteWriter()
        writer.text(text)
        // Neither the emoji nor the symbol sets paragraph direction. The
        // first strong character is B, while alignment follows the layout.
        #expect(text.writingDirection == .leftToRight)
        #expect(text.alignmentDirection == .rightToLeft)
        #expect(writer.bytes[17] == Wire.TextFlag.symbols | Wire.TextFlag.typography)
        let payload = Array(writer.bytes.dropFirst(30 + text.string.utf8.count))
        payload.withUnsafeBufferPointer {
            var reader = ByteReader($0)
            let count = reader.u32(), offset = reader.u32(), glyph = reader.string(), filled = reader.bool()
            #expect(count == 1 && offset == 2)
            #expect(glyph == "star" && filled)
        }
    }

    @Test func aWrappedSymbolOnlyRaisesTheLastLinesBaseline() throws {
        // Values returned by the companion Dart test for A, then a filled star.
        final class Lines: TextMeasuring {
            func measure(_ text: [UInt8], width: CGFloat) -> TextSize? {
                let pitch: CGFloat = 17 * 2444 / 2048, ascent: CGFloat = 17 * 1950 / 2048
                let star: CGFloat = 52 / 3
                if width < 0 || width >= 34 {
                    return TextSize(width: 34, height: star + pitch - ascent, firstBaseline: star, lineHeight: pitch, lastBaseline: star)
                }
                return TextSize(width: 22, height: pitch + star + pitch - ascent, firstBaseline: ascent, lineHeight: pitch, lastBaseline: pitch + star)
            }
        }
        let backend = FlutterBackend(measurer: Lines())
        backend.textEnvironment.pixelRatio = 3
        let text = Text("A\(Image(systemName: "star.fill"))").font(.system(size: 17)).resolve(in: EnvironmentValues())
        let single = try #require(backend.textBaselines(text, width: 34))
        #expect(abs(single.first - 52 / 3) < 0.001 && single.first == single.last)
        let wrapped = try #require(backend.textBaselines(text, width: 22))
        #expect(abs(wrapped.first - 49 / 3) < 0.001)
        #expect(abs(wrapped.last - 38) < 0.001)
    }

    @Test func unsupportedRunsAndSymbolsStillReport() {
        func parts(_ text: Text) -> [String] { text.resolve(in: EnvironmentValues()).unsupportedParts }
        #expect(parts(Text(Image(systemName: "nothing.like.it"))).contains("image nothing.like.it"))
        #expect(parts(Text(Image(systemName: "star.nothing"))).contains("image star.nothing, a simpler one is shown"))
        #expect(parts(Text(Image(systemName: "star")) + Text("bold").bold()).isEmpty)
        #expect(parts(Text("prefix") + Text("italic").italic()).contains("styled runs"))
        #expect(parts(Text(Image(systemName: "star", variableValue: 0.5))).contains("variableValue"))
    }
}
