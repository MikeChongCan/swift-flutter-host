import Foundation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor
struct ResolvedStyleTests {
    @Test func fontResolutionKeepsLateScalingAndExplicitOverrides() {
        var environment = EnvironmentValues()
        let normal = environment.fontResolutionContext
        environment.dynamicTypeSize = .accessibility3
        let large = environment.fontResolutionContext
        #expect(normal != large && large.debugDescription.contains("accessibility3"))
        let font = Font.body.scaled(by: 2)
        #expect(font.resolve(in: large).pointSize == Font.body.resolve(in: large).pointSize * 2)
        #expect(font.resolve(in: large).pointSize > font.resolve(in: normal).pointSize)
        #expect(font.pointSize(14).scaled(by: 1.5).resolve(in: large).pointSize == 21)
        let styled = Font.default.bold(true).italic(true).monospaced(true).smallCaps(true)
        let r = styled.resolve(in: normal)
        #expect(r.isBold && r.isItalic && r.isMonospaced && r.isSmallCaps)
        let plain = styled.bold(false).italic(false).monospaced(false).smallCaps(false).resolve(in: normal)
        #expect(!plain.isBold && !plain.isItalic && !plain.isMonospaced && !plain.isSmallCaps)
        #expect(font.lowercaseSmallCaps(true).resolve(in: normal).isLowercaseSmallCaps)
        #expect(!font.uppercaseSmallCaps(true).resolve(in: normal).isLowercaseSmallCaps)
        #expect(font.uppercaseSmallCaps(true).resolve(in: normal).isUppercaseSmallCaps)
        #expect(Text("Under").underline(true, color: .red).resolve(in: environment).underline)
        #expect(Text.TruncationMode.middle == TruncationMode.middle && Text.Scale.secondary == TextScale.secondary)
        #expect(CoordinateSpace.local.isLocal && CoordinateSpace.global.isGlobal && !CoordinateSpace.named("box").isGlobal)
    }

    @Test func extendedLinearComponentsAndDynamicHeadroom() throws {
        let c = Color.Resolved(colorSpace: .sRGBLinear, red: 0.5, green: -0.25, blue: 2, opacity: 0.8)
        #expect(abs(c.linearRed - 0.5) < 0.00001 && abs(c.linearGreen + 0.25) < 0.00001)
        #expect(abs(c.linearBlue - 2) < 0.00001 && c.blue > 1 && c.green < 0)
        var env = EnvironmentValues()
        let adjusted = Color(light: .black, dark: Color(c)).headroom(2).exposureAdjust(1).opacity(0.5)
        #expect(adjusted.resolveHDR(in: env).linearRed == 0)
        env.colorScheme = .dark
        var hdr = adjusted.resolveHDR(in: env)
        #expect(abs(hdr.linearRed - 1) < 0.00001 && abs(hdr.linearGreen + 0.5) < 0.00001)
        #expect(abs(hdr.linearBlue - 4) < 0.00001 && hdr.opacity == 0.4 && hdr.headroom == 4)
        #expect(hdr.description.contains("headroom") && c.description.contains("sRGB"))
        let data = try JSONEncoder().encode(hdr)
        #expect(try JSONDecoder().decode(Color.ResolvedHDR.self, from: data) == hdr)
        hdr.animatableData = hdr.animatableData.scaled(by: 0.5)
        #expect(abs(hdr.linearBlue - 2) < 0.00001 && hdr.headroom == 2)
        #expect(adjusted.headroom(nil).resolveHDR(in: env).headroom == nil)
        _ = UnsupportedNotes.shared.take()
        _ = adjusted.resolve(in: env)
        #expect(UnsupportedNotes.shared.take().contains("Color: HDR display output"))
        let extended = Color(cgColor: c.cgColor).resolve(in: env)
        #expect(abs(extended.linearBlue - 2) < 0.0001 && abs(extended.linearGreen + 0.25) < 0.0001)
        let plain = Color.Resolved(red: 0.75, green: 0.2, blue: 0, opacity: 0.5)
        let roundTrip = Color(cgColor: plain.cgColor).resolve(in: env)
        #expect(abs(roundTrip.red - plain.red) < 0.0001 && roundTrip.opacity == 0.5)
    }

