import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@_spi(UIKit) import _SwiftUICore

@MainActor @preconcurrency
public protocol UIGestureRecognizerRepresentable {
    associatedtype UIGestureRecognizerType: UIGestureRecognizer
    associatedtype Coordinator = Void
    typealias Context = UIGestureRecognizerRepresentableContext<Self>
    typealias CoordinateSpaceConverter = UIGestureRecognizerRepresentableCoordinateSpaceConverter

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator
    func makeUIGestureRecognizer(context: Context) -> UIGestureRecognizerType
    func updateUIGestureRecognizer(_ recognizer: UIGestureRecognizerType, context: Context)
    func handleUIGestureRecognizerAction(_ recognizer: UIGestureRecognizerType, context: Context)
}

extension UIGestureRecognizerRepresentable where Coordinator == Void {
    public func makeCoordinator(converter: CoordinateSpaceConverter) {}
}

extension UIGestureRecognizerRepresentable {
    public func updateUIGestureRecognizer(_ recognizer: UIGestureRecognizerType, context: Context) {}
    public func handleUIGestureRecognizerAction(_ recognizer: UIGestureRecognizerType, context: Context) {}
}

public struct UIGestureRecognizerRepresentableContext<Representable: UIGestureRecognizerRepresentable> {
    public let coordinator: Representable.Coordinator
    public let converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter
}

@MainActor
fileprivate final class GestureCoordinateState {
    weak var recognizer: UIGestureRecognizer?
}

public struct UIGestureRecognizerRepresentableCoordinateSpaceConverter {
    private let state: GestureCoordinateState
    fileprivate init(_ state: GestureCoordinateState) { self.state = state }

    @MainActor public var localLocation: CGPoint { state.recognizer?.point ?? .zero }
    @MainActor public var localTranslation: CGPoint { state.recognizer?.translation ?? .zero }
    @MainActor public var localVelocity: CGPoint { state.recognizer?.pointVelocity ?? .zero }

    @MainActor public func location(in space: some CoordinateSpaceProtocol) -> CGPoint {
        state.recognizer?.location(in: space.coordinateSpace) ?? .zero
    }
    @MainActor public func translation(in space: some CoordinateSpaceProtocol) -> CGPoint { localTranslation }
    @MainActor public func velocity(in space: some CoordinateSpaceProtocol) -> CGPoint { localVelocity }

    @MainActor public func convert(globalPoint point: CGPoint, to space: some CoordinateSpaceProtocol) -> CGPoint {
        guard let recognizer = state.recognizer else { return point }
        let global = recognizer.location(in: .global)
        let local = recognizer.location(in: space.coordinateSpace)
        return CGPoint(x: point.x + local.x - global.x, y: point.y + local.y - global.y)
    }
}

@MainActor
private final class RepresentedRecognizer {
    let coordinates = GestureCoordinateState()
    private var recognizer: UIGestureRecognizer?
    private var context: Any?

    func configured<R: UIGestureRecognizerRepresentable>(with representable: R, version: Int,
                                                         invalidate: @escaping () -> Void) -> _PlatformPointerGesture {
        let recognizer: R.UIGestureRecognizerType
        let context: R.Context
        if let existing = self.recognizer as? R.UIGestureRecognizerType, let earlier = self.context as? R.Context {
            recognizer = existing
            context = earlier
        } else {
            let converter = R.CoordinateSpaceConverter(coordinates)
            context = R.Context(coordinator: representable.makeCoordinator(converter: converter), converter: converter)
            recognizer = representable.makeUIGestureRecognizer(context: context)
            self.context = context
            self.recognizer = recognizer
            coordinates.recognizer = recognizer
        }
        recognizer.configurationChanged = nil
        representable.updateUIGestureRecognizer(recognizer, context: context)
        recognizer.configurationChanged = invalidate
        recognizer.reportUnsupportedIfNeeded()
        recognizer.representedAction = { value in
            if let value = value as? R.UIGestureRecognizerType {
                representable.handleUIGestureRecognizerAction(value, context: context)
            }
        }
        return _PlatformPointerGesture(version: version, requirements: { [weak recognizer] in
            guard let recognizer, recognizer.isEnabled else { return TouchRequirements._empty }
            return recognizer.requirements
        }, receive: { [weak recognizer] in recognizer?.accept($0) })
    }

    isolated deinit {
        recognizer?.configurationChanged = nil
        recognizer?.representedAction = nil
    }

    func detach() {
        recognizer?.configurationChanged = nil
        recognizer?.cancel()
        recognizer?.representedAction = nil
        recognizer = nil
        context = nil
    }
}

private struct UIKitGestureModifier<R: UIGestureRecognizerRepresentable>: ViewModifier {
    let representable: R
    let enabled: Bool
    let priority: GesturePriority
    @Environment(\.isEnabled) private var environmentEnabled
    @State private var storage = RepresentedRecognizer()
    @State private var version = 0

    @ViewBuilder func body(content: Content) -> some View {
        let binding = $version
        let gesture = storage.configured(with: representable, version: version) { binding.wrappedValue &+= 1 }
        let enabled = enabled && environmentEnabled
        Group {
            switch priority {
            case .normal: content.gesture(gesture, isEnabled: enabled)
            case .simultaneous: content.simultaneousGesture(gesture, isEnabled: enabled)
            case .high: content.highPriorityGesture(gesture, isEnabled: enabled)
            }
        }
        .onDisappear { storage.detach() }
    }
}

extension View {
    public func gesture<G: UIGestureRecognizerRepresentable>(_ gesture: G) -> some View {
        self.gesture(gesture, including: .all)
    }

    public func gesture<G: UIGestureRecognizerRepresentable>(_ gesture: G, including mask: GestureMask) -> some View {
        modifier(UIKitGestureModifier(representable: gesture, enabled: mask.contains(.gesture), priority: .normal))
    }

    public func gesture<G: UIGestureRecognizerRepresentable>(_ gesture: G, isEnabled: Bool) -> some View {
        modifier(UIKitGestureModifier(representable: gesture, enabled: isEnabled, priority: .normal))
    }

    public func simultaneousGesture<G: UIGestureRecognizerRepresentable>(_ gesture: G, isEnabled: Bool = true) -> some View {
        modifier(UIKitGestureModifier(representable: gesture, enabled: isEnabled, priority: .simultaneous))
    }

    public func highPriorityGesture<G: UIGestureRecognizerRepresentable>(_ gesture: G, isEnabled: Bool = true) -> some View {
        modifier(UIKitGestureModifier(representable: gesture, enabled: isEnabled, priority: .high))
    }
}
