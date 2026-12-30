import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public enum ShapeRole: Hashable, Sendable { case fill, stroke, separator }

private struct ShapeRoleKey: EnvironmentKey { static let defaultValue = ShapeRole.fill }

extension EnvironmentValues {
    var _shapeRole: ShapeRole {
        get { self[ShapeRoleKey.self] }
        set { self[ShapeRoleKey.self] = newValue }
    }
}

public protocol ShapeView<Content>: View {
    associatedtype Content: Shape
    var shape: Content { get }
}

extension ShapeView {
    public func fill<S: ShapeStyle>(_ content: S = .foreground, style: FillStyle = FillStyle()) -> FillShapeView<Content, S, Self> {
        FillShapeView(shape: shape, style: content, fillStyle: style, background: self)
    }

    public func stroke<S: ShapeStyle>(_ content: S, style: StrokeStyle, antialiased: Bool = true) -> StrokeShapeView<Content, S, Self> {
        StrokeShapeView(shape: shape, style: content, strokeStyle: style, isAntialiased: antialiased, background: self)
    }

    public func stroke<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1, antialiased: Bool = true) -> StrokeShapeView<Content, S, Self> {
        stroke(content, style: StrokeStyle(lineWidth: lineWidth), antialiased: antialiased)
    }
}

extension ShapeView where Content: InsettableShape {
    public func strokeBorder<S: ShapeStyle>(_ content: S = .foreground, style: StrokeStyle, antialiased: Bool = true) -> StrokeBorderShapeView<Content, S, Self> {
        StrokeBorderShapeView(shape: shape, style: content, strokeStyle: style, isAntialiased: antialiased, background: self)
    }

    public func strokeBorder<S: ShapeStyle>(_ content: S = .foreground, lineWidth: CGFloat = 1, antialiased: Bool = true) -> StrokeBorderShapeView<Content, S, Self> {
        strokeBorder(content, style: StrokeStyle(lineWidth: lineWidth), antialiased: antialiased)
    }
}

public struct FillShapeView<Content: Shape, Style: ShapeStyle, Background: View>: ShapeView {
    public var shape: Content
    public var style: Style
    public var fillStyle: FillStyle
    public var background: Background

    public init(shape: Content, style: Style, fillStyle: FillStyle, background: Background) {
        (self.shape, self.style, self.fillStyle, self.background) = (shape, style, fillStyle, background)
    }

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        makeShapeLayer(view, inputs: inputs, background: { $0.background }) {
            _ShapeView(shape: $0.shape, style: $0.style, stroke: nil, fillStyle: $0.fillStyle)
        }
    }
}

public struct StrokeShapeView<Content: Shape, Style: ShapeStyle, Background: View>: ShapeView {
    public var shape: Content
    public var style: Style
    public var strokeStyle: StrokeStyle
    public var isAntialiased: Bool {
        didSet { if !isAntialiased { UnsupportedNotes.shared.add("stroke antialiased: false") } }
    }
    public var background: Background

    public init(shape: Content, style: Style, strokeStyle: StrokeStyle, isAntialiased: Bool, background: Background) {
        (self.shape, self.style, self.strokeStyle) = (shape, style, strokeStyle)
        (self.isAntialiased, self.background) = (isAntialiased, background)
        if !isAntialiased { UnsupportedNotes.shared.add("stroke antialiased: false") }
    }

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        makeShapeLayer(view, inputs: inputs, background: { $0.background }) {
            _ShapeView(shape: $0.shape, style: $0.style, stroke: $0.strokeStyle)
        }
    }
}

public struct StrokeBorderShapeView<Content: InsettableShape, Style: ShapeStyle, Background: View>: ShapeView {
    public var shape: Content
    public var style: Style
    public var strokeStyle: StrokeStyle
    public var isAntialiased: Bool {
        didSet { if !isAntialiased { UnsupportedNotes.shared.add("strokeBorder antialiased: false") } }
    }
    public var background: Background

    public init(shape: Content, style: Style, strokeStyle: StrokeStyle, isAntialiased: Bool, background: Background) {
        (self.shape, self.style, self.strokeStyle) = (shape, style, strokeStyle)
        (self.isAntialiased, self.background) = (isAntialiased, background)
        if !isAntialiased { UnsupportedNotes.shared.add("strokeBorder antialiased: false") }
    }

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        makeShapeLayer(view, inputs: inputs, background: { $0.background }) {
            let inset = $0.shape.inset(by: $0.strokeStyle.lineWidth / 2)
            return _ShapeView(shape: inset, style: $0.style, stroke: $0.strokeStyle)
        }
    }
}

@MainActor
private func makeShapeLayer<Value, S: Shape, Style: ShapeStyle, Background: View>(
    _ view: _GraphValue<Value>, inputs: _ViewInputs,
    background: @escaping (Value) -> Background, layer: @escaping (Value) -> _ShapeView<S, Style>
) -> _ViewOutputs {
    if Background.self == EmptyView.self {
        return _ShapeView<S, Style>._makeView(view: view.project(inputs, layer), inputs: inputs)
    }
    func make<Layer: View>(_ view: _GraphValue<Layer>) -> _ViewOutputs { Layer._makeView(view: view, inputs: inputs) }
    return make(view.project(inputs) { value in layer(value).background { background(value) } })
}
