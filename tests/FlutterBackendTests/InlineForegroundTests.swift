import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func anInlineSymbolAndItsTextKeepTheirForeground() {
        let red = Color(.sRGB, red: 1, green: 0, blue: 0)
        let highlighted = (Text(Image(systemName: "star.fill")) + Text(" Bright")).foregroundColor(red)
        let host = session((highlighted + Text(" Plain")).foregroundColor(.black))
        defer { host.tearDown() }
        let batch = frame(host, 100)
        let key = "\u{FFFC} Bright Plain"
        #expect(batch.reports.isEmpty)
        #expect(batch.textFlags[key] == 0xa0)
        #expect(batch.textColors[key] == 0xff00_0000)
        #expect(batch.decorations[key] == [
            .init(start: 1, end: 8, lines: 0, pattern: 0x81, color: 0xffff_0000)
        ])
    }

    @Test func foregroundAndLineColorsShareUTF16RangesWithWeightAndTracking() {
        let red = Color(.sRGB, red: 1, green: 0, blue: 0)
        let blue = Color(.sRGB, red: 0, green: 0, blue: 1)
        let styled = Text("AB").foregroundColor(red).bold().tracking(1.5).underline(pattern: .dot, color: blue)
        let host = session(Text("😀") + styled + Text("C").foregroundColor(red).strikethrough())
        defer { host.tearDown() }
        let batch = frame(host, 100)
        #expect(batch.reports.isEmpty)
        #expect(batch.decorations["😀ABC"] == [
            .init(start: 2, end: 4, lines: 29, pattern: 1, color: 0xff00_00ff),
            .init(start: 2, end: 4, lines: 0, pattern: 0x80, color: Float(1.5).bitPattern),
            .init(start: 2, end: 4, lines: 0, pattern: 0x81, color: 0xffff_0000),
            .init(start: 4, end: 5, lines: 2, pattern: 0, color: 0xffff_0000),
            .init(start: 4, end: 5, lines: 0, pattern: 0x81, color: 0xffff_0000)
        ])
    }

    @Test func redactionOmitsForegroundRecordsAndUnsupportedPaintsStillReport() {
        let host = session((Text("A") + Text("B").foregroundColor(.red)).redacted(reason: .placeholder))
        defer { host.tearDown() }
        let batch = frame(host, 100)
        #expect(batch.textFlags["••"] == Wire.TextFlag.redacted)
        #expect(batch.decorations.isEmpty)

        let gradient = LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing)
        let mesh = MeshGradient(width: 2, height: 2, points: [.init(0, 0), .init(1, 0), .init(0, 1), .init(1, 1)],
                                colors: [.red, .blue, .white, .clear])
        let first = Text("A") + Text("B").foregroundStyle(gradient)
        let second = Text("A") + Text("B").foregroundStyle(mesh)
        #expect(first.resolve(in: EnvironmentValues()).unsupportedParts.contains("gradient on styled or animated text"))
        #expect(second.resolve(in: EnvironmentValues()).unsupportedParts.contains("custom paint on styled or animated text"))
    }
}
