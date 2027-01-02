import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Modifiers that wrap their content in a platform container (opacity, clipping, tap targets,
/// transforms). They never change layout: the content's layout attribute is forwarded as is.
@MainActor
protocol PlatformEffectModifier: ViewModifier where Body == Never {
    static var pathComponent: String { get }
    func effect(size: CGSize) -> DisplayEffect
    func effect(size: CGSize, environment: Attribute<EnvironmentValues>) -> DisplayEffect
    func actions(modifier: Attribute<Self>) -> RenderActions
    func actions(modifier: Attribute<Self>, inputs: _ViewInputs) -> RenderActions
    /// Whether `actions` makes any (they read the modifier's latest value when they fire). No
    /// default: an effect that has actions but says it hasn't would silently lose them.
    static var hasActions: Bool { get }
    /// Whether its pointer action also hears the touches that views inside it take (`simultaneousGesture`).
    var isSimultaneousGesture: Bool { get }
}

extension PlatformEffectModifier {
    func effect(size: CGSize, environment: Attribute<EnvironmentValues>) -> DisplayEffect { effect(size: size) }
    func actions(modifier: Attribute<Self>) -> RenderActions { RenderActions() }
    func actions(modifier: Attribute<Self>, inputs: _ViewInputs) -> RenderActions { actions(modifier: modifier) }
    var isSimultaneousGesture: Bool { false }

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        var inputs = inputs.with(path: pathComponent)
        let geometry = inputs.geometry
        let environment = inputs.environment
        // The modifier is read through its projection (the content's own cut-off is enough): an
        // attribute for it is made only for actions.
        let content = Attribute<RenderContent>(inputs.subgraph, isEqual: { $0 == $1 }) {
            .effect(modifier.value.effect(size: geometry.value.size, environment: environment))
        }
        var actions = Self.hasActions ? AnyAttribute.withoutDependencies { modifier.attribute.value.actions(modifier: modifier.attribute, inputs: inputs) } : nil
        // A phone's long press and the screen reader's Show Menu use the same handler.
        let phoneGesture = actions?.touch != nil && AnyAttribute.withoutDependencies { environment.value.interfaceFamily == .phone }
        var requirements: Attribute<TouchRequirements>?
        if phoneGesture, let read = actions?.touch, let pointer = actions?.pointer {
            let current = Attribute<TouchRequirements>(inputs.subgraph, isEqual: { $0 == $1 }) { read() }
            requirements = current
            actions?.touch = { current.value }
            let spaces = inputs.coordinateSpaces
            let inherited = inputs.accessibility.flatMap { $0.isConsumed ? nil : $0.properties }
            let send: @MainActor (PointerEvent) -> Void = { event in
                AnyAttribute.withoutDependencies {
                    var input = event
                    let proxy = GeometryProxy(geometry: geometry.value, spaces: spaces)
                    input.gestureSize = proxy.size
                    input.originInSpace = { proxy.frame(in: $0).origin }
                    pointer(input)
                }
            }
            actions?.pointer = send
            let properties = Attribute<AccessibilityProperties>(inputs.subgraph, isEqual: { $0 == $1 }) {
                var value = inherited?.value ?? AccessibilityProperties()
                value.isDisabled = value.isDisabled || !environment.value.isEnabled
                guard !value.isDisabled, modifier.value.effect(size: geometry.value.size) == .tapTarget else { return value }
                let first = current.value
                let request = first.following.reduce(first) { $0.combining($1) }
                let size = geometry.value.size
                let point = value.activationPoint ?? .center
                let center = value.absoluteActivationPoint ?? CGPoint(x: size.width * point.x, y: size.height * point.y)
                func add(_ kind: AccessibilityActionHandler.Kind, _ action: TouchRequirements.Action,
                         delta: CGSize = .zero, scale: Double? = nil) {
                    guard !value.actions.contains(where: { $0.kind == kind }) else { return }
                    value.actions.append(AccessibilityActionHandler(kind: kind) {
                        let start = Date.timeIntervalSinceReferenceDate
                        let repeats = action == .tap ? request.taps : 1
                        for index in 0..<repeats {
                            var event = PointerEvent(phase: .began, location: center, timestamp: start + Double(index) * 0.1)
                            event.hostTimed = true
                            event.spokenAction = action
                            send(event)
                            event.phase = .moved
                            if action == .hold || (!first.supports(action) && first.hold != nil) {
                                event.holdDeadline = true
                                send(event)
                                event.holdDeadline = false
                            }
                            if delta != .zero || scale != nil {
                                event.location.x += delta.width
                                event.location.y += delta.height
                                event.timestamp += 0.05
                                if let scale { event.pinch = .init(magnification: scale, degrees: scale > 1 ? 15 : -15, startLocation: center) }
                                send(event)
                            }
                            event.phase = .ended
                            send(event)
                        }
                    })
                }
                if request.taps > 0 { add(.standard(.default), .tap) }
                if request.holds.contains(where: { $0.isRepresentable }) { add(.named("Long press"), .hold) }
                if let minimum = request.drag {
                    let step = max(44, minimum)
                    add(.named("Drag right"), .drag, delta: CGSize(width: step, height: 0))
                    add(.named("Drag left"), .drag, delta: CGSize(width: -step, height: 0))
                    add(.named("Drag up"), .drag, delta: CGSize(width: 0, height: -step))
                    add(.named("Drag down"), .drag, delta: CGSize(width: 0, height: step))
                }
                if request.pinch {
                    add(.adjust(.increment), .pinch, scale: 1.25)
                    add(.adjust(.decrement), .pinch, scale: 0.8)
                }
                return value
            }
            inputs.accessibility = AccessibilityAttachment(properties: properties)
            inputs.subgraph.onDestroy {
                pointer(PointerEvent(phase: .cancelled, location: .zero, timestamp: 0))
            }
        }
        if let show = actions?.secondaryClick, AnyAttribute.withoutDependencies({ environment.value.interfaceFamily == .phone }) {
            let inherited = inputs.accessibility.flatMap { $0.isConsumed ? nil : $0.properties }
            let properties = Attribute<AccessibilityProperties>(inputs.subgraph, isEqual: { $0 == $1 }) {
                var value = inherited?.value ?? AccessibilityProperties()
                value.isDisabled = value.isDisabled || !environment.value.isEnabled
                // Leave automatic grouping to the reader, which can see the
                // controls in the rendered label. Preserve explicit grouping.
                if !value.isDisabled && !value.actions.contains(where: { $0.kind == .standard(.showMenu) }) {
                    value.actions.append(AccessibilityActionHandler(kind: .standard(.showMenu)) { show(nil) })
                }
                return value
            }
            inputs.accessibility = AccessibilityAttachment(properties: properties)
        }
        // A tooltip adds a pointer target, not an accessibility element.
        // Forward any outer attachment so it can merge with the control's hint.
        var platformInputs = inputs
        if actions?.toolTip != nil { platformInputs.accessibility = nil }
        let render = platformInputs.makePlatformNode(content: content, actions: actions)
        if let requirements {
            let node = render.parent
            let renderer = inputs.host.renderer
            requirements.onChange = { _ in
                guard node.handle != nil else { return }
                node.needsContent = true
                renderer.update(node, frame: node.targetFrame, content: node.targetContent)
            }
            requirements.isEager = true
        }
        var childInputs = inputs
        childInputs.render = render
        if Self.hasActions, !phoneGesture, AnyAttribute.withoutDependencies({ modifier.attribute.value.isSimultaneousGesture }) {
            let gesture = _RenderNodeRef()
            gesture.node = render.parent
            childInputs.simultaneousGesture = gesture
        }
        return body(childInputs)
    }
}

