import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Gestures are recognized in the core from raw pointer events delivered by the backend
// (`RenderActions.pointer`), so every platform behaves the same.

/// Information Flutter needs before deciding which pointer stream wins.
public struct TouchRequirements: Equatable, Sendable {
    public struct Hold: Equatable, Sendable {
        public let duration: Double
        public let tolerance: CGFloat
        public var isRepresentable: Bool { Float(duration).isFinite && duration <= 9e12 }
    }

    public var spatial = false
    public var inputKinds: GestureInputKinds = .all
    // A union can accept every device while a child still filters its own contacts.
    private var filtersChildInput = false
    @_spi(FlutterBackend) public var needsInputKind: Bool {
        inputKinds != .all || filtersChildInput || following.contains { $0.needsInputKind }
    }
    public var taps = 0
    public var waitsForMoreTaps = false
    public var drag: CGFloat?
    public var hold: Double?
    public var tolerance: CGFloat = 10
    private var additionalHolds: [Hold] = []
    public var holds: [Hold] {
        guard let hold else { return [] }
        return [Hold(duration: hold, tolerance: tolerance)] + additionalHolds
    }
    public var pinch = false
    public var priority: GesturePriority = .normal
    // Subsequent stages can offer spoken actions without entering the arena yet.
    var following: [TouchRequirements] = []

    enum Action: Sendable { case tap, hold, drag, pinch }

    func supports(_ action: Action) -> Bool {
        switch action {
        case .tap: taps > 0
        case .hold: hold != nil
        case .drag: drag != nil
        case .pinch: pinch
        }
    }

    func combining(_ other: Self) -> Self {
        var result = self
        result.filtersChildInput = needsInputKind || other.needsInputKind
        result.inputKinds.formUnion(other.inputKinds)
        result.taps = max(taps, other.taps)
        result.drag = [drag, other.drag].compactMap { $0 }.min()
        result.waitsForMoreTaps = waitsForMoreTaps || other.waitsForMoreTaps
        let deadlines = (holds + other.holds).sorted { $0.duration < $1.duration }
        if let first = deadlines.first {
            result.hold = first.duration
            result.tolerance = first.tolerance
            result.additionalHolds = Array(deadlines.dropFirst())
        }
        result.pinch = pinch || other.pinch
        result.spatial = spatial || other.spatial
        result.following += other.following
        return result
    }
}

@MainActor
public class _GestureRecognizer {
    enum State { case possible, active, ended, failed }
    var state = State.possible
    var requirements = TouchRequirements()
    var space: CoordinateSpace = .local

    func location(_ event: PointerEvent) -> CGPoint {
        guard space != .local, let origin = event.originInSpace?(space) else { return event.location }
        return CGPoint(x: event.location.x + origin.x, y: event.location.y + origin.y)
    }
    /// Called when the gesture ends or fails (resets `@GestureState`).
    var resetHandlers: [@MainActor () -> Void] = []

    /// Check the source only at contact start. Host deadlines and synthetic
    /// accessibility events need not identify a physical device.
    func accepts(_ event: PointerEvent) -> Bool {
        event.phase != .began || event.spokenAction != nil || !requirements.inputKinds.isDisjoint(with: event.inputKind)
    }

    func handle(_ event: PointerEvent) {}
    func releasePress() {}
    func tapTimeout() {}

    /// Goes on from `previous`, the recognizer of the touch before: every touch gets a recognizer of its own (with
    /// the closures of the latest update), and a double tap takes two.
    func resume(from previous: _GestureRecognizer) {}

    func finish(_ final: State) {
        state = final
        for reset in resetHandlers { reset() }
    }
}

@MainActor
public class _TypedRecognizer<Value>: _GestureRecognizer {
    var changed: [@MainActor (Value) -> Void] = []
    var ended: [@MainActor (Value) -> Void] = []

    func emitChanged(_ value: Value) { for handler in changed { handler(value) } }
    func emitEnded(_ value: Value) {
        for handler in ended { handler(value) }
        finish(.ended)
    }
}

@MainActor @preconcurrency
public protocol Gesture<Value> {
    associatedtype Value
    func _makeRecognizer() -> _TypedRecognizer<Value>
}

// MARK: - Primitive gestures

public struct TapGesture: Gesture {
    public typealias Value = Void
    public var count: Int
    private var inputKinds: GestureInputKinds = .all

    public init(count: Int = 1, inputKinds: GestureInputKinds) {
        self.init(count: count)
        self.inputKinds = inputKinds
    }

    public init(count: Int = 1) { self.count = count }

    public func _makeRecognizer() -> _TypedRecognizer<Void> {
        let recognizer = TapRecognizer(count: count)
        recognizer.requirements.inputKinds = inputKinds
        return recognizer
    }

    final class TapRecognizer: _TapRecognizer<Void> {
        override func value(_ event: PointerEvent) {}
    }
}

/// Counts taps in one place; `value(_:)` makes the gesture's value from the last one.
@MainActor
class _TapRecognizer<Value>: _TypedRecognizer<Value> {
    let count: Int
    private var taps = 0
    private var start: PointerEvent?
    private var lastLocation: CGPoint?
    private var lastTapTime: Double = -1
    private var deferredTap: PointerEvent?
    init(count: Int) { self.count = count; super.init(); requirements.taps = count }

    func value(_ event: PointerEvent) -> Value { fatalError("Overridden") }

