import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

@MainActor
open class UIResponder: NSObject {
    public nonisolated static let keyboardWillChangeFrameNotification = Notification.Name("UIKeyboardWillChangeFrameNotification")
    public nonisolated static let keyboardFrameBeginUserInfoKey = "UIKeyboardFrameBeginUserInfoKey"
    public nonisolated static let keyboardFrameEndUserInfoKey = "UIKeyboardFrameEndUserInfoKey"

    public override init() { super.init() }
    open var canBecomeFirstResponder: Bool { false }

    /// True for the host's active text input.
    open var isFirstResponder: Bool { false }

    @discardableResult
    open func becomeFirstResponder() -> Bool {
        note("UIResponder.becomeFirstResponder")
        return false
    }

    @discardableResult
    open func resignFirstResponder() -> Bool { !isFirstResponder }
}

public struct UIEdgeInsets: Equatable, Sendable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
        (self.top, self.left, self.bottom, self.right) = (top, left, bottom, right)
    }

    public static let zero = Self(top: 0, left: 0, bottom: 0, right: 0)
}

@MainActor
open class UIView: UIResponder {
    public enum ContentMode: Int, Sendable {
        case scaleToFill, scaleAspectFit, scaleAspectFill, redraw, center, top, bottom, left, right
        case topLeft, topRight, bottomLeft, bottomRight
    }