public struct _OpacityEffect: PlatformEffectModifier, Equatable {
    static var hasActions: Bool { false }
    let opacity: Double
    static var pathComponent: String { "opacity" }
    func effect(size: CGSize) -> DisplayEffect { .opacity(opacity) }
}

/// `allowsHitTesting`: turned off, a content shape nothing is inside of.
struct _HitTestingEffect: PlatformEffectModifier, Equatable {
    static var hasActions: Bool { false }
    let isEnabled: Bool
    static var pathComponent: String { "hitTesting" }
    func effect(size: CGSize) -> DisplayEffect { isEnabled ? .group : .contentShape(Path()) }
}

public struct _ClipEffect<S: Shape>: PlatformEffectModifier {
    static var hasActions: Bool { false }
    let shape: S
    var style = FillStyle()
    static var pathComponent: String { "clip" }
    func effect(size: CGSize) -> DisplayEffect {
        .clip(shape.path(in: CGRect(origin: .zero, size: size)).withClipStyle(style))
    }
    func effect(size: CGSize, environment: Attribute<EnvironmentValues>) -> DisplayEffect {
        let path = shape.path(in: CGRect(origin: .zero, size: size), layoutDirection: environment.value.layoutDirection)
        return .clip(path.withClipStyle(style))
    }
}