    override func resume(from previous: _GestureRecognizer) {
        guard let previous = previous as? _TapRecognizer<Value>, previous.state == .possible else { return }
        taps = previous.taps
        lastTapTime = previous.lastTapTime
        lastLocation = previous.lastLocation
        deferredTap = previous.deferredTap
    }

    override func tapTimeout() {
        guard state == .possible, let deferredTap else { return }
        emitEnded(value(deferredTap))
    }

    override func handle(_ event: PointerEvent) {
        guard accepts(event) else { return finish(.failed) }
        switch event.phase {
        case .began:
            if event.timestamp - lastTapTime > 0.4 || lastLocation.map({ distance($0, event.location) > 10 }) == true {
                taps = 0
                deferredTap = nil
            }
            start = event
        case .moved:
            if event.pinch != nil { return finish(.failed) }
            if let start, distance(start.location, event.location) > 10 { finish(.failed) }
        case .ended:
            guard let start, distance(start.location, event.location) <= 10 else { return finish(.failed) }
            taps += 1
            lastLocation = event.location
            lastTapTime = event.timestamp
            if taps >= count {
                taps = 0
                if event.deferTap {
                    deferredTap = event
                } else {
                    emitEnded(value(event))
                }
            }
        case .cancelled:
            finish(.failed)
        }
    }
}

public struct SpatialTapGesture: Gesture {
    public struct Value: Equatable, Sendable { public var location: CGPoint }
    public var count: Int
    public var coordinateSpace: CoordinateSpace
    private var inputKinds: GestureInputKinds = .all

    public init(count: Int = 1, coordinateSpace: some CoordinateSpaceProtocol = .local, inputKinds: GestureInputKinds) {
        self.init(count: count, coordinateSpace: coordinateSpace.coordinateSpace)
        self.inputKinds = inputKinds
    }

    public init(count: Int = 1, coordinateSpace: CoordinateSpace = .local) {
        self.count = count
        self.coordinateSpace = coordinateSpace
    }

    public func _makeRecognizer() -> _TypedRecognizer<Value> {
        let recognizer = SpatialRecognizer(count: count)
        recognizer.space = coordinateSpace
        recognizer.requirements.inputKinds = inputKinds
        return recognizer
    }

    final class SpatialRecognizer: _TapRecognizer<Value> {
        override func value(_ event: PointerEvent) -> Value { Value(location: location(event)) }
    }
}

public struct LongPressGesture: Gesture {
    public typealias Value = Bool
    public var minimumDuration: Double
    public var maximumDistance: CGFloat

    var pressing: ((Bool) -> Void)?

    private var inputKinds: GestureInputKinds = .all

    public init(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10, inputKinds: GestureInputKinds) {
        self.init(minimumDuration: minimumDuration, maximumDistance: maximumDistance)
        self.inputKinds = inputKinds
    }

    public init(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10) {
        self.minimumDuration = minimumDuration
        self.maximumDistance = maximumDistance
    }

    public func _makeRecognizer() -> _TypedRecognizer<Bool> {
        let recognizer = LongPressRecognizer(duration: minimumDuration, maximumDistance: maximumDistance)
        recognizer.pressing = pressing
        recognizer.requirements.inputKinds = inputKinds
        return recognizer
    }

    final class LongPressRecognizer: _TypedRecognizer<Bool> {
        let duration: Double
        let maximumDistance: CGFloat
        var start: PointerEvent?
        var generation = 0
        var pressing: ((Bool) -> Void)?
        var isPressing = false
        override func finish(_ final: State) {
            super.finish(final)
            if final == .failed || start?.hostTimed != true { releasePress() }
        }
        override func releasePress() {
            if isPressing {
                isPressing = false
                pressing?(false)
            }
        }

        init(duration: Double, maximumDistance: CGFloat) {
            self.duration = duration.isFinite ? max(0, duration) : duration
            self.maximumDistance = maximumDistance
            super.init()
            requirements.hold = self.duration
            requirements.tolerance = maximumDistance
        }

        override func handle(_ event: PointerEvent) {
            guard accepts(event) else { return finish(.failed) }
            switch event.phase {
            case .began:
                start = event
                state = .active
                isPressing = true
                pressing?(true)
                emitChanged(true)
                if event.hostTimed || !duration.isFinite || duration > 9e9 { return }
                generation += 1
                let current = generation
                DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.generation == current, self.state == .active else { return }
                        self.emitEnded(true)
                    }
                }
            case .moved:
                guard let start, state == .active, event.pinch == nil else { return }
                if distance(start.location, event.location) > maximumDistance {
                    generation += 1
                    finish(.failed)
                } else if event.holdDeadline, (event.holdDuration ?? (event.timestamp - start.timestamp)) >= duration {
                    emitEnded(true)
                }
            case .ended:
                if let start, state == .active, event.timestamp - start.timestamp >= duration {
                    emitEnded(true)
                } else if state == .active {
                    generation += 1
                    finish(.failed)
                }
            case .cancelled:
                generation += 1
                finish(.failed)
            }
        }
    }
}

public struct DragGesture: Gesture {
    public struct Value: Equatable, Sendable {
        public var time: Date
        public var location: CGPoint
        public var startLocation: CGPoint
        public var velocity: CGSize
        public var translation: CGSize { CGSize(width: location.x - startLocation.x, height: location.y - startLocation.y) }
        public var predictedEndLocation: CGPoint {
            CGPoint(x: location.x + velocity.width * 0.25, y: location.y + velocity.height * 0.25)
        }
        public var predictedEndTranslation: CGSize {
            CGSize(width: predictedEndLocation.x - startLocation.x, height: predictedEndLocation.y - startLocation.y)
        }
    }

