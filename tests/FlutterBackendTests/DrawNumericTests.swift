import Testing
@testable import FlutterBackend
import _SwiftUICore

@MainActor
struct DrawNumericTests {
    @Test func nanChannelsAreReportedAndEncodeAsZero() {
        var writer = ByteWriter()
        writer.color(Color.Resolved(red: .nan, green: 0.5, blue: .infinity, opacity: .nan))
        #expect(writer.bytes == [255, 128, 0, 0])
        #expect(UnsupportedNotes.shared.take().contains("Color: NaN component"))
    }
}