extension Path {
    func withClipStyle(_ style: FillStyle) -> Self {
        var path = self
        path._usesEvenOddFill = style.isEOFilled
        path._isAntialiased = style.isAntialiased
        return path
    }

    /// An axis-aligned rectangle can go directly to the scissor clip.
    @_spi(FlutterBackend) public var isRectangularClip: Bool {
        guard elements.count == 5, case .move(let a) = elements[0],
              case .line(let b) = elements[1], case .line(let c) = elements[2],
              case .line(let d) = elements[3], case .closeSubpath = elements[4] else { return false }
        return a.y == b.y && b.x == c.x && c.y == d.y && d.x == a.x
    }
}

public struct _ContentShapeEffect<S: Shape>: PlatformEffectModifier {
    static var hasActions: Bool { false }
    let shape: S
    let eoFill: Bool
    static var pathComponent: String { "contentShape" }
    func effect(size: CGSize) -> DisplayEffect {
        contentShape(shape.path(in: CGRect(origin: .zero, size: size)))
    }
    func effect(size: CGSize, environment: Attribute<EnvironmentValues>) -> DisplayEffect {
        contentShape(shape.path(in: CGRect(origin: .zero, size: size), layoutDirection: environment.value.layoutDirection))
    }
    private func contentShape(_ path: Path) -> DisplayEffect {
        var path = path
        path._usesEvenOddFill = eoFill
        return .contentShape(path)
    }
}

public struct _TransformEffect: PlatformEffectModifier, Equatable {
    static var hasActions: Bool { false }
    let offset: CGSize
    let scale: CGSize
    let rotation: Double
    var anchor = UnitPoint.center
    static var pathComponent: String { "transform" }
    func effect(size: CGSize) -> DisplayEffect { .transform(offset: offset, scale: scale, rotationDegrees: rotation, anchor: anchor) }
}

struct _LayerEffect: ViewModifier {
    typealias Body = Never
    let value: DisplayEffect

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        if !inputs.host.renderer.backend.supportsCompositing {
            let unsupported = modifier.project(inputs) { value -> _UnsupportedModifier in
                switch value.value {
                case .blur(let radius, _): return _UnsupportedModifier(name: radius > 0 ? "blur" : nil)
                default: return _UnsupportedModifier(name: "compositingGroup")
                }
            }
            return _UnsupportedModifier._makeView(modifier: unsupported, inputs: inputs, body: body)
        }
        let layer = modifier.project(inputs) { _Compositor(value: $0.value) }
        return _Compositor._makeView(modifier: layer, inputs: inputs, body: body)
    }
}

private struct _Compositor: PlatformEffectModifier {
    static var hasActions: Bool { false }
    static var pathComponent: String { "layer" }
    let value: DisplayEffect
    func effect(size: CGSize) -> DisplayEffect { value }
}

public struct _ShadowEffect: ViewModifier {
    public typealias Body = Never
    let shadow: Color
    let radius: CGFloat
    let offset: CGSize
    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "shadow")
        let environment = inputs.environment
        let content = Attribute<RenderContent>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let value = modifier.value
            let color = value.shadow.resolve(in: environment.value)
            return .effect(.shadow(ResolvedShadow(color: color, radius: value.radius, offset: value.offset)))
        }
        var children = inputs
        children.render = inputs.makePlatformNode(content: content)
        return body(children)
    }
}

public struct _TapGestureModifier: PlatformEffectModifier {
    static var hasActions: Bool { true }
    let count: Int
    let action: @MainActor () -> Void
    static var pathComponent: String { "onTapGesture" }
    func effect(size: CGSize) -> DisplayEffect { .tapTarget }

    func actions(modifier: Attribute<Self>) -> RenderActions {
        var actions = RenderActions()
        actions.primary = { [weak modifier] in
            guard let modifier else { return }
            let count = AnyAttribute.withoutDependencies { modifier.value.count }
            guard TapCounter.register(ObjectIdentifier(modifier), required: count) else { return }
            AnyAttribute.withoutDependencies { modifier.value.action() }
        }
        return actions
    }
}

/// Counts clicks on a tap target for `onTapGesture(count:)`: the backends report each click, and a double tap is
/// the second within the double-click interval. Kept by target, so an update between the clicks (the first
/// selected a row) doesn't start over.
@MainActor
enum TapCounter {
    static let interval: Double = 0.5
    private static var taps: [ObjectIdentifier: (count: Int, time: Double)] = [:]

