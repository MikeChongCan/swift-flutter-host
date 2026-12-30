import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ObjectiveC)
import ObjectiveC
#endif
@_spi(UIKit) import _SwiftUICore

@MainActor
public protocol UIGestureRecognizerDelegate: AnyObject {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool
}

extension UIGestureRecognizerDelegate {
    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { true }
}

@MainActor
open class UIGestureRecognizer: NSObject, _PopGesture {
    public enum State: Int, Sendable {
        case possible, began, changed, ended, cancelled, failed
        public static var recognized: State { .ended }
    }

    open weak var delegate: (any UIGestureRecognizerDelegate)?
    open var isEnabled = true {
        didSet {
            if wasEnabledAndNowDisabled(oldValue) { cancel() }
            if oldValue != isEnabled { view?.looksChanged(); configurationChanged?() }
        }
    }

    open var cancelsTouchesInView = true {
        didSet { if !cancelsTouchesInView { note("UIGestureRecognizer.cancelsTouchesInView: uses Flutter gesture arbitration") } }
    }
    open internal(set) weak var view: UIView?
    open private(set) var state: State = .possible
    open var numberOfTouches: Int { isTracking ? 1 : 0 }
    private var actions: [(UIGestureRecognizer) -> Void] = []
    var representedAction: ((UIGestureRecognizer) -> Void)?
    var configurationChanged: (() -> Void)?
    private var inputOrigin: ((CoordinateSpace) -> CGPoint)?
    var isTracking = false
    var point = CGPoint.zero
    var start = CGPoint.zero
    var startedAt: Double = 0
    var pointVelocity = CGPoint.zero
    private var lastTime: Double?
    private var reportedUnsupported = false

    public override init() { super.init() }
    public convenience init(action: @escaping (UIGestureRecognizer) -> Void) { self.init(); addAction(action) }
    open func addAction(_ action: @escaping (UIGestureRecognizer) -> Void) { actions.append(action) }

    #if canImport(ObjectiveC)
    private struct Target {
        weak var object: NSObject?
        let action: Selector
    }
    private var targets: [Target] = []
    public convenience init(target: Any?, action: Selector?) {
        self.init()
        if let target, let action { addTarget(target, action: action) }
    }
    open func addTarget(_ target: Any, action: Selector) {
        guard let target = target as? NSObject else { note("UIGestureRecognizer.addTarget"); return }
        targets.append(Target(object: target, action: action))
    }
    open func removeTarget(_ target: Any?, action: Selector?) {
        targets.removeAll { (target == nil || $0.object === target as AnyObject?) && (action == nil || $0.action == action) }
    }
    #endif

    open func require(toFail otherGestureRecognizer: UIGestureRecognizer) {
        note("UIGestureRecognizer.require(toFail:): Flutter owns gesture failure relationships")
    }

    public func _shouldBegin() -> Bool {
        guard isEnabled, let delegate else { return false }
        return delegate.gestureRecognizerShouldBegin(self)
    }

    open func location(in view: UIView?) -> CGPoint {
        let global = location(in: .global)
        return view?.convert(global, from: nil) ?? global
    }

    open func location(ofTouch touchIndex: Int, in view: UIView?) -> CGPoint {
        if touchIndex != 0 { note("UIGestureRecognizer.location(ofTouch:): individual multitouch coordinates") }
        return location(in: view)
    }

    func location(in space: CoordinateSpace) -> CGPoint {
        let origin = inputOrigin?(space) ?? .zero
        return CGPoint(x: point.x + origin.x, y: point.y + origin.y)
    }

    var translation: CGPoint { CGPoint(x: point.x - start.x, y: point.y - start.y) }
    var travelled: CGFloat { hypot(translation.x, translation.y) }
    var requirements: TouchRequirements { TouchRequirements._empty }

    func reportUnsupportedIfNeeded() {
        guard !reportedUnsupported, isEnabled else { return }
        let input = requirements
        guard input.taps == 0, input.drag == nil, input.hold == nil, !input.pinch else { return }
        reportedUnsupported = true
        note("UIGestureRecognizer: unsupported recognizer type")
    }

