import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A new recognizer is made on every gesture start, just as for the original
/// value. The callbacks and gesture state belong to that recognizer.
public struct AnyGesture<Value>: Gesture {
    private let make: @MainActor () -> _TypedRecognizer<Value>

    public init<G: Gesture>(_ gesture: G) where Value == G.Value {
        make = { gesture._makeRecognizer() }
    }

    public func _makeRecognizer() -> _TypedRecognizer<Value> { make() }
}

public struct GestureInputKinds: OptionSet, Sendable, Hashable {
    public let rawValue: Int8
    public init(rawValue: Int8) { self.rawValue = rawValue }

    public static let directTouch = Self(rawValue: 1)
    public static let indirectTouch = Self(rawValue: 2)
    public static let pencil = Self(rawValue: 4)
    public static let pointer = Self(rawValue: 8)
    public static let all: Self = [.directTouch, .indirectTouch, .pencil, .pointer]
}

public struct SpatialEventCollection: Collection, Equatable, Sendable {
    public struct Event: Identifiable, Hashable, Sendable {
        public struct ID: Hashable, Sendable { let value: Int64 }
        public enum Phase: Hashable, Sendable { case active, ended, cancelled }
        public enum Kind: Hashable, Sendable { case touch, pencil, pointer }

        public struct InputDevicePose: Hashable, Sendable {
            public let altitude: Angle
            public let azimuth: Angle

            @_spi(FlutterBackend) public init(altitude: Angle, azimuth: Angle) {
                self.altitude = altitude
                self.azimuth = azimuth
            }
        }

        public let id: ID
        public let phase: Phase
        public let kind: Kind
        public let location: CGPoint
        public let timestamp: TimeInterval
        public let modifierKeys: EventModifiers
        public let inputDevicePose: InputDevicePose?
    }

    public struct Index: Comparable, Sendable {
        let position: Int
        public static func < (lhs: Index, rhs: Index) -> Bool { lhs.position < rhs.position }
    }

    let events: [Event]
    public var startIndex: Index { Index(position: events.startIndex) }
    public var endIndex: Index { Index(position: events.endIndex) }
    public func index(after index: Index) -> Index { Index(position: events.index(after: index.position)) }
    public subscript(index: Index) -> Event { events[index.position] }
    public subscript(id: Event.ID) -> Event? { events.first { $0.id == id } }
}

public struct SpatialEventGesture: Gesture {
    public typealias Value = SpatialEventCollection
    public var coordinateSpace: CoordinateSpace

    public init(coordinateSpace: some CoordinateSpaceProtocol = .local) {
        self.coordinateSpace = coordinateSpace.coordinateSpace
    }

    public func _makeRecognizer() -> _TypedRecognizer<Value> {
        let recognizer = SpatialRecognizer()
        recognizer.requirements.spatial = true
        recognizer.space = coordinateSpace
        return recognizer
    }
}

private final class SpatialRecognizer: _TypedRecognizer<SpatialEventCollection> {
    typealias Event = SpatialEventCollection.Event
    private var contacts: [Event] = []

    override func handle(_ event: PointerEvent) {
        guard !event.holdDeadline, !event.tapTimeout, event.pinch == nil else { return }
        // A view may be removed with several contacts held. A cancellation
        // without a particular host contact cancels every remaining event.
        if event.phase == .cancelled, event.contactID == nil {
            guard !contacts.isEmpty else { return }
            let cancelled = contacts.map {
                Event(id: $0.id, phase: .cancelled, kind: $0.kind, location: $0.location,
                      timestamp: max(event.timestamp, $0.timestamp), modifierKeys: $0.modifierKeys,
                      inputDevicePose: $0.inputDevicePose)
            }
            contacts.removeAll()
            emitEnded(.init(events: cancelled))
            return
        }

        let id = Event.ID(value: event.contactID ?? 0)
        let index = contacts.firstIndex { $0.id == id }
        guard (event.phase == .began) == (index == nil) else { return }
        let kind: Event.Kind = switch event.inputKind {
        case .pencil: .pencil
        case .pointer: .pointer
        default: .touch
        }
        let phase: Event.Phase = switch event.phase {
        case .began, .moved: .active
        case .ended: .ended
        case .cancelled: .cancelled
        }
        let sample = Event(id: id, phase: phase, kind: kind, location: location(event), timestamp: event.timestamp,
                           modifierKeys: event.modifierKeys, inputDevicePose: event.inputDevicePose)
        if let index { contacts[index] = sample } else { contacts.append(sample) }
        let snapshot = SpatialEventCollection(events: contacts)
        if phase != .active, let index { contacts.remove(at: index) }
        if contacts.isEmpty {
            emitEnded(snapshot)
        } else {
            state = .active
            emitChanged(snapshot)
        }
    }
}

extension View {
    public func onTapGesture(count: Int = 1, coordinateSpace: some CoordinateSpaceProtocol = .local,
                             inputKinds: GestureInputKinds, perform action: @escaping @MainActor (CGPoint) -> Void) -> some View {
        let tap = SpatialTapGesture(count: count, coordinateSpace: coordinateSpace.coordinateSpace)
        return modifier(_GestureModifier(gesture: tap.onEnded { action($0.location) }, inputKinds: inputKinds))
    }

    public func onLongPressGesture(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10,
                                   inputKinds: GestureInputKinds, perform action: @escaping @MainActor () -> Void,
                                   onPressingChanged: ((Bool) -> Void)? = nil) -> some View {
        var press = LongPressGesture(minimumDuration: minimumDuration, maximumDistance: maximumDistance)
        press.pressing = onPressingChanged
        return modifier(_GestureModifier(gesture: press.onEnded { _ in action() }, inputKinds: inputKinds))
    }
}