    /// Whether this click completes `required` clicks.
    static func register(_ target: ObjectIdentifier, required: Int, now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard required > 1 else { return true }
        taps = taps.filter { now - $0.value.time <= interval }
        let count = (taps[target]?.count ?? 0) + 1
        if count >= required {
            taps[target] = nil
            return true
        }
        taps[target] = (count, now)
        return false
    }
}

extension View {
    public func opacity(_ opacity: Double) -> some View { modifier(_OpacityEffect(opacity: opacity)) }

    public func hidden() -> some View { modifier(_OpacityEffect(opacity: 0)) }

    public func shadow(color: Color = Color(white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some View {
        modifier(_ShadowEffect(shadow: color, radius: radius, offset: CGSize(width: x, height: y)))
    }

    /// Hit testing (taps, hover, ...) uses `shape` instead of the view's bounds.
    public func contentShape<S: Shape>(_ shape: S, eoFill: Bool = false) -> some View {
        modifier(_ContentShapeEffect(shape: shape, eoFill: eoFill))
    }

    /// Only the interaction kind changes hit testing; preview shapes (context menu, drag, hover
    /// and focus effects) are platform decorations.
    @ViewBuilder
    public func contentShape<S: Shape>(_ kind: ContentShapeKinds, _ shape: S, eoFill: Bool = false) -> some View {
        if kind.contains(.interaction) { modifier(_ContentShapeEffect(shape: shape, eoFill: eoFill)) } else { self }
    }

    public func compositingGroup() -> some View { modifier(_LayerEffect(value: .compositingGroup)) }
    public func drawingGroup(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear) -> some View {
        compositingGroup()._unsupported(opaque || colorMode != .nonLinear)
    }

    public func clipped(antialiased: Bool = false) -> some View {
        modifier(_ClipEffect(shape: Rectangle(), style: FillStyle(antialiased: antialiased)))
    }

    public func clipShape<S: Shape>(_ shape: S, style: FillStyle = FillStyle()) -> some View {
        modifier(_ClipEffect(shape: shape, style: style))
    }

    public func cornerRadius(_ radius: CGFloat, antialiased: Bool = true) -> some View {
        modifier(_ClipEffect(shape: RoundedRectangle(cornerRadius: radius), style: FillStyle(antialiased: antialiased)))
    }

    public func scaleEffect(_ scale: CGFloat, anchor: UnitPoint = .center) -> some View {
        modifier(_TransformEffect(offset: .zero, scale: CGSize(width: scale, height: scale), rotation: 0, anchor: anchor))
    }

    public func scaleEffect(_ scale: CGSize, anchor: UnitPoint = .center) -> some View {
        modifier(_TransformEffect(offset: .zero, scale: scale, rotation: 0, anchor: anchor))
    }

    public func scaleEffect(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> some View {
        modifier(_TransformEffect(offset: .zero, scale: CGSize(width: x, height: y), rotation: 0, anchor: anchor))
    }

    public func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> some View {
        modifier(_TransformEffect(offset: .zero, scale: CGSize(width: 1, height: 1), rotation: angle.degrees, anchor: anchor))
    }

    public func onTapGesture(count: Int = 1, perform action: @escaping @MainActor () -> Void) -> some View {
        modifier(_TapGestureModifier(count: count, action: action))
    }

}

/// The kinds of interaction a content shape applies to.
public struct ContentShapeKinds: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let interaction = ContentShapeKinds(rawValue: 1)
    public static let dragPreview = ContentShapeKinds(rawValue: 2)
    public static let contextMenuPreview = ContentShapeKinds(rawValue: 4)
    public static let hoverEffect = ContentShapeKinds(rawValue: 8)
    public static let focusEffect = ContentShapeKinds(rawValue: 16)
    public static let accessibility = ContentShapeKinds(rawValue: 32)
}

public struct FillStyle: Equatable, Sendable {
    public var isEOFilled: Bool
    public var isAntialiased: Bool
    public init(eoFill: Bool = false, antialiased: Bool = true) {
        isEOFilled = eoFill
        isAntialiased = antialiased
    }
}

public struct Angle: Comparable, Codable, Hashable, Sendable {
    public var radians: Double
    public var degrees: Double {
        get { radians * 180 / .pi }
        set { radians = newValue * .pi / 180 }
    }
    public init(radians: Double) { self.radians = radians }
    public init(degrees: Double) { radians = degrees * .pi / 180 }
    public static func degrees(_ value: Double) -> Angle { Angle(degrees: value) }
    public static func radians(_ value: Double) -> Angle { Angle(radians: value) }
    public static let zero = Angle(radians: 0)
}

