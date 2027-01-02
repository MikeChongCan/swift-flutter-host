import Foundation
import Testing
@testable import _SwiftUICore

@MainActor
struct GeometryArithmeticTests {
    @Test func anglesKeepRadiansDuringArithmetic() throws {
        var angle = Angle()
        angle.degrees = 90
        angle += .degrees(90)
        angle *= 2
        angle /= 4
        angle -= .degrees(180)
        #expect(angle < .zero)
        #expect(angle.magnitude == .pi / 2)
        angle.negate()
        #expect(-angle + angle * 3 / 2 - angle == .degrees(-45))
        try roundTrip(angle)
        try roundTrip(UnitPoint(x: -1, y: 3))
        #expect(UnitPoint() == .zero)
    }

    @Test func insetsAndStylesInterpolateByComponent() {
        var a = EdgeInsets(top: 3, trailing: 4)
        #expect(a.magnitude == 5)
        let b = EdgeInsets(leading: 2, bottom: 6)
        var result = a + b
        result -= a
        result += a
        result *= 4
        result /= 2
        result.negate()
        #expect(result == -(a + b) * 2)
        a.animatableData.interpolate(towards: b.animatableData, amount: 0.5)
        #expect(a == EdgeInsets(top: 1.5, leading: 1, bottom: 3, trailing: 2))
        var stroke = StrokeStyle(dash: [2, 3])
        stroke.animatableData = .init(3, .init(7, 1))
        #expect(stroke == StrokeStyle(lineWidth: 3, miterLimit: 7, dash: [2, 3], dashPhase: 1))
        var corners = RectangleCornerRadii()
        for corner in Edge.Corner.allCases { corners[corner] = CGFloat(corner.rawValue + 1) }
        corners.animatableData = corners.animatableData.interpolated(towards: .zero, amount: 0.5)
        #expect(corners == RectangleCornerRadii(topLeading: 0.5, bottomLeading: 1.5, bottomTrailing: 2, topTrailing: 1))
    }

    @Test func setsAndOrdering() throws {
        let top = Edge.Corner.Set.top
        #expect(top.union(.bottom) == .all)
        #expect(top.intersection(.leading) == .topLeading)
        #expect(top.intersection(.trailing) == .topTrailing)
        #expect(Edge.Corner.Set.all.subtracting(.bottom).subtracting(top) == .none)
        #expect(top.contains(Edge.Corner.topLeading))
        #expect(!top.contains(.bottomLeading))
        #expect(top.debugDescription.contains("topLeading"))
        #expect(HorizontalEdge.Set.all.subtracting(.leading) == .trailing)
        #expect(HorizontalEdge.Set(.leading).rawValue == 1)
        #expect(VerticalEdge.allCases == [.top, .bottom])
        #expect(Axis.vertical.description == "vertical")
        #expect(ControlSize.mini < .small && ControlSize.large < .extraLarge)
        #expect(ScenePhase.background < .inactive && ScenePhase.inactive < .active)
        #expect(LayoutDirection.allCases == [.leftToRight, .rightToLeft])
        #expect(TextAlignment.allCases == [.leading, .center, .trailing])
        #expect(ContentMode.allCases == [.fit, .fill])
        #expect(Visibility.allCases == [.automatic, .visible, .hidden])
        #expect(ColorSchemeContrast.allCases == [.standard, .increased])
        #expect(Image.Orientation.allCases.count == 8)
        try roundTrip(HorizontalDirection.allCases)
        try roundTrip(VerticalDirection.allCases)
        try roundTrip(HorizontalEdge.allCases)
        try roundTrip(VerticalEdge.allCases)
        try roundTrip(NavigationSplitViewVisibility.detailOnly)
        try roundTrip(Font.TextStyle.allCases)
        try roundTrip(Text.DateStyle.relative)
    }

    private func roundTrip<T: Codable & Equatable>(_ value: T) throws {
        let data = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(T.self, from: data)
        #expect(decoded == value)
    }
}