    public struct AutoresizingMask: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let flexibleLeftMargin = Self(rawValue: 1 << 0)
        public static let flexibleWidth = Self(rawValue: 1 << 1)
        public static let flexibleRightMargin = Self(rawValue: 1 << 2)
        public static let flexibleTopMargin = Self(rawValue: 1 << 3)
        public static let flexibleHeight = Self(rawValue: 1 << 4)
        public static let flexibleBottomMargin = Self(rawValue: 1 << 5)
    }

    open class var layerClass: AnyClass { CALayer.self }
    public private(set) lazy var layer: CALayer = {
        let layer: CALayer
        if let type = type(of: self).layerClass as? CALayer.Type {
            layer = type.init()
        } else {
            note("UIView.layerClass")
            layer = CALayer()
        }
        layer.owner = self
        return layer
    }()

    public static let noIntrinsicMetric: CGFloat = -1
    public static let layoutFittingCompressedSize = CGSize.zero
    public static let layoutFittingExpandedSize = CGSize(width: 10_000, height: 10_000)

    open var frame: CGRect {
        didSet {
            guard frame != oldValue else { return }
            if frame.size != oldValue.size {
                needsLayout = true
                resizeSubviews(from: oldValue.size, to: frame.size)
            }
            looksChanged()
        }
    }

    private var boundsOrigin = CGPoint.zero
    open var bounds: CGRect {
        get { CGRect(origin: boundsOrigin, size: frame.size) }
        set {
            if boundsOrigin != newValue.origin {
                boundsOrigin = newValue.origin
                looksChanged()
            }
            frame.size = newValue.size
        }
    }

    open var center: CGPoint {
        get { CGPoint(x: frame.midX, y: frame.midY) }
        set { frame.origin = CGPoint(x: newValue.x - frame.width / 2, y: newValue.y - frame.height / 2) }
    }

    open var backgroundColor: UIColor? { didSet { if oldValue != backgroundColor { looksChanged() } } }
    open var tintColor: UIColor! {
        get { inheritedTintColor ?? .systemBlue }
        set {
            if newValue != explicitTint {
                explicitTint = newValue
                tintColorDidChange()
                looksChanged()
            }
        }
    }

    private var explicitTint: UIColor?
    var inheritedTintColor: UIColor? { explicitTint ?? superview?.inheritedTintColor }
    open func tintColorDidChange() {}
    open var alpha: CGFloat = 1 { didSet { if oldValue != alpha { looksChanged() } } }
    open var isHidden = false { didSet { if oldValue != isHidden { superview?.setNeedsLayout(); looksChanged() } } }
    open var isUserInteractionEnabled = true { didSet { if oldValue != isUserInteractionEnabled { looksChanged() } } }
    open var clipsToBounds: Bool {
        get { layer.masksToBounds }
        set { layer.masksToBounds = newValue }
    }
    open var contentMode: ContentMode = .scaleToFill { didSet { if oldValue != contentMode { looksChanged() } } }
    open var accessibilityIdentifier: String? { didSet { if oldValue != accessibilityIdentifier { looksChanged() } } }
    open var accessibilityLabel: String? { didSet { if oldValue != accessibilityLabel { looksChanged() } } }
    open var autoresizingMask: AutoresizingMask = []
    open var autoresizesSubviews = true
    open var translatesAutoresizingMaskIntoConstraints = true { didSet { superview?.setNeedsLayout() } }
    open var layoutMargins = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8) {
        didSet { if oldValue != layoutMargins { setNeedsLayout() } }
    }

    open private(set) var interactions: [any UIInteraction] = []
    open func addInteraction(_ interaction: any UIInteraction) {
        guard !interactions.contains(where: { $0 === interaction }) else { return }
        interaction.view?.removeInteraction(interaction)
        interaction.willMove(to: self)
        interactions.append(interaction)
        interaction.didMove(to: self)
    }

    open func removeInteraction(_ interaction: any UIInteraction) {
        guard let index = interactions.firstIndex(where: { $0 === interaction }) else { return }
        interaction.willMove(to: nil)
        interactions.remove(at: index)
        interaction.didMove(to: nil)
    }

    private var recognizers: [UIGestureRecognizer] = []
    open var gestureRecognizers: [UIGestureRecognizer]? {
        get { recognizers.isEmpty ? nil : recognizers }
        set {
            for recognizer in recognizers { removeGestureRecognizer(recognizer) }
            for recognizer in newValue ?? [] { addGestureRecognizer(recognizer) }
        }
    }

    open func addGestureRecognizer(_ gestureRecognizer: UIGestureRecognizer) {
        guard gestureRecognizer.view !== self else { return }
        gestureRecognizer.view?.removeGestureRecognizer(gestureRecognizer)
        recognizers.append(gestureRecognizer)
        gestureRecognizer.view = self
        gestureRecognizer.reportUnsupportedIfNeeded()
        looksChanged()
    }

    open func removeGestureRecognizer(_ gestureRecognizer: UIGestureRecognizer) {
        guard gestureRecognizer.view === self else { return }
        gestureRecognizer.cancel()
        gestureRecognizer.view = nil
        recognizers.removeAll { $0 === gestureRecognizer }
        looksChanged()
    }

    open private(set) weak var superview: UIView?
    open private(set) var subviews: [UIView] = []
    open var window: UIWindow? { superview?.window }
    weak var viewController: UIViewController?
    var hostingContent: (() -> AnyView)?
    var hostedMeasurement: ((ProposedViewSize) -> CGSize?)?
    private var hostedMeasurementGeneration = 0

    func installHostedMeasurement(_ measure: @escaping (ProposedViewSize) -> CGSize?) -> () -> Void {
        hostedMeasurementGeneration &+= 1
        let generation = hostedMeasurementGeneration
        hostedMeasurement = measure
        return { [weak self] in
            if let self, hostedMeasurementGeneration == generation { hostedMeasurement = nil }
        }
    }
    var isPlatformPlaced = false
    var isGraphMounted = false
    lazy var hostingReference = UIKitHostingParent(self)
    var drawingSubviews: [UIView] { subviews.filter { !$0.isGraphMounted } }
    var hostedEnvironment: EnvironmentValues?
    var onLooksChange: (() -> Void)?
    var appliedTraits: UITraitCollection?
    private var needsLayout = true
    private var isLayingOut = false
    var installedConstraints: [NSLayoutConstraint] = []
    var layoutGuides: [UILayoutGuide] = []
    var contentHugging: [NSLayoutConstraint.Axis: UILayoutPriority] = [:]
    var compressionResistance: [NSLayoutConstraint.Axis: UILayoutPriority] = [:]

    public init(frame: CGRect) {
        self.frame = frame
        super.init()
    }
    public convenience override init() { self.init(frame: .zero) }
    public required init?(coder: NSCoder) {
        frame = .zero
        super.init()
        note("UIView.init(coder:)")
    }

    open func addSubview(_ view: UIView) { insertSubview(view, at: subviews.count) }
    open func insertSubview(_ view: UIView, at index: Int) { view.move(to: self, index: index) }
    open func removeFromSuperview() { move(to: nil, index: 0) }

    open func bringSubviewToFront(_ view: UIView) {
        guard view.superview === self else { return }
        insertSubview(view, at: subviews.count)
    }

    open func sendSubviewToBack(_ view: UIView) {
        guard view.superview === self else { return }
        insertSubview(view, at: 0)
    }

    private func move(to parent: UIView?, index: Int) {
        var ancestor = parent
        while let current = ancestor {
            guard current !== self else { note("UIView.addSubview: cyclic hierarchy"); return }
            ancestor = current.superview
        }
        if parent === superview {
            guard let parent, let oldIndex = parent.subviews.firstIndex(where: { $0 === self }) else { return }
            let newIndex = min(max(0, index), parent.subviews.count - 1)
            guard oldIndex != newIndex else { return }
            parent.subviews.remove(at: oldIndex)
            parent.subviews.insert(self, at: newIndex)
            parent.looksChanged()
            return
        }
        let before = window, after = parent?.window
        let oldParent = superview
        willMove(toSuperview: parent)
        if before !== after { prepareWindowChange(from: before, to: after) }
        detachConstraints(from: oldParent)
        oldParent?.willRemoveSubview(self)
        oldParent?.subviews.removeAll { $0 === self }
        superview = parent
        if let parent {
            parent.subviews.insert(self, at: max(0, min(index, parent.subviews.count)))
            parent.didAddSubview(self)
        }
        if !isGraphMounted {
            oldParent?.setNeedsLayout()
            parent?.setNeedsLayout()
        }
        didMoveToSuperview()
        if window !== before { windowChanged() }
    }

    private func detachConstraints(from parent: UIView?) {
        var ancestor = parent
        while let current = ancestor {
            for constraint in current.installedConstraints where constraint.referencesSubtree(self) { constraint.isActive = false }
            ancestor = current.superview
        }
    }

    private func prepareWindowChange(from oldWindow: UIWindow?, to newWindow: UIWindow?) {
        if oldWindow != nil { viewController?.willLeaveWindow() }
        willMove(toWindow: newWindow)
        for view in subviews { view.prepareWindowChange(from: oldWindow, to: newWindow) }
    }

    private func windowChanged() {
        if window == nil {
            if let field = self as? UITextField { _ = field.changeFocus(false, force: true) }
            if let editor = self as? UITextView { _ = editor.changeFocus(false, force: true) }
            for recognizer in recognizers { recognizer.cancel() }
        }
        viewController?.windowChanged(window)
        didMoveToWindow()
        for view in subviews { view.windowChanged() }
    }

    func looksChanged() {
        onLooksChange?()
        if !isGraphMounted { superview?.looksChanged() }
    }

    open func willMove(toSuperview newSuperview: UIView?) {}
    open func didMoveToSuperview() {}
    open func willMove(toWindow newWindow: UIWindow?) {}
    open func didMoveToWindow() {}
    open func didAddSubview(_ subview: UIView) {}
    open func willRemoveSubview(_ subview: UIView) {}
    open func layoutSubviews() {}
    open func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {}

    open func setNeedsDisplay() { looksChanged() }
    open func setNeedsDisplay(_ rect: CGRect) { setNeedsDisplay() }

    open func setNeedsLayout() {
        needsLayout = true
        looksChanged()
    }

    open func layoutIfNeeded() {
        guard !isLayingOut else { return }
        isLayingOut = true
        defer { isLayingOut = false }
        solveUIKitConstraints(in: self)
        layoutSubtree()
    }

    private func layoutSubtree() {
        if needsLayout {
            needsLayout = false
            viewController?.viewWillLayoutSubviews()
            layoutSubviews()
            viewController?.viewDidLayoutSubviews()
        }
        for view in drawingSubviews { view.layoutSubtree() }
    }

    private func resizeSubviews(from old: CGSize, to size: CGSize) {
        guard autoresizesSubviews, old != .zero else { return }
        for view in drawingSubviews where view.translatesAutoresizingMaskIntoConstraints && !view.autoresizingMask.isEmpty {
            let mask = view.autoresizingMask
            var result = view.frame
            func resize(_ origin: inout CGFloat, _ length: inout CGFloat, old: CGFloat, new: CGFloat,
                        options: (AutoresizingMask, AutoresizingMask, AutoresizingMask)) {
                let pieces = [max(0, origin), max(0, length), max(0, old - origin - length)]
                let flex = [mask.contains(options.0), mask.contains(options.1), mask.contains(options.2)]
                let total = zip(pieces, flex).reduce(0) { $0 + ($1.1 ? $1.0 : 0) }
                let count = CGFloat(flex.filter { $0 }.count)
                guard count > 0 else { return }
                func change(_ index: Int) -> CGFloat {
                    guard flex[index] else { return 0 }
                    return (new - old) * (total > 0 ? pieces[index] / total : 1 / count)
                }
                origin += change(0)
                length = max(0, length + change(1))
            }
            var x = result.origin.x, y = result.origin.y, width = result.size.width, height = result.size.height
            resize(&x, &width, old: old.width, new: size.width, options: (.flexibleLeftMargin, .flexibleWidth, .flexibleRightMargin))
            resize(&y, &height, old: old.height, new: size.height, options: (.flexibleTopMargin, .flexibleHeight, .flexibleBottomMargin))
            result = CGRect(x: x, y: y, width: width, height: height)
            view.frame = result
        }
    }

    open var intrinsicContentSize: CGSize { CGSize(width: Self.noIntrinsicMetric, height: Self.noIntrinsicMetric) }

    open func invalidateIntrinsicContentSize() {
        setNeedsLayout()
        superview?.setNeedsLayout()
    }

    open func sizeThatFits(_ size: CGSize) -> CGSize {
        let intrinsic = intrinsicContentSize
        return CGSize(width: intrinsic.width == Self.noIntrinsicMetric ? bounds.width : intrinsic.width,
                      height: intrinsic.height == Self.noIntrinsicMetric ? bounds.height : intrinsic.height)
    }

    open func sizeToFit() { frame.size = sizeThatFits(.init(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)) }

    open var traitCollection: UITraitCollection {
        appliedTraits ?? superview?.traitCollection ?? UITraitCollection(userInterfaceStyle: .light)
    }

    open var safeAreaInsets: UIEdgeInsets {
        guard let window, window !== self else { return .zero }
        let safe = window.safeAreaInsets
        let frame = convert(bounds, to: nil)
        return UIEdgeInsets(top: min(frame.height, max(0, safe.top - frame.minY)),
                            left: min(frame.width, max(0, safe.left - frame.minX)),
                            bottom: min(frame.height, max(0, frame.maxY - window.bounds.maxY + safe.bottom)),
                            right: min(frame.width, max(0, frame.maxX - window.bounds.maxX + safe.right)))
    }

    func applyEnvironment(_ environment: EnvironmentValues) {
        hostedEnvironment = environment
        viewController?.updatePresentedEnvironment(environment)
        let traits = UITraitCollection(environment: environment)
        guard appliedTraits != traits else { return }
        let previous = appliedTraits
        appliedTraits = traits
        walkTraits(previous)
        setNeedsLayout()
    }

    private func walkTraits(_ previous: UITraitCollection?) {
        traitCollection.withTraits {
            traitCollectionDidChange(previous)
            viewController?.traitCollectionDidChange(previous)
        }
        for view in subviews where view.appliedTraits == nil { view.walkTraits(previous) }
    }

    var environmentValues: EnvironmentValues {
        hostedEnvironment ?? superview?.environmentValues ?? EnvironmentValues()
    }

    open func convert(_ point: CGPoint, to view: UIView?) -> CGPoint {
        let origin = windowOrigin
        let destination = view?.windowOrigin ?? .zero
        return CGPoint(x: point.x + origin.x - destination.x, y: point.y + origin.y - destination.y)
    }

    open func convert(_ point: CGPoint, from view: UIView?) -> CGPoint {
        let origin = view?.windowOrigin ?? .zero
        let destination = windowOrigin
        return CGPoint(x: point.x + origin.x - destination.x, y: point.y + origin.y - destination.y)
    }

    open func convert(_ rect: CGRect, to view: UIView?) -> CGRect {
        CGRect(origin: convert(rect.origin, to: view), size: rect.size)
    }

    open func convert(_ rect: CGRect, from view: UIView?) -> CGRect {
        CGRect(origin: convert(rect.origin, from: view), size: rect.size)
    }

    private var windowOrigin: CGPoint {
        guard let superview else { return .zero }
        let origin = superview.windowOrigin
        return CGPoint(x: origin.x + frame.minX - bounds.origin.x,
                       y: origin.y + frame.minY - bounds.origin.y)
    }

    open func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.contains(point) }

    open func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, self.point(inside: point, with: event) else { return nil }
        for child in subviews.reversed() {
            if let result = child.hitTest(convert(point, to: child), with: event) { return result }
        }
        return self
    }

    /// System controllers and custom views may indicate that their own surface requires a renderer.
    var drawsItself: Bool { false }
}

@MainActor open class UIEvent: NSObject {}
