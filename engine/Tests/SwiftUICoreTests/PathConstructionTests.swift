import Foundation
import Testing
@testable import _SwiftUICore

@MainActor
struct PathConstructionTests {
    let rect = CGRect(x: 0, y: 0, width: 100, height: 60)

    @Test func appendingPreservesExistingSubpathsAndWinding() {
        var path = Path()
        #expect(path.currentPoint == nil)
        path.addRect(rect)
        path.addRects([rect.insetBy(dx: 10, dy: 10)], transform: .init(translationX: 1, y: 2))
        #expect(path.currentPoint == CGPoint(x: 11, y: 12))
        #expect(path.contains(CGPoint(x: 50, y: 30)))
        #expect(!path.contains(CGPoint(x: 50, y: 30), eoFill: true))
        let offset = CGAffineTransform(translationX: 100, y: 0)
        path.addEllipse(in: rect, transform: offset)
        #expect(path.contains(CGPoint(x: 150, y: 30)))
        var list: [Path.Element] = []
        path.forEach { list.append($0) }
        #expect(list == path.elements)
        let radii = RectangleCornerRadii(topLeading: 18, bottomTrailing: 9)
        let rounded = Path(roundedRect: rect, cornerRadii: radii)
        #expect(!rounded.contains(CGPoint(x: 1, y: 1)))
        #expect(rounded.contains(CGPoint(x: 99, y: 1)))
        #expect(Path(roundedRect: rect, cornerSize: CGSize(width: 9, height: 9)) == Path(roundedRect: rect, cornerRadius: 9))
    }

    @Test func arcsJoinAtTangenciesAndTransformControlPoints() throws {
        var path = Path()
        path.move(to: .zero)
        path.addArc(tangent1End: CGPoint(x: 20, y: 0), tangent2End: CGPoint(x: 20, y: 40), radius: 5)
        let end = try #require(path.currentPoint)
        #expect(abs(end.x - 20) < 0.0001 && abs(end.y - 5) < 0.0001)
        guard case .line(let tangent) = path.elements[1] else { Issue.record("Missing tangent"); return }
        #expect(abs(tangent.x - 15) < 0.0001)
        let matrix = CGAffineTransform(scaleX: 2, y: 3)
        var local = Path(), transformed = Path()
        local.addRelativeArc(center: .zero, radius: 9, startAngle: .zero, delta: .degrees(-90))
        transformed.addArc(center: .zero, radius: 9, startAngle: .zero, endAngle: .degrees(270), clockwise: true, transform: matrix)
        #expect(local.applying(matrix) == transformed)
        #expect(transformed.currentPoint?.y == -27)
    }

    @Test func cornersFollowUniformGroupsWhenTheParentIsAsymmetric() {
        let container = RoundedContainerGeometry(frame: rect, direction: .leftToRight,
            corners: .init(topLeading: 2, topTrailing: 6, bottomLeading: 8, bottomTrailing: 12))
        let insets = RectangleCornerInsets(topLeading: CGSize(width: 10, height: 4), topTrailing: CGSize(width: 1, height: 8),
                                           bottomLeading: .zero, bottomTrailing: .zero)
        #expect(EdgeInsets(top: 2).inset(by: insets, edges: .top) == EdgeInsets(top: 10))
        let geometry = ViewGeometry(origin: .zero, size: rect.size, proposal: .init(rect.size))
        func check(_ shape: ConcentricRectangle, _ tl: CGFloat, _ tr: CGFloat, _ bl: CGFloat, _ br: CGFloat) {
            let expected = UnevenRoundedRectangle(topLeadingRadius: tl, bottomLeadingRadius: bl, bottomTrailingRadius: br, topTrailingRadius: tr)
            #expect(shape.path(in: geometry, direction: .leftToRight, container: container) == expected.path(in: rect))
        }
        check(.init(), 2, 6, 8, 12)
        let uniform = ConcentricRectangle.rect(corners: .concentric, isUniform: true)
        #expect(uniform.path(in: geometry, direction: .leftToRight, container: container) == RoundedRectangle(cornerRadius: 12).path(in: rect))
        check(.rect(topLeadingCorner: 1, topTrailingCorner: 2, bottomLeadingCorner: 3, bottomTrailingCorner: 4), 1, 2, 3, 4)
        check(.rect(uniformTopCorners: .concentric, uniformBottomCorners: .concentric), 6, 6, 12, 12)
        check(.rect(uniformLeadingCorners: .concentric, uniformTrailingCorners: .concentric), 8, 12, 8, 12)
        check(.rect(uniformTopCorners: .concentric, bottomLeadingCorner: 1, bottomTrailingCorner: 2), 6, 6, 1, 2)
        check(.rect(uniformBottomCorners: .concentric, topLeadingCorner: 1, topTrailingCorner: 2), 1, 2, 12, 12)
        check(.rect(uniformLeadingCorners: .concentric, topTrailingCorner: 1, bottomTrailingCorner: 2), 8, 1, 8, 2)
        check(.rect(uniformTrailingCorners: .concentric, topLeadingCorner: 1, bottomLeadingCorner: 2), 1, 12, 2, 12)
    }