    public var minimumDistance: CGFloat
    public var coordinateSpace: CoordinateSpace

    private var inputKinds: GestureInputKinds = .all

    public init(minimumDistance: CGFloat = 10, coordinateSpace: some CoordinateSpaceProtocol = .local, inputKinds: GestureInputKinds) {
        self.init(minimumDistance: minimumDistance, coordinateSpace: coordinateSpace.coordinateSpace)
        self.inputKinds = inputKinds
    }

    public init(minimumDistance: CGFloat = 10, coordinateSpace: CoordinateSpace = .local) {
        self.minimumDistance = minimumDistance
        self.coordinateSpace = coordinateSpace
    }

    public func _makeRecognizer() -> _TypedRecognizer<Value> {
        let recognizer = DragRecognizer(minimumDistance: minimumDistance)
        recognizer.requirements.drag = max(0, minimumDistance)
        recognizer.space = coordinateSpace
        recognizer.requirements.inputKinds = inputKinds
        return recognizer
    }

    final class DragRecognizer: _TypedRecognizer<Value> {
        let minimumDistance: CGFloat
        var start: PointerEvent?
        var last: PointerEvent?
        var velocity = CGSize.zero

        init(minimumDistance: CGFloat) { self.minimumDistance = minimumDistance }

        private func value(_ event: PointerEvent) -> Value {
            Value(time: Date(), location: location(event), startLocation: start.map(location) ?? location(event), velocity: velocity)
        }

        override func handle(_ event: PointerEvent) {
            guard accepts(event) else { return finish(.failed) }
            switch event.phase {
            case .began:
                start = event
                last = event
                velocity = .zero
                if minimumDistance <= 0 {
                    state = .active
                    emitChanged(value(event))
                }
            case .moved:
                guard let start, !event.holdDeadline, !(event.hostTimed && event.pinch != nil) else { return }
                if let last, event.timestamp > last.timestamp {
                    let dt = event.timestamp - last.timestamp
                    let point = location(event), previous = location(last)
                    velocity = CGSize(width: (point.x - previous.x) / dt, height: (point.y - previous.y) / dt)
                }
                last = event
                if state != .active, distance(start.location, event.location) >= minimumDistance { state = .active }
                if state == .active { emitChanged(value(event)) }
            case .ended:
                if state == .active { emitEnded(value(event)) } else { finish(.failed) }
            case .cancelled:
                finish(.failed)
            }
        }
    }
}

/// Moves the window when dragged (a custom title bar's empty space). The backend runs the
/// platform's own window drag from the mouse-down, so the gesture itself reports nothing.
public struct WindowDragGesture: Gesture {
    public typealias Value = Void
    public init() {}

    public func _makeRecognizer() -> _TypedRecognizer<Void> { WindowDragRecognizer() }

    final class WindowDragRecognizer: _TypedRecognizer<Void> {
        override func handle(_ event: PointerEvent) {
            switch event.phase {
            case .began:
                state = .active
                AppRuntime.performWindowDrag?()
            case .moved: break
            case .ended: emitEnded(())
            case .cancelled: finish(.failed)
            }
        }
    }
}

/// Two fingers spreading or closing. Needs a touch screen whose backend reports `PointerEvent.pinch` (Android); with a
/// pointer it never fires.
public struct MagnifyGesture: Gesture {
    public struct Value: Equatable, Sendable {
        public var magnification: CGFloat
        public var startLocation: CGPoint
        public var startAnchor: UnitPoint
        public var time: Date
        public var velocity: CGFloat
    }
    public var minimumScaleDelta: CGFloat
    private var inputKinds: GestureInputKinds = .all

    public init(minimumScaleDelta: CGFloat = 0.01, inputKinds: GestureInputKinds) {
        self.init(minimumScaleDelta: minimumScaleDelta)
        self.inputKinds = inputKinds
    }

    public init(minimumScaleDelta: CGFloat = 0.01) { self.minimumScaleDelta = minimumScaleDelta }
    public func _makeRecognizer() -> _TypedRecognizer<Value> {
        let minimum = minimumScaleDelta
        let recognizer = _PinchRecognizer<Value>(
            starts: { abs($0.magnification - 1) >= minimum },
            value: { sample in
                Value(magnification: sample.pinch.magnification, startLocation: sample.pinch.startLocation,
                      startAnchor: sample.anchor, time: sample.time, velocity: sample.scaleVelocity)
            })
        recognizer.requirements.inputKinds = inputKinds
        return recognizer
    }
}

/// Two fingers turning around each other; like `MagnifyGesture`, only from a touch screen.
public struct RotateGesture: Gesture {
    public struct Value: Equatable, Sendable {
        public var rotation: Angle
        public var startLocation: CGPoint
        public var startAnchor: UnitPoint
        public var time: Date
        public var velocity: Angle
    }
    public var minimumAngleDelta: Angle
    private var inputKinds: GestureInputKinds = .all

    public init(minimumAngleDelta: Angle = .degrees(1), inputKinds: GestureInputKinds) {
        self.init(minimumAngleDelta: minimumAngleDelta)
        self.inputKinds = inputKinds
    }