    @Test func gradientFactoriesKeepStopsAndInterpolationSpace() throws {
        let stops: [Gradient.Stop] = [.init(color: .black, location: 0.2), .init(color: .white, location: 0.7)]
        let g = Gradient(stops: stops)
        let linear = LinearGradient.linearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
        let radial = RadialGradient.radialGradient(stops: stops, center: .leading, startRadius: 2, endRadius: 19)
        let other = RadialGradient.radialGradient(g, center: .leading, startRadius: 2, endRadius: 19)
        let e = EnvironmentValues()
        #expect(radial._resolvePaint(in: e) == other._resolvePaint(in: e))
        #expect(AnyGradient(g)._resolvePaint(in: e) == linear._resolvePaint(in: e))
        guard case .gradient(let result) = AnyGradient(g).colorSpace(.device)._resolvePaint(in: e) else {
            Issue.record("Expected gradient")
            return
        }
        #expect(result.colorSpace == .device && result.stops.map(\.location) == [0.2, 0.7])
    }

    @Test func canvasBlendModesAndFiltersReachRecordedDraws() throws {
        typealias Mode = GraphicsContext.BlendMode
        let modes: [Mode] = [.normal, .multiply, .screen, .overlay, .darken, .lighten, .colorDodge, .colorBurn,
                             .softLight, .hardLight, .difference, .exclusion, .hue, .saturation, .color, .luminosity,
                             .clear, .copy, .sourceIn, .sourceOut, .sourceAtop, .destinationOver, .destinationIn,
                             .destinationOut, .destinationAtop, .xor, .plusDarker, .plusLighter]
        #expect(modes == (0...27).map { Mode(rawValue: Int32($0)) })
        let recorder = DrawingRecorder(size: CGSize(width: 20, height: 20), services: HeadlessBackend())
        var ctx = GraphicsContext(recorder: recorder, environment: EnvironmentValues())
        ctx.blendMode = .screen
        ctx.environment.colorScheme = .dark
        let color = Color(light: .white, dark: Color(red: 0.125, green: 0.25, blue: 0.75, opacity: 0.5))
        let filters: [GraphicsContext.Filter] = [.brightness(0.25), .contrast(2), .colorInvert(), .saturation(0), .grayscale(1),
                                                .hueRotation(.degrees(90)), .colorMultiply(color), .alphaMultiply(color), .luminanceToAlpha]
        for filter in filters { ctx.addFilter(filter) }
        ctx.fill(Path(CGRect(origin: .zero, size: recorder.size)), with: .color(.red))
        guard case .state(let state) = recorder.commands.first else { Issue.record("No drawing state"); return }
        #expect(state.blendMode == .screen)
        let matrices = state.filters.compactMap { filter -> ColorMatrix? in
            if case .colorMatrix(let m, _, _) = filter { return m }
            return nil
        }
        try #require(matrices.count == filters.count)
        #expect(matrices[0].r5 == 0.25 && matrices[1].g5 == -0.5)
        #expect(matrices[2].b3 == -1 && matrices[2].b5 == 1)
        #expect(matrices[3] == matrices[4] && matrices[3].r1 == matrices[3].b1)
        #expect(abs(matrices[5].r3 - 1) < 0.0001)
        #expect(matrices[6].r1 == 0.125 && matrices[6].a4 == 0.5)
        #expect(matrices[7].r1 == 0 && matrices[7].r5 == 0.125)
        #expect(matrices[8].a4 == 0 && matrices[8].a2 > matrices[8].a1)
        _ = UnsupportedNotes.shared.take()
        ctx.blendMode = .xor
        #expect(ctx.blendMode == .xor && UnsupportedNotes.shared.take().contains("GraphicsContext: unsupported blend mode 25"))
    }
}

extension ResolvedStyleTests {
    @Test func formatterInitializersProduceVerbatimContent() {
        let number = NumberFormatter()
        number.locale = Locale(identifier: "en_US_POSIX")
        number.positivePrefix = "**"
        number.positiveSuffix = "**"
        #expect(Text(NSNumber(value: 12), formatter: number).plainString == "**12**")
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = TimeZone(secondsFromGMT: 0)
        date.dateFormat = "yyyy-MM-dd"
        #expect(Text(Date(timeIntervalSince1970: 0), formatter: date).plainString == "1970-01-01")
    }
}