    func accept(_ event: PointerEvent) {
        guard isEnabled else { return }
        if event.phase == .began {
            cancel()
            state = .possible
            isTracking = true
            start = event.location
            point = start
            startedAt = event.timestamp
            lastTime = nil
            pointVelocity = .zero
        }
        guard isTracking else { return }
        if !event.holdDeadline {
            if let lastTime, event.timestamp > lastTime, event.location != point {
                let dt = event.timestamp - lastTime
                pointVelocity = CGPoint(x: (event.location.x - point.x) / dt, y: (event.location.y - point.y) / dt)
            }
            point = event.location
            lastTime = event.timestamp
        }
        inputOrigin = { event._origin(in: $0) }
        if event.phase == .cancelled {
            cancel()
            return
        }
        receive(event)
        if event.phase == .ended {
            isTracking = false
            inputOrigin = nil
        }
    }

    func receive(_ event: PointerEvent) {
        if event.phase == .ended { transition(to: .failed) }
    }

    func transition(to next: State) {
        var next = next
        if state == .possible && (next == .began || next == .ended),
           delegate?.gestureRecognizerShouldBegin(self) == false { next = .failed }
        state = next
        guard next != .possible, next != .failed else { return }
        for action in actions { action(self) }
        #if canImport(ObjectiveC)
        for target in targets {
            guard let object = target.object, object.responds(to: target.action) else { continue }
            _ = object.perform(target.action, with: self)
        }
        #endif
        representedAction?(self)
    }

    func cancel() {
        if isTracking {
            if state == .began || state == .changed { transition(to: .cancelled) }
            if state == .possible { state = .failed }
        }
        isTracking = false
        inputOrigin = nil
    }

    private func wasEnabledAndNowDisabled(_ oldValue: Bool) -> Bool { oldValue && !isEnabled }
}

open class UITapGestureRecognizer: UIGestureRecognizer {
    open var numberOfTapsRequired = 1 { didSet { if oldValue != numberOfTapsRequired { view?.looksChanged(); configurationChanged?() } } }
    open var numberOfTouchesRequired = 1 {
        didSet { if numberOfTouchesRequired != 1 { note("UITapGestureRecognizer.numberOfTouchesRequired: single pointer") } }
    }

    private var taps = 0
    private var lastTap: Double = -.infinity
    private var lastPoint = CGPoint.zero

    override var requirements: TouchRequirements {
        var requirements = super.requirements
        if numberOfTouchesRequired == 1 { requirements.taps = max(1, numberOfTapsRequired) }
        return requirements
    }

    override func receive(_ event: PointerEvent) {
        guard numberOfTouchesRequired == 1 else { return }
        switch event.phase {
        case .began:
            if event.timestamp - lastTap > 0.4 || hypot(point.x - lastPoint.x, point.y - lastPoint.y) > 10 { taps = 0 }
        case .moved:
            if travelled > 10 || event.pinch != nil { taps = 0; transition(to: .failed) }
        case .ended:
            guard state == .possible, travelled <= 10 else { return }
            taps += 1
            lastTap = event.timestamp
            lastPoint = point
            if taps >= max(1, numberOfTapsRequired) { taps = 0; transition(to: .ended) }
        case .cancelled: taps = 0
        }
    }
}

open class UIPanGestureRecognizer: UIGestureRecognizer {
    open var minimumNumberOfTouches = 1 {
        didSet { if minimumNumberOfTouches != 1 { note("UIPanGestureRecognizer.minimumNumberOfTouches: single pointer") } }
    }
    open var maximumNumberOfTouches = Int.max
    private var translationBias = CGPoint.zero

    open func translation(in view: UIView?) -> CGPoint {
        CGPoint(x: translation.x + translationBias.x, y: translation.y + translationBias.y)
    }
    open func setTranslation(_ translation: CGPoint, in view: UIView?) {
        translationBias = CGPoint(x: translation.x - self.translation.x, y: translation.y - self.translation.y)
    }
    open func velocity(in view: UIView?) -> CGPoint { pointVelocity }

    override var requirements: TouchRequirements {
        var requirements = super.requirements
        if minimumNumberOfTouches <= 1 && maximumNumberOfTouches >= 1 { requirements.drag = 8 }
        return requirements
    }