    public init(minimumAngleDelta: Angle = .degrees(1)) { self.minimumAngleDelta = minimumAngleDelta }
    public func _makeRecognizer() -> _TypedRecognizer<Value> {
        let minimum = abs(minimumAngleDelta.degrees)
        let recognizer = _PinchRecognizer<Value>(
            starts: { abs($0.degrees) >= minimum },
            value: { sample in
                Value(rotation: .degrees(sample.pinch.degrees), startLocation: sample.pinch.startLocation,
                      startAnchor: sample.anchor, time: sample.time, velocity: .degrees(sample.angularVelocity))
            })
        recognizer.requirements.inputKinds = inputKinds
        return recognizer
    }
}

/// Follows two fingers from their first real movement until one of them lifts.
@MainActor
final class _PinchRecognizer<Value>: _TypedRecognizer<Value> {
    let starts: (PointerEvent.Pinch) -> Bool
    struct Sample {
        let pinch: PointerEvent.Pinch
        let timestamp: Double
        let time: Date
        let anchor: UnitPoint
        let scaleVelocity: CGFloat
        let angularVelocity: Double
    }
    let value: (Sample) -> Value
    private var last: Sample?

    init(starts: @escaping (PointerEvent.Pinch) -> Bool, value: @escaping (Sample) -> Value) {
        self.starts = starts
        self.value = value
        super.init()
        requirements.pinch = true
    }

    override func handle(_ event: PointerEvent) {
        guard accepts(event) else { return finish(.failed) }
        switch event.phase {
        case .began: break
        case .moved:
            if event.holdDeadline { return }
            if let pinch = event.pinch {
                let size = event.gestureSize ?? .zero
                let anchor = last?.anchor ?? UnitPoint(
                    x: size.width > 0 ? pinch.startLocation.x / size.width : 0.5,
                    y: size.height > 0 ? pinch.startLocation.y / size.height : 0.5)
                let dt = event.timestamp - (last?.timestamp ?? event.timestamp)
                let sample = Sample(pinch: pinch, timestamp: event.timestamp, time: Date(), anchor: anchor,
                                    scaleVelocity: dt > 0 ? (pinch.magnification - (last?.pinch.magnification ?? 1)) / dt : 0,
                                    angularVelocity: dt > 0 ? (pinch.degrees - (last?.pinch.degrees ?? 0)) / dt : 0)
                last = sample
                if state != .active {
                    guard starts(pinch) else { return }
                    state = .active
                }
                emitChanged(value(sample))
            } else if state == .active, let last {
                emitEnded(value(last))
            }
        case .ended:
            if state == .active, let last { emitEnded(value(last)) } else { finish(.failed) }
        case .cancelled: finish(.failed)
        }
    }
}

@MainActor
private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
}

// MARK: - Combinators

public struct _ChangedGesture<Base: Gesture>: Gesture {
    let base: Base
    let action: @MainActor (Base.Value) -> Void
    public func _makeRecognizer() -> _TypedRecognizer<Base.Value> {
        let recognizer = base._makeRecognizer()
        recognizer.changed.append(action)
        return recognizer
    }
}

public struct _EndedGesture<Base: Gesture>: Gesture {
    let base: Base
    let action: @MainActor (Base.Value) -> Void
    public func _makeRecognizer() -> _TypedRecognizer<Base.Value> {
        let recognizer = base._makeRecognizer()
        recognizer.ended.append(action)
        return recognizer
    }
}

public struct _MapGesture<Base: Gesture, Value>: Gesture {
    let base: Base
    let transform: @MainActor (Base.Value) -> Value
    public func _makeRecognizer() -> _TypedRecognizer<Value> {
        let inner = base._makeRecognizer()
        let outer = _ForwardingRecognizer<Value>(inner: inner)
        inner.changed.append { [unowned outer] in outer.emitChanged(transform($0)) }
        inner.ended.append { [unowned outer] in outer.emitEnded(transform($0)) }
        return outer
    }
}

/// Delivers events to `inner` and mirrors its state.
@MainActor
final class _ForwardingRecognizer<Value>: _TypedRecognizer<Value> {
    let inner: _GestureRecognizer
    override func releasePress() { inner.releasePress() }
    override func tapTimeout() { inner.tapTimeout() }
    init(inner: _GestureRecognizer) { self.inner = inner; super.init(); requirements = inner.requirements }
    override func handle(_ event: PointerEvent) {
        inner.handle(event)
        if inner.state == .active { state = .active }
        if inner.state == .failed, state != .failed { finish(.failed) }
    }
    override func resume(from previous: _GestureRecognizer) {
        if let previous = previous as? _ForwardingRecognizer<Value> { inner.resume(from: previous.inner) }
    }
}

public typealias _UpdatingGesture<Base: Gesture, State> = GestureStateGesture<Base, State>

public struct GestureStateGesture<Base: Gesture, State>: Gesture {
    public var base: Base
    public var state: GestureState<State>
    public var body: @MainActor (Base.Value, inout State, inout Transaction) -> Void

    public init(base: Base, state: GestureState<State>,
                body: @escaping @MainActor (Base.Value, inout State, inout Transaction) -> Void) {
        self.base = base
        self.state = state
        self.body = body
    }

    public func _makeRecognizer() -> _TypedRecognizer<Base.Value> {
        let recognizer = base._makeRecognizer()
        let gestureState = state
        let update = body
        recognizer.changed.append { value in
            var current = gestureState.wrappedValue
            var transaction = Transaction()
            update(value, &current, &transaction)
            withTransaction(transaction) { gestureState.set(current) }
        }
        recognizer.resetHandlers.append { gestureState.reset() }
        return recognizer
    }
}

public struct SimultaneousGesture<First: Gesture, Second: Gesture>: Gesture {
    public struct Value { public var first: First.Value?; public var second: Second.Value? }
    public let first: First
    public let second: Second

