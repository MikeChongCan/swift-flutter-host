import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
struct ContainerCornerAndMaterialTests {
    @Test func cornerOffsetMovesContentAndCanRemeasureIt() throws {
        for fit in [false, true] {
            let host = TestHost(ZStack(alignment: .topLeading) {
                Color.clear.frame(width: 100, height: 60)
                Rectangle().fill(.red).containerCornerOffset(.leading, sizeToFit: fit)
                    .frame(width: 50, height: 20)
            }.containerShape(RoundedRectangle(cornerRadius: 20, style: .circular)), size: CGSize(width: 100, height: 60))
            let view = try #require(host.allViews.first { if case .shape = $0.content { true } else { false } })
            #expect(view.absoluteFrame.minX == 20)
            #expect(view.frame.width == (fit ? 30 : 50))
            #expect(view.frame.height == 20)
        }
    }

    @Test func geometryProxyExposesTheOverlappingCornersAndTheirDirection() {
        let outer = UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 5, bottomTrailingRadius: 3, topTrailingRadius: 12, style: .circular)
        let host = TestHost(ZStack(alignment: .topTrailing) {
            Color.clear.frame(width: 100, height: 60)
            GeometryReader { proxy in
                let corner = proxy.containerCornerInsets.topLeading
                let x = proxy.frame(in: .global).minX
                Text(verbatim: "\(Int(x)): \(Int(corner.width)),\(Int(corner.height))")
            }.frame(width: 35, height: 20).environment(\.layoutDirection, .rightToLeft)
        }.containerShape(outer).environment(\.layoutDirection, .leftToRight), size: CGSize(width: 100, height: 60))
        #expect(host.texts.contains("65: 12,12"))
    }

    @Test func materialAppearanceUsesTheWindowAndPerSurfaceOverrides() {
        var environment = EnvironmentValues()
        environment.appearsActive = false
        let active = Material.regular.surface(in: environment)
        #expect(active.variant & 0x40 == 0)
        #expect(Material.bar.surface(in: environment).variant & 0x40 != 0)
        environment._isWindowMaterial = true
        let followsWindow = Material.regular.surface(in: environment)
        #expect(followsWindow.variant & 0x40 != 0)
        #expect(followsWindow.tint.opacity > active.tint.opacity)
        environment.materialActiveAppearance = .active
        #expect(Material.regular.surface(in: environment).variant == active.variant)
        let override = Material.regular.materialActiveAppearance(.matchWindow)
        #expect(override.surface(in: environment).variant == followsWindow.variant)
        environment.appearsActive = true
        environment.scenePhase = .inactive
        #expect(override.surface(in: environment).variant == followsWindow.variant)
        environment.scenePhase = .active
        #expect(override.surface(in: environment).variant == active.variant)
    }

    @Test func reducedTransparencyMakesMaterialsOpaqueWithoutChangingTheirColor() {
        var environment = EnvironmentValues()
        for scheme in [ColorScheme.light, .dark] {
            environment.colorScheme = scheme
            for material in [Material.ultraThin, .thin, .regular, .thick, .ultraThick, .bar] {
                environment.accessibilityReduceTransparency = false
                let original = material.surface(in: environment).tint
                environment.accessibilityReduceTransparency = true
                let opaque = material.surface(in: environment).tint
                #expect(original.opacity < 1)
                #expect(opaque.opacity == 1)
                #expect(opaque.red == original.red && opaque.green == original.green && opaque.blue == original.blue)
            }
        }
    }

    @Test func canvasKeepsTheRequestedFillDrawingOptions() throws {
        let host = TestHost(Canvas { canvas, _ in
            let shape = Path(CGRect(x: 5, y: 5, width: 40, height: 40))
            canvas.fill(shape, with: .color(.red), style: FillStyle(eoFill: true, antialiased: false))
        })
        let command = try #require(host.allViews.compactMap { view -> [DrawCommand]? in
            if case .drawing(let commands) = view.content { return commands }
            return nil
        }.first?.first)
        guard case .fill(let path, _) = command else { Issue.record("Expected the Canvas fill command"); return }
        #expect(path._usesEvenOddFill && !path._isAntialiased)
    }
}
