import Foundation

public enum ScrollInputBehavior: Equatable, Sendable { case automatic, enabled, disabled }

public struct ScrollInputKind: Equatable, Sendable {
    private let lookAxes: Axis.Set?
    private init(_ axes: Axis.Set?) { lookAxes = axes }

    public static let handGestureShortcut = Self(nil)
    public static let look = Self([.horizontal, .vertical])
    public static func look(axes: Axis.Set) -> Self { Self(axes) }
}

public struct HandGestureShortcut: Equatable, Sendable {
    private init() {}
    public static let primaryAction = Self()
}

extension View {
    /// These hosts receive neither gaze nor wrist input. In particular, never
    /// disable touch scrolling when asked to disable a different input source.
    public func scrollInputBehavior(_ behavior: ScrollInputBehavior, for input: ScrollInputKind) -> some View {
        _unsupported(behavior == .enabled)
    }

    public func handGestureShortcut(_ shortcut: HandGestureShortcut, isEnabled: Bool = true) -> some View {
        _unsupported(isEnabled)
    }

    public func assistiveAccessNavigationIcon(_ icon: Image) -> some View {
        _unsupported()
    }

    public func assistiveAccessNavigationIcon(systemImage: String) -> some View {
        _unsupported()
    }
}

public enum PencilPreferredAction: Hashable, Sendable {
    case switchEraser, switchPrevious, showColorPalette, showInkAttributes
    case showContextualPalette, runSystemShortcut, ignore
}

public struct PencilHoverPose: Hashable, Sendable {
    public let location: CGPoint
    public let anchor: UnitPoint
    public let zDistance: CGFloat
    public let altitude: Angle
    public let azimuth: Angle
    public let roll: Angle

    @_spi(FlutterBackend) public init(location: CGPoint, anchor: UnitPoint, zDistance: CGFloat,
                                     altitude: Angle, azimuth: Angle, roll: Angle) {
        self.location = location
        self.anchor = anchor
        self.zDistance = zDistance
        self.altitude = altitude
        self.azimuth = azimuth
        self.roll = roll
    }
}

public struct PencilDoubleTapGestureValue: Equatable, Sendable {
    public let hoverPose: PencilHoverPose?
    @_spi(FlutterBackend) public init(hoverPose: PencilHoverPose?) { self.hoverPose = hoverPose }
}

public struct PencilSqueezeGestureValue: Equatable, Sendable {
    public let hoverPose: PencilHoverPose?
    @_spi(FlutterBackend) public init(hoverPose: PencilHoverPose?) { self.hoverPose = hoverPose }
}

public enum PencilSqueezeGesturePhase: Equatable, Sendable {
    case active(PencilSqueezeGestureValue), ended(PencilSqueezeGestureValue), failed
}

private enum DoubleTapPreferenceKey: EnvironmentKey { static let defaultValue: PencilPreferredAction? = nil }
private enum SqueezePreferenceKey: EnvironmentKey { static let defaultValue: PencilPreferredAction? = nil }

extension EnvironmentValues {
    public var preferredPencilDoubleTapAction: PencilPreferredAction {
        get { self[DoubleTapPreferenceKey.self] ?? _noteUnsupported(.ignore) }
        set { self[DoubleTapPreferenceKey.self] = newValue }
    }
    public var preferredPencilSqueezeAction: PencilPreferredAction {
        get { self[SqueezePreferenceKey.self] ?? _noteUnsupported(.ignore) }
        set { self[SqueezePreferenceKey.self] = newValue }
    }
}

// The event source must supply a real stylus gesture. Ordinary taps and
// touches do not provide the same input and never invoke these handlers.
private struct InputHandler: PlatformEffectModifier {
    static var hasActions: Bool { true }
    static var pathComponent: String { "inputHandler" }
    var doubleTap: (@MainActor (PencilDoubleTapGestureValue) -> Void)?
    var squeeze: (@MainActor (PencilSqueezeGesturePhase) -> Void)?
    var tag: String?

    func effect(size: CGSize) -> DisplayEffect { .group }

    func actions(modifier: Attribute<Self>, inputs: _ViewInputs) -> RenderActions {
        var actions = RenderActions()
        let environment = inputs.environment
        if doubleTap != nil {
            actions.pencilDoubleTap = { [weak modifier, weak environment] value in
                guard environment?.value.isEnabled == true else { return }
                modifier?.value.doubleTap?(value)
            }
        }
        if squeeze != nil {
            actions.pencilSqueeze = { [weak modifier, weak environment] phase in
                guard environment?.value.isEnabled == true else { return }
                modifier?.value.squeeze?(phase)
            }
        }
        if tag != nil {
            actions.interactionActivityTag = { [weak modifier] in modifier?.value.tag }
        }
        return actions
    }
}

extension View {
    public func onPencilDoubleTap(perform action: @escaping @MainActor (PencilDoubleTapGestureValue) -> Void) -> some View {
        modifier(InputHandler(doubleTap: action))._needsHostEvent("onPencilDoubleTap")
    }

    public func onPencilSqueeze(perform action: @escaping @MainActor (PencilSqueezeGesturePhase) -> Void) -> some View {
        modifier(InputHandler(squeeze: action))._needsHostEvent("onPencilSqueeze")
    }

    public func interactionActivityTrackingTag(_ tag: String) -> some View {
        modifier(InputHandler(tag: tag))._needsHostEvent("interactionActivityTrackingTag")
    }
}