    public init(_ first: First, _ second: Second) {
        self.first = first
        self.second = second
    }

    public func _makeRecognizer() -> _TypedRecognizer<Value> {
        let a = first._makeRecognizer()
        let b = second._makeRecognizer()
        let combined = _MultiRecognizer<Value>(children: [a, b])
        var latest = Value(first: nil, second: nil)
        a.changed.append { [unowned combined] in latest.first = $0; combined.emitChanged(latest) }
        b.changed.append { [unowned combined] in latest.second = $0; combined.emitChanged(latest) }
        a.ended.append { [unowned combined] in latest.first = $0; combined.completion = latest }
        b.ended.append { [unowned combined] in latest.second = $0; combined.completion = latest }
        return combined
    }
}

public struct SequenceGesture<First: Gesture, Second: Gesture>: Gesture {
    public enum Value { case first(First.Value), second(First.Value, Second.Value?) }
    public let first: First
    public let second: Second

    public init(_ first: First, _ second: Second) {
        self.first = first
        self.second = second
    }

    public func _makeRecognizer() -> _TypedRecognizer<Value> {
        let a = first._makeRecognizer()
        let b = second._makeRecognizer()
        let combined = _SequenceRecognizer<Value>(first: a, second: b)
        var firstValue: First.Value?
        a.changed.append { [unowned combined] in combined.emitChanged(.first($0)) }
        a.ended.append { value in firstValue = value }
        b.changed.append { [unowned combined] value in if let firstValue { combined.emitChanged(.second(firstValue, value)) } }
        b.ended.append { [unowned combined] value in if let firstValue { combined.emitEnded(.second(firstValue, value)) } }
        return combined
    }
}

public struct ExclusiveGesture<First: Gesture, Second: Gesture>: Gesture {
    public enum Value { case first(First.Value), second(Second.Value) }
    public let first: First
    public let second: Second

    public init(_ first: First, _ second: Second) {
        self.first = first
        self.second = second
    }

    public func _makeRecognizer() -> _TypedRecognizer<Value> {
        let a = first._makeRecognizer()
        let b = second._makeRecognizer()
        let combined = _MultiRecognizer<Value>(children: [a, b], exclusive: true)
        a.changed.append { [unowned combined] in combined.emitChanged(.first($0)) }
        a.ended.append { [unowned combined] in combined.emitEnded(.first($0)) }
        b.changed.append { [unowned combined] in if a.state != .active { combined.emitChanged(.second($0)) } }
        b.ended.append { [unowned combined] in if a.state != .ended { combined.emitEnded(.second($0)) } }
        return combined
    }
}

@MainActor
final class _MultiRecognizer<Value>: _TypedRecognizer<Value> {
    let children: [_GestureRecognizer]
    let exclusive: Bool
    var completion: Value?
    private var primaryContact: Int64?
    private var defersFallback: Bool {
        exclusive && children[0].requirements.taps > children[1].requirements.taps && children[1].requirements.taps > 0
    }

    override func tapTimeout() {
        guard state == .possible else { return }
        for child in children where child.state == .possible {
            child.tapTimeout()
            if exclusive && child.state == .ended { return }
        }
        completeIfNeeded()
    }
    override func releasePress() { for child in children { child.releasePress() } }
    init(children: [_GestureRecognizer], exclusive: Bool = false) {
        self.children = children
        self.exclusive = exclusive
        super.init()
        requirements = children.dropFirst().reduce(children[0].requirements) { $0.combining($1.requirements) }
        requirements.waitsForMoreTaps = requirements.waitsForMoreTaps || defersFallback
    }
    override func handle(_ event: PointerEvent) {
        if requirements.spatial, event.phase == .began, primaryContact == nil {
            primaryContact = event.contactID
        }
        for child in children where child.state != .failed && child.state != .ended {
            // A drag or tap paired with a spatial gesture follows just the first contact.
            if requirements.spatial, !child.requirements.spatial, let id = event.contactID, id != primaryContact { continue }
            if let action = event.spokenAction, !child.requirements.supports(action) { continue }
            var input = event
            if event.hostTimed, event.phase == .ended, defersFallback,
               child === children[1], children[0].state == .possible {
                input.deferTap = true
            }
            child.handle(input)
            if exclusive, child.state == .ended {
                var cancel = event
                cancel.phase = .cancelled
                cancel.contactID = nil
                for other in children where other !== child && other.state == .active { other.handle(cancel) }
                break
            }
        }
        if requirements.spatial, state != .ended,
           children.contains(where: { $0.requirements.spatial && $0.state == .active }) {
            state = .active
            return
        }
        if event.phase == .cancelled && !requirements.spatial { return finish(.failed) }
        completeIfNeeded(atLift: event.phase == .ended && !requirements.waitsForMoreTaps)
    }

    private func completeIfNeeded(atLift: Bool = false) {
        if children.allSatisfy({ $0.state == .failed }) { return finish(.failed) }
        // One of two gestures ending leaves the other going (a pinch ends when a finger lifts, a drag goes on).
        guard !exclusive, state != .ended, children.contains(where: { $0.state == .ended }) else { return }
        if atLift || children.allSatisfy({ $0.state == .ended || $0.state == .failed }) {
            if let completion { emitEnded(completion) }
        }
    }
    override func resume(from previous: _GestureRecognizer) {
        guard let previous = previous as? _MultiRecognizer<Value> else { return }
        for (child, old) in zip(children, previous.children) { child.resume(from: old) }
    }
}