    override func receive(_ event: PointerEvent) {
        guard minimumNumberOfTouches <= 1, maximumNumberOfTouches >= 1 else { return }
        switch event.phase {
        case .began: translationBias = .zero
        case .moved:
            if state == .possible, travelled >= 8 { transition(to: .began) }
            else if state == .began || state == .changed { transition(to: .changed) }
        case .ended:
            transition(to: state == .began || state == .changed ? .ended : .failed)
        case .cancelled: break
        }
    }
}

open class UILongPressGestureRecognizer: UIGestureRecognizer {
    open var minimumPressDuration: TimeInterval = 0.5 { didSet { if oldValue != minimumPressDuration { view?.looksChanged(); configurationChanged?() } } }
    open var allowableMovement: CGFloat = 10 { didSet { if oldValue != allowableMovement { view?.looksChanged(); configurationChanged?() } } }
    open var numberOfTapsRequired = 0 { didSet { if numberOfTapsRequired != 0 { note("UILongPressGestureRecognizer.numberOfTapsRequired") } } }
    open var numberOfTouchesRequired = 1 {
        didSet { if numberOfTouchesRequired != 1 { note("UILongPressGestureRecognizer.numberOfTouchesRequired: single pointer") } }
    }

    override var requirements: TouchRequirements {
        var requirements = super.requirements
        if numberOfTouchesRequired == 1, numberOfTapsRequired == 0 {
            requirements.hold = min(max(0, minimumPressDuration), 9e12)
            requirements.tolerance = max(0, allowableMovement)
        }
        return requirements
    }

    override func receive(_ event: PointerEvent) {
        guard numberOfTouchesRequired == 1, numberOfTapsRequired == 0 else { return }
        switch event.phase {
        case .began: break
        case .moved:
            if state == .possible {
                if travelled > allowableMovement { transition(to: .failed) }
                else if event.holdDuration.map({ $0 == minimumPressDuration })
                        ?? (event.timestamp - startedAt >= minimumPressDuration) {
                    transition(to: .began)
                }
            } else if state == .began || state == .changed { transition(to: .changed) }
        case .ended:
            transition(to: state == .began || state == .changed ? .ended : .failed)
        case .cancelled: break
        }
    }
}

open class UIPinchGestureRecognizer: UIGestureRecognizer {
    open var scale: CGFloat = 1
    open private(set) var velocity: CGFloat = 0
    override open var numberOfTouches: Int { lastPinch == nil ? super.numberOfTouches : 2 }
    private var lastPinch: (scale: CGFloat, time: Double)?

    override var requirements: TouchRequirements {
        var requirements = super.requirements
        requirements.pinch = true
        return requirements
    }

    override func receive(_ event: PointerEvent) {
        if event.phase == .began { scale = 1; velocity = 0; lastPinch = nil }
        if event.phase == .moved, let pinch = event.pinch {
            if let lastPinch, event.timestamp > lastPinch.time {
                velocity = (pinch.magnification - lastPinch.scale) / (event.timestamp - lastPinch.time)
            }
            scale = pinch.magnification
            lastPinch = (scale, event.timestamp)
            if state == .possible { transition(to: .began) }
            else if state == .began || state == .changed { transition(to: .changed) }
        } else if event.phase == .ended || (event.phase == .moved && lastPinch != nil) {
            if state == .began || state == .changed { transition(to: .ended) }
            lastPinch = nil
        }
    }
}

extension UIView {
    func pointerGesture(version: Int) -> _PlatformPointerGesture {
        _PlatformPointerGesture(version: version, requirements: { [weak self] in
            (self?.gestureRecognizers ?? []).filter(\.isEnabled).reduce(TouchRequirements._empty) { $0._combining($1.requirements) }
        }, receive: { [weak self] event in
            guard let self, isUserInteractionEnabled, !isHidden, alpha > 0.01 else { return }
            let point = CGPoint(x: bounds.minX + event.location.x, y: bounds.minY + event.location.y)
            if event.phase == .began, !self.point(inside: point, with: nil) { return }
            for recognizer in gestureRecognizers ?? [] where recognizer.view === self { recognizer.accept(event) }
        })
    }
}
