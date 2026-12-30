import Testing
@testable import FlutterBackend
import _SwiftUICore

@MainActor
struct DrawNumericTests {
    @Test func linearLightGradientConvertsItsMiddleBackToSRGB() {
        let environment = EnvironmentValues()
        guard case .gradient(var gradient) = LinearGradient(colors: [.black, .white], startPoint: .leading, endPoint: .trailing)
            ._resolvePaint(in: environment) else { Issue.record("Expected a gradient paint"); return }
        gradient.linearColor = true
        let middle = gradient.stopsInSRGB.first { $0.location == 0.5 }
        #expect(abs((middle?.color.red ?? 0) - 0.735357) < 0.001)
    }

    @Test func meshPaintCarriesTheGridAndInferredTangents() throws {
        let mesh = MeshGradient(width: 2, height: 2, points: [.init(0, 0), .init(1, 0), .init(0, 1), .init(1, 1)],
                                colors: [.red, .blue, .white, .clear])
        let paint = mesh._resolvePaint(in: EnvironmentValues())
        guard case .mesh(let resolved) = paint else { Issue.record("Expected a mesh paint"); return }
        #expect(resolved.vertices[0].trailingControlPoint == SIMD2<Float>(1.0 / 3, 0))
        #expect(resolved.vertices[0].bottomControlPoint == SIMD2<Float>(0, 1.0 / 3))
        #expect(resolved.vertices[3].position == SIMD2<Float>(1, 1))

        var writer = ByteWriter()
        writer.paint(paint)
        #expect(writer.bytes.prefix(14) == [3, 2, 0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 0])
        #expect(writer.count == 14 + 44 * 4)
    }

    @Test func nanChannelsAreReportedAndEncodeAsZero() {
        var writer = ByteWriter()
        writer.color(Color.Resolved(red: .nan, green: 0.5, blue: .infinity, opacity: .nan))
        #expect(writer.bytes == [255, 128, 0, 0])
        #expect(UnsupportedNotes.shared.take().contains("Color: NaN component"))
    }
}