    @Test func anchoredShapesAndStrokes() {
        let size = CGSize(width: 30, height: 10)
        #expect(Rectangle().size(size).path(in: rect) == Rectangle().size(width: 30, height: 10).path(in: rect))
        #expect(Rectangle().size(width: 30, height: 10, anchor: .bottomTrailing).path(in: rect).boundingRect.origin == CGPoint(x: 70, y: 50))
        #expect(ButtonBorderShape.buttonBorder.path(in: rect) == Capsule().path(in: rect))
        #expect(ButtonBorderShape.circle.path(in: rect) == Circle().path(in: rect))
        #expect(ButtonBorderShape.roundedRectangle(radius: 8).inset(by: 2).path(in: rect) == RoundedRectangle(cornerRadius: 6).path(in: rect.insetBy(dx: 2, dy: 2)))
        #expect(ContainerRelativeShape.containerRelative.path(in: rect) == Path(rect))
        #expect(UnevenRoundedRectangle.rect(cornerRadii: .init(topLeading: 6)).cornerRadii.topLeading == 6)
        let style = StrokeStyle(lineWidth: 3, dash: [1, 2])
        #expect(Circle().stroke(.red, lineWidth: 3).strokeStyle.lineWidth == 3)
        #expect(Circle().stroke(.blue, style: style).strokeStyle == style)
        #expect(!Circle().strokeBorder(style: style, antialiased: false).isAntialiased)
    }
}

extension PathConstructionTests {
    @Test func pathTextPreservesControlsAndRejectsInvalidOperands() throws {
        let text = "-1 2 m 3.5 4 l 5 6 7 8 q 9 10 11 12 13 14 c h"
        let path = try #require(Path(text))
        #expect(path.elements.count == 5)
        #expect(Path(path.description) == path)
        #expect(path.elements[2] == .quadCurve(to: CGPoint(x: 7, y: 8), control: CGPoint(x: 5, y: 6)))
        for invalid in ["1 m", "2 3 h", "1 2 3", "inf 1 l", "x"] { #expect(Path(invalid) == nil) }
    }

    #if canImport(ObjectiveC)
    @Test func strokedAndNormalizedPathsUseTheirFillGeometry() {
        var line = Path()
        line.move(to: .zero)
        line.addLine(to: CGPoint(x: 30, y: 0))
        let dashed = line.strokedPath(StrokeStyle(lineWidth: 6, dash: [10, 10]))
        #expect(dashed.contains(CGPoint(x: 5, y: 2)))
        #expect(!dashed.contains(CGPoint(x: 15, y: 2)))
        let rounded = line.strokedPath(StrokeStyle(lineWidth: 6, lineCap: .round))
        #expect(rounded.contains(CGPoint(x: -2, y: 0)))
        var nested = Path(rect)
        nested.addRect(rect.insetBy(dx: 10, dy: 10))
        #expect(nested.normalized().contains(CGPoint(x: 20, y: 20)))
        #expect(!nested.normalized(eoFill: true).contains(CGPoint(x: 20, y: 20)))
    }
    #endif
}