@MainActor
final class _SequenceRecognizer<Value>: _TypedRecognizer<Value> {
    let first: _GestureRecognizer
    let second: _GestureRecognizer
    private var inputKind: GestureInputKinds = .directTouch
    override func releasePress() { first.releasePress(); second.releasePress() }
    init(first: _GestureRecognizer, second: _GestureRecognizer) {
        self.first = first
        self.second = second
        super.init()
        requirements = first.requirements
        requirements.following.append(second.requirements)
        requirements.waitsForMoreTaps = requirements.waitsForMoreTaps || second.requirements.waitsForMoreTaps
    }
    override func tapTimeout() {
        if first.state == .ended { second.tapTimeout() } else { first.tapTimeout() }
    }
    override func handle(_ event: PointerEvent) {
        if first.state != .ended {
            if event.phase == .began { inputKind = event.inputKind }
            first.handle(event)
            if first.state == .failed { finish(.failed) }
            if first.state == .ended, event.phase != .ended {
                var next = event
                next.phase = .began
                next.inputKind = inputKind
                next.holdDeadline = false
                next.holdDuration = nil
                second.handle(next)
            }
        } else {
            second.handle(event)
            if second.state == .failed { finish(.failed) }
        }
    }
    override func resume(from previous: _GestureRecognizer) {
        guard let previous = previous as? _SequenceRecognizer<Value>, previous.first.state != .ended else { return }
        first.resume(from: previous.first)
    }
}

extension Gesture {
    public func onChanged(_ action: @escaping @MainActor (Value) -> Void) -> _ChangedGesture<Self> { _ChangedGesture(base: self, action: action) }
    public func onEnded(_ action: @escaping @MainActor (Value) -> Void) -> _EndedGesture<Self> { _EndedGesture(base: self, action: action) }
    public func map<T>(_ body: @escaping @MainActor (Value) -> T) -> _MapGesture<Self, T> { _MapGesture(base: self, transform: body) }
    public func updating<State>(_ state: GestureState<State>, body: @escaping @MainActor (Value, inout State, inout Transaction) -> Void) -> GestureStateGesture<Self, State> {
        GestureStateGesture(base: self, state: state, body: body)
    }
    public func simultaneously<Other: Gesture>(with other: Other) -> SimultaneousGesture<Self, Other> { SimultaneousGesture(self, other) }
    public func sequenced<Other: Gesture>(before other: Other) -> SequenceGesture<Self, Other> { SequenceGesture(self, other) }
    public func exclusively<Other: Gesture>(before other: Other) -> ExclusiveGesture<Self, Other> { ExclusiveGesture(self, other) }
}

// MARK: - @GestureState

@propertyWrapper
public struct GestureState<Value>: DynamicProperty {
    let initial: Value
    var location: StoredLocation<Value>?

    private var prepareReset: ((Value, inout Transaction) -> Void)?

    public init(wrappedValue: Value) { initial = wrappedValue }
    public init(initialValue: Value) { initial = initialValue }
    public init(wrappedValue: Value, resetTransaction: Transaction) {
        self.init(wrappedValue: wrappedValue) { _, transaction in transaction = resetTransaction }
    }
    public init(initialValue: Value, resetTransaction: Transaction) {
        self.init(wrappedValue: initialValue, resetTransaction: resetTransaction)
    }
    public init(wrappedValue: Value, reset: @escaping (Value, inout Transaction) -> Void) {
        initial = wrappedValue
        prepareReset = reset
    }
    public init(initialValue: Value, reset: @escaping (Value, inout Transaction) -> Void) {
        self.init(wrappedValue: initialValue, reset: reset)
    }

    public var wrappedValue: Value { location?.get() ?? initial }
    public var projectedValue: GestureState<Value> { self }

    func set(_ value: Value) { location?.set(value, transaction: Transaction.current) }
    func reset() {
        guard let location else { return }
        var transaction = Transaction.current
        prepareReset?(location.get(), &transaction)
        location.set(initial, transaction: transaction)
    }
}

extension GestureState where Value: ExpressibleByNilLiteral {
    public init(resetTransaction: Transaction) {
        self.init(wrappedValue: nil, resetTransaction: resetTransaction)
    }

    public init(reset: @escaping (Value, inout Transaction) -> Void) {
        self.init(wrappedValue: nil, reset: reset)
    }
}

extension GestureState: _DynamicPropertyInstallable {
    mutating func _install(slot: inout AnyObject?, context: DynamicPropertyContext) {
        if let existing = slot as? StoredLocation<Value> {
            location = existing
            return
        }
        let created = StoredLocation(attribute: Attribute(context.subgraph, value: initial))
        slot = created
        location = created
    }
}

extension GestureState: _GraphComparable {
    public nonisolated static func _isIdentical(_ lhs: GestureState, _ rhs: GestureState) -> Bool { true }
}

// MARK: - Attaching gestures

public enum GesturePriority: Sendable { case normal, simultaneous, high }

public struct GestureMask: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let none = GestureMask([])
    public static let gesture = GestureMask(rawValue: 1)
    public static let subviews = GestureMask(rawValue: 2)
    public static let all: GestureMask = [.gesture, .subviews]
}

@MainActor
final class GestureSession {
    var recognizer: _GestureRecognizer?
    var lastPosition = CGPoint.zero
}

