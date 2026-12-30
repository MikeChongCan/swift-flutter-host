import Foundation

/// A transition whose target is each symbol, including symbols in a label.
/// The surrounding layout and ordinary text keep their normal presentation.
public struct SymbolEffectTransition: Transition, Sendable {
    private let frame: SymbolTransitionFrame

    public init<T: TransitionSymbolEffect>(effect: T, options: SymbolEffectOptions = .default) {
        frame = SymbolTransitionFrame(effect: effect as? _SymbolEffectValue, options: options)
    }

    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(_SymbolTransitionEndpoint(frame: phase.isIdentity ? nil : frame))
    }
}

extension Transition where Self == SymbolEffectTransition {
    public static var symbolEffect: Self { Self(effect: .automatic) }
    public static func symbolEffect<T: TransitionSymbolEffect>(_ effect: T, options: SymbolEffectOptions = .default) -> Self {
        Self(effect: effect, options: options)
    }
}

struct _SymbolTransitionEndpoint: ViewModifier {
    let frame: SymbolTransitionFrame?

    func body(content: Content) -> some View {
        // Also support Transition.apply(content:phase:) outside the renderer.
        content.transformEnvironment(\._symbolTransition) { scope in
            if frame != nil { scope.hidden = true }
        }
    }
}

/// Interpolate visibility independently of the parent’s opacity. A ghost
/// can start disappearing midway through an appearance.
@_spi(FlutterBackend) public struct SymbolTransitionFrame: Sendable, Equatable {
    public enum Motion: UInt8, Sendable { case fromSmall = 1, fromLarge, draw }
    public enum Grouping: UInt8, Sendable { case whole, byLayer, individually }
    public let motion: Motion
    public let grouping: Grouping
    public internal(set) var visibility: Double = 0
    private let options: SymbolEffectOptions

    init(effect: _SymbolEffectValue?, options: SymbolEffectOptions) {
        self.options = options
        let direction = effect?.options.last { $0 == "up" || $0 == "down" }
        switch effect?.name {
        case "automatic", "appear": motion = direction == "down" ? .fromLarge : .fromSmall
        case "disappear": motion = direction == "up" ? .fromLarge : .fromSmall
        case "drawOn", "drawOff": motion = .draw
        default:
            UnsupportedNotes.shared.add("SymbolEffectTransition: unsupported symbol motion")
            motion = .fromSmall
        }
        switch effect?.options.last(where: { ["byLayer", "wholeSymbol", "individually"].contains($0) }) {
        case "byLayer": grouping = .byLayer
        case "individually": grouping = .individually
        default: grouping = .whole
        }
        if options.repeatsContinuously {
            UnsupportedNotes.shared.add("SymbolEffectTransition: a transition must finish")
        }
        if !options.speed.isFinite || options.speed <= 0 {
            UnsupportedNotes.shared.add("SymbolEffectTransition: speed must be positive and finite")
        }
    }

    func timing(_ animation: Animation) -> Animation {
        var result = animation
        let speed = result.speed * options.speed
        if speed.isFinite, speed > 0 { result = result.speed(speed) }
        if let repeats = options.repeatCount, repeats > 1 {
            result = result.repeatCount(repeats, autoreverses: false)
        }
        return result
    }

    static func interpolate(_ a: Self?, _ b: Self?, _ t: Double) -> Self? {
        guard var frame = b ?? a else { return nil }
        let start = a?.visibility ?? 1
        frame.visibility = min(1, max(0, start + ((b?.visibility ?? 1) - start) * t))
        return frame
    }
}

/// Reserve independent layers at image resolution time so the final frame
/// has exactly the same outline as the animated one.
struct SymbolTransitionScope: Sendable, Hashable {
    var hidden = false
    var draws = false
    var separatesLayers = false

    mutating func include(_ frame: SymbolTransitionFrame?) {
        guard let frame else { return }
        draws = draws || frame.motion == .draw
        separatesLayers = separatesLayers || frame.grouping != .whole
    }
}

private struct SymbolTransitionKey: EnvironmentKey {
    static let defaultValue = SymbolTransitionScope()
}

extension EnvironmentValues {
    var _symbolTransition: SymbolTransitionScope {
        get { self[SymbolTransitionKey.self] }
        set { self[SymbolTransitionKey.self] = newValue }
    }
}
