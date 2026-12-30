import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func speechSpellsOutExactlyTheAnnotatedTextAndNamedControl() throws {
        let host = session(VStack {
            Text(verbatim: "Code ") + Text(verbatim: "A📘B").speechSpellsOutCharacters()
            Button("Units") {}.accessibilityLabel("AB").speechSpellsOutCharacters()
        })
        defer { host.tearDown() }
        let output = frame(host, 100)
        let code = try #require(output.texts.first { $0.value == "Code A📘B" }?.key)
        #expect(output.spelledRanges[code] == [5..<9])
        let button = try #require(output.spoken.values.first { $0.label == "AB" })
        #expect(button.flags & 4 != 0)
        #expect(output.reports.isEmpty)
    }
}