public struct _GestureModifier<G: Gesture>: PlatformEffectModifier {
    static var hasActions: Bool { true }
    let gesture: G
    var inputKinds: GestureInputKinds = .all
    var isEnabled = true
    var priority: GesturePriority = .normal
    var isSimultaneousGesture: Bool { priority == .simultaneous }
    static var pathComponent: String { "gesture" }
    func effect(size: CGSize) -> DisplayEffect { isEnabled ? .tapTarget : .group }

    func actions(modifier: Attribute<Self>) -> RenderActions {
        let session = GestureSession()
        var actions = RenderActions()
        actions.touch = { [weak modifier] in
            guard let modifier else { return TouchRequirements() }
            let current = modifier.value
            var requirements = current.gesture._makeRecognizer().requirements
            requirements.priority = current.priority
            requirements.inputKinds.formIntersection(current.inputKinds)
            return requirements
        }
        actions.pointer = { [weak modifier] event in
            guard let modifier else { return }
            AnyAttribute.withoutDependencies {
                if event.tapTimeout { session.recognizer?.tapTimeout(); return }
                defer {
                    if event.phase == .ended || event.phase == .cancelled { session.recognizer?.releasePress() }
                }
                guard event.phase == .cancelled || modifier.value.isEnabled else { return }
                if event.phase == .began, event.spokenAction == nil,
                   modifier.value.inputKinds.intersection(event.inputKind).isEmpty { return }
                // A new contact can join an existing SpatialEventGesture. A
                // regular recognizer still starts afresh for each pointer.
                let joining = event.contactID != nil && session.recognizer?.requirements.spatial == true
                    && session.recognizer?.state == .active
                if (event.phase == .began && !joining) || session.recognizer == nil || session.recognizer?.state == .ended || session.recognizer?.state == .failed {
                    if event.phase != .began { return }
                    let recognizer = modifier.value.gesture._makeRecognizer()
                    if let previous = session.recognizer { recognizer.resume(from: previous) }
                    session.recognizer = recognizer
                }
                var input = event
                if event.holdDeadline {
                    if let duration = event.holdDuration {
                        // The additional deadline carries its duration instead of a point.
                        input.location = session.lastPosition
                        input.holdDuration = session.recognizer?.requirements.holds.first {
                            Double(Float($0.duration)) == duration
                        }?.duration
                        guard input.holdDuration != nil else { return }
                    } else {
                        input.holdDuration = session.recognizer?.requirements.holds.first(where: { $0.isRepresentable })?.duration
                    }
                } else if event.pinch == nil {
                    session.lastPosition = event.location
                }
                session.recognizer?.handle(input)
            }
        }
        return actions
    }
}

extension View {
    public func gesture<G: Gesture>(_ gesture: G, including mask: GestureMask = .all) -> some View {
        modifier(_GestureModifier(gesture: gesture, isEnabled: mask.contains(.gesture)))
            ._unsupported(!mask.contains(.subviews), "GestureMask subview exclusion in gesture")
    }

    public func gesture<G: Gesture>(_ gesture: G, isEnabled: Bool) -> some View {
        modifier(_GestureModifier(gesture: gesture, isEnabled: isEnabled))
    }

    public func gesture<G: Gesture>(_ gesture: G, name: String, isEnabled: Bool = true) -> some View {
        modifier(_GestureModifier(gesture: gesture, isEnabled: isEnabled))
    }

    public func simultaneousGesture<G: Gesture>(_ gesture: G, including mask: GestureMask = .all) -> some View {
        modifier(_GestureModifier(gesture: gesture, isEnabled: mask.contains(.gesture), priority: .simultaneous))
            ._unsupported(!mask.contains(.subviews), "GestureMask subview exclusion in simultaneousGesture")
    }

    public func simultaneousGesture<G: Gesture>(_ gesture: G, isEnabled: Bool) -> some View {
        modifier(_GestureModifier(gesture: gesture, isEnabled: isEnabled, priority: .simultaneous))
    }

    public func simultaneousGesture<G: Gesture>(_ gesture: G, name: String, isEnabled: Bool = true) -> some View {
        modifier(_GestureModifier(gesture: gesture, isEnabled: isEnabled, priority: .simultaneous))
    }

    public func highPriorityGesture<G: Gesture>(_ gesture: G, isEnabled: Bool) -> some View {
        modifier(_GestureModifier(gesture: gesture, isEnabled: isEnabled, priority: .high))
    }

    public func highPriorityGesture<G: Gesture>(_ gesture: G, name: String, isEnabled: Bool = true) -> some View {
        modifier(_GestureModifier(gesture: gesture, isEnabled: isEnabled, priority: .high))
    }

    public func highPriorityGesture<G: Gesture>(_ gesture: G, including mask: GestureMask = .all) -> some View {
        modifier(_GestureModifier(gesture: gesture, isEnabled: mask.contains(.gesture), priority: .high))
            ._unsupported(!mask.contains(.subviews), "GestureMask subview exclusion in highPriorityGesture")
    }

    public func onLongPressGesture(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10, perform action: @escaping @MainActor () -> Void, onPressingChanged: ((Bool) -> Void)? = nil) -> some View {
        var press = LongPressGesture(minimumDuration: minimumDuration, maximumDistance: maximumDistance)
        press.pressing = onPressingChanged
        return gesture(press.onEnded { _ in action() })
    }

    public func onTapGesture(count: Int = 1, coordinateSpace: CoordinateSpace = .local, perform action: @escaping @MainActor (CGPoint) -> Void) -> some View {
        gesture(SpatialTapGesture(count: count, coordinateSpace: coordinateSpace).onEnded { action($0.location) })
    }

