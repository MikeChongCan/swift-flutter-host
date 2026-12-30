import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
struct NamedShapeTests {
    @Test func semanticShapeStylesAdaptAndPreserveDifferentPaints() throws {
        var environment = EnvironmentValues()
        environment.interfaceFamily = .phone
        environment.colorScheme = .light
        environment.tint = .green
        let fill: FillShapeStyle = .fill
        let secondary: HierarchicalShapeStyleModifier<FillShapeStyle> = fill.secondary
        #expect(fill._resolveColor(in: environment).opacity > secondary._resolveColor(in: environment).opacity)
        let light = secondary._resolveColor(in: environment)
        #expect(WindowBackgroundShapeStyle()._resolveColor(in: environment) == Color.white.resolve(in: environment))
        #expect(SelectionShapeStyle()._resolveColor(in: environment) == Color.green.resolve(in: environment))
        #expect(LinkShapeStyle()._resolveColor(in: environment) == Color.link.resolve(in: environment))
        environment.colorScheme = .dark
        #expect(secondary._resolveColor(in: environment).opacity > light.opacity)
        #expect(WindowBackgroundShapeStyle()._resolveColor(in: environment) == Color.black.resolve(in: environment))
        let source = LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing)
        guard case let .gradient(gradient) = source.secondary._resolvePaint(in: environment) else {
            Issue.record("The secondary level should keep the gradient's stops")
            return
        }
        #expect(gradient.stops.map(\.location) == [0, 1])
        #expect(gradient.stops.allSatisfy { $0.color.opacity > 0 && $0.color.opacity < 1 })
    }

    @Test func namedShapeViewLayersKeepTheirFillAndStrokeGeometry() throws {
        let fill = FillShapeView(shape: Rectangle(), style: Color.red, fillStyle: FillStyle(), background: EmptyView())
        let outline: StrokeShapeView<Rectangle, Color, FillShapeView<Rectangle, Color, EmptyView>> = fill.stroke(Color.green, lineWidth: 2)
        let border = outline.strokeBorder(Color.blue, style: StrokeStyle(lineWidth: 6, dash: [3, 2]))
        let host = TestHost(border.frame(width: 80, height: 60))
        let layers = host.allViews.compactMap { view -> ResolvedShape? in
            if case .shape(let shape) = view.content { return shape }
            return nil
        }
        #expect(layers.count == 3)
        let filled = try #require(layers.first { $0.fill != nil })
        let centered = try #require(layers.first { $0.lineWidth == 2 })
        let inset = try #require(layers.first { $0.lineWidth == 6 })
        #expect(filled.path.boundingRect == CGRect(x: 0, y: 0, width: 80, height: 60))
        #expect(centered.path.boundingRect == filled.path.boundingRect)
        #expect(inset.path.boundingRect == CGRect(x: 3, y: 3, width: 74, height: 54))
        #expect(inset.strokeStyle?.dash == [3, 2])
    }

    @Test func transformedShapesApplyTheirPathAndAnimateTheirParameters() {
        let rect = CGRect(x: 10, y: 20, width: 40, height: 30)
        var offset: OffsetShape<Rectangle> = Rectangle().offset(CGPoint(x: 3, y: -2))
        #expect(offset.path(in: rect).boundingRect == rect.offsetBy(dx: 3, dy: -2))
        offset.animatableData.second = AnimatablePair(7, 6)
        #expect(offset.path(in: rect).boundingRect == rect.offsetBy(dx: 7, dy: 6))
        #expect(offset.inset(by: 2).path(in: rect).boundingRect == rect.insetBy(dx: 2, dy: 2).offsetBy(dx: 7, dy: 6))
        let scaled: ScaledShape<Rectangle> = Rectangle().scale(x: 2, y: 0.5, anchor: .topLeading)
        #expect(scaled.path(in: rect).boundingRect == CGRect(x: 10, y: 20, width: 80, height: 15))
        let rotated: RotatedShape<Rectangle> = Rectangle().rotation(.degrees(90), anchor: .topLeading)
        let bounds = rotated.path(in: rect).boundingRect
        #expect(abs(bounds.minX + 20) < 0.001 && abs(bounds.minY - 20) < 0.001)
        #expect(abs(bounds.width - 30) < 0.001 && abs(bounds.height - 40) < 0.001)
        let affine: TransformedShape<Rectangle> = Rectangle().transform(CGAffineTransform(translationX: 3, y: 5))
        #expect(affine.path(in: rect).boundingRect == rect.offsetBy(dx: 3, dy: 5))
    }

    @Test func roundedRectangularShapesExposeCornersAndDrawConcentricInsets() throws {
        let size = CGSize(width: 100, height: 60)
        #expect(Rectangle().corners(in: size) == .fixed(0))
        #expect(Capsule().corners(in: size) == .fixed(30))
        #expect(Capsule().corners(in: nil) == .fixed(.infinity))
        let parent = UnevenRoundedRectangle(topLeadingRadius: 25, bottomLeadingRadius: 19, bottomTrailingRadius: 12, topTrailingRadius: 18)
        let corners = try #require(parent.corners(in: size))
        #expect(corners[.topLeading] == .fixed(25))
        #expect(corners[.bottomTrailing] == .fixed(12))
        let child = ConcentricRectangle(corners: .concentric(minimum: .fixed(6)))
        let view = child.fill(.red).padding(8).frame(width: 100, height: 60).containerShape(parent)
        let host = TestHost(view)
        let layer = try #require(host.allViews.compactMap { view -> ResolvedShape? in
            if case .shape(let shape) = view.content { return shape }
            return nil
        }.first)
        let expected = UnevenRoundedRectangle(topLeadingRadius: 17, bottomLeadingRadius: 11, bottomTrailingRadius: 6, topTrailingRadius: 10)
        #expect(layer.path == expected.path(in: CGRect(x: 0, y: 0, width: 84, height: 44)))
    }
}