    public func onHover(perform action: @escaping @MainActor (Bool) -> Void) -> some View {
        modifier(_HoverModifier(action: action))
    }

    @_disfavoredOverload public func onContinuousHover(coordinateSpace: CoordinateSpace = .local, perform action: @escaping @MainActor (HoverPhase) -> Void) -> some View {
        modifier(_ContinuousHoverModifier(coordinateSpace: coordinateSpace, action: action))
    }

    public func onContinuousHover(coordinateSpace: some CoordinateSpaceProtocol = .local, perform action: @escaping @MainActor (HoverPhase) -> Void) -> some View {
        modifier(_ContinuousHoverModifier(coordinateSpace: coordinateSpace.coordinateSpace, action: action))
    }
}

public enum HoverPhase: Equatable, Sendable {
    case active(CGPoint)
    case ended
}

struct _HoverModifier: PlatformEffectModifier {
    static var hasActions: Bool { true }
    let action: @MainActor (Bool) -> Void
    static var pathComponent: String { "onHover" }
    func effect(size: CGSize) -> DisplayEffect { .opacity(1) }
    func actions(modifier: Attribute<Self>) -> RenderActions {
        var actions = RenderActions()
        actions.hover = { [weak modifier] hovering in
            guard let modifier else { return }
            AnyAttribute.withoutDependencies { modifier.value.action(hovering) }
        }
        return actions
    }
}

/// Reports the pointer location in the requested coordinate space while it hovers the view.
struct _ContinuousHoverModifier: ViewModifier {
    let coordinateSpace: CoordinateSpace
    let action: @MainActor (HoverPhase) -> Void
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "onContinuousHover")
        let geometry = inputs.geometry
        let spaces = inputs.coordinateSpaces
        let source = modifier.attribute
        let content = Attribute<RenderContent>(inputs.subgraph) { .effect(.opacity(1)) }
        var actions = RenderActions()
        actions.hover = { _ in }
        actions.hoverLocation = { [weak source] point in
            guard let source else { return }
            AnyAttribute.withoutDependencies {
                let current = source.value
                guard let point else { return current.action(.ended) }
                let origin = GeometryProxy(geometry: geometry.value, spaces: spaces).frame(in: current.coordinateSpace).origin
                current.action(.active(CGPoint(x: point.x + origin.x, y: point.y + origin.y)))
            }
        }
        let render = inputs.makePlatformNode(content: content, actions: actions)
        var childInputs = inputs
        childInputs.render = render
        return body(childInputs)
    }
}

// MARK: - matchedGeometryEffect

@propertyWrapper
public struct Namespace: DynamicProperty {
    public struct ID: Hashable, Sendable { let value: Int }
    var id: ID?

    public init() {}

    public var wrappedValue: ID { id ?? ID(value: MainActor.assumeIsolated { NamespaceCounter.next() }) }
}

@MainActor
enum NamespaceCounter {
    static var value = 0
    static func next() -> Int {
        value += 1
        return value
    }
}

@MainActor
final class NamespaceBox {
    let id = Namespace.ID(value: NamespaceCounter.next())
}

extension Namespace: _DynamicPropertyInstallable {
    mutating func _install(slot: inout AnyObject?, context: DynamicPropertyContext) {
        let box = (slot as? NamespaceBox) ?? NamespaceBox()
        slot = box
        id = box.id
    }
}

extension Namespace: _GraphComparable {
    public nonisolated static func _isIdentical(_ lhs: Namespace, _ rhs: Namespace) -> Bool { true }
}

public struct MatchedGeometryProperties: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let position = MatchedGeometryProperties(rawValue: 1)
    public static let size = MatchedGeometryProperties(rawValue: 2)
    public static let frame: MatchedGeometryProperties = [.position, .size]
}

public struct _MatchedGeometryModifier: ViewModifier {
    let key: AnyHashable
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let renderer = inputs.host.renderer
        let group = renderer.makeGroup(path: inputs.path)
        group.matchKey = AnyAttribute.withoutDependencies { modifier.attribute.value.key }
        renderer.append(group, to: inputs.render.parent)
        inputs.subgraph.onDestroy { renderer.remove(group) }
        var childInputs = inputs
        childInputs.render = _RenderInputs(parent: group, origin: inputs.render.origin)
        return body(childInputs)
    }
}

struct MatchKey: Hashable {
    let namespace: Namespace.ID
    let id: AnyHashable
}

extension View {
    public func matchedGeometryEffect<ID: Hashable>(id: ID, in namespace: Namespace.ID, properties: MatchedGeometryProperties = .frame, anchor: UnitPoint = .center, isSource: Bool = true) -> some View {
        modifier(_MatchedGeometryModifier(key: AnyHashable(MatchKey(namespace: namespace, id: AnyHashable(id)))))
    }
}

extension SimultaneousGesture.Value: Equatable where First.Value: Equatable, Second.Value: Equatable {}
extension SimultaneousGesture.Value: Hashable where First.Value: Hashable, Second.Value: Hashable {}
extension SimultaneousGesture.Value: Sendable where First.Value: Sendable, Second.Value: Sendable {}
extension SequenceGesture.Value: Equatable where First.Value: Equatable, Second.Value: Equatable {}
extension SequenceGesture.Value: Sendable where First.Value: Sendable, Second.Value: Sendable {}
extension ExclusiveGesture.Value: Equatable where First.Value: Equatable, Second.Value: Equatable {}
extension ExclusiveGesture.Value: Sendable where First.Value: Sendable, Second.Value: Sendable {}
