import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@_spi(UIKit) import _SwiftUICore

@MainActor
final class UIKitHostingParent {
    weak var view: UIView?
    init(_ view: UIView) { self.view = view }
}

private enum UIKitHostingParentKey: EnvironmentKey {
    static let defaultValue: UIKitHostingParent? = nil
}

extension EnvironmentValues {
    var uiKitHostingParent: UIKitHostingParent? {
        get { self[UIKitHostingParentKey.self] }
        set { self[UIKitHostingParentKey.self] = newValue }
    }
}

public struct UIViewRepresentableContext<Representable: UIViewRepresentable> {
    public let coordinator: Representable.Coordinator
    public var transaction: Transaction
    public var environment: EnvironmentValues
}

/// Hosts a view and its UIKit descendants in the enclosing SwiftUI graph.
@MainActor @preconcurrency
public protocol UIViewRepresentable: View where Body == Never {
    associatedtype UIViewType: UIView
    associatedtype Coordinator = Void
    typealias Context = UIViewRepresentableContext<Self>

    func makeUIView(context: Context) -> UIViewType
    func updateUIView(_ uiView: UIViewType, context: Context)
    static func dismantleUIView(_ uiView: UIViewType, coordinator: Coordinator)
    func makeCoordinator() -> Coordinator
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIViewType, context: Context) -> CGSize?
}

extension UIViewRepresentable where Coordinator == Void {
    public func makeCoordinator() {}
}

extension UIViewRepresentable {
    public static func dismantleUIView(_ uiView: UIViewType, coordinator: Coordinator) {}
    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIViewType, context: Context) -> CGSize? { nil }
    public var body: Never { fatalError("UIViewRepresentable has no body") }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        weak let window = UIWindow.of(inputs._graph)
        return _makePlatformViewHost(view: view, inputs: inputs, render: { provider, version in
            makeUIKitTree((provider as! ViewProvider<Self>).view, revision: version)
        }, make: { value, environment, transaction in
            UITraitCollection(environment: environment).withTraits {
                let context = Context(coordinator: value.makeCoordinator(), transaction: transaction, environment: environment)
                return ViewProvider(view: value.makeUIView(context: context), representable: value, context: context)
            }
        }, update: { provider, value, environment, transaction in
            let provider = provider as! ViewProvider<Self>
            let context = Context(coordinator: provider.context.coordinator, transaction: transaction, environment: environment)
            (provider.representable, provider.context) = (value, context)
            provider.view.applyEnvironment(environment)
            provider.view.traitCollection.withTraits {
                value.updateUIView(provider.view, context: context)
            }
            mount(provider.view, in: environment.uiKitHostingParent?.view ?? window)
        })
    }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        _ViewListOutputs.unaryElement(view: view, inputs: inputs)
    }
}

private final class ViewProvider<R: UIViewRepresentable>: _PlatformViewProvider {
    let view: R.UIViewType
    var representable: R
    var context: R.Context

    init(view: R.UIViewType, representable: R, context: R.Context) {
        (self.view, self.representable, self.context) = (view, representable, context)
    }

    var platformView: AnyObject { view }
    func setInvalidationHandler(_ invalidate: (() -> Void)?) { view.onLooksChange = invalidate }
    func setFrame(_ frame: CGRect) { place(view, frame: frame) }
    func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { measure(view, proposal) }
    func sizeThatFits(_ proposal: ProposedViewSize, measuringContent: (ProposedViewSize) -> CGSize) -> CGSize {
        if let size = representable.sizeThatFits(proposal, uiView: view, context: context) { return finite(size) }
        return view.hostingContent != nil ? finite(measuringContent(proposal)) : measure(view, proposal)
    }

    func dismantle() {
        endInteraction(in: view)
        view.removeFromSuperview()
        view.isPlatformPlaced = false
        view.isGraphMounted = false
        R.dismantleUIView(view, coordinator: context.coordinator)
    }
}

public struct UIViewControllerRepresentableContext<Representable: UIViewControllerRepresentable> {
    public let coordinator: Representable.Coordinator
    public var transaction: Transaction
    public var environment: EnvironmentValues
}

@MainActor @preconcurrency
public protocol UIViewControllerRepresentable: View where Body == Never {
    associatedtype UIViewControllerType: UIViewController
    associatedtype Coordinator = Void
    typealias Context = UIViewControllerRepresentableContext<Self>

    func makeUIViewController(context: Context) -> UIViewControllerType
    func updateUIViewController(_ uiViewController: UIViewControllerType, context: Context)
    static func dismantleUIViewController(_ uiViewController: UIViewControllerType, coordinator: Coordinator)
    func makeCoordinator() -> Coordinator
    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: UIViewControllerType, context: Context) -> CGSize?
}

extension UIViewControllerRepresentable where Coordinator == Void {
    public func makeCoordinator() {}
}

extension UIViewControllerRepresentable {
    public static func dismantleUIViewController(_ uiViewController: UIViewControllerType, coordinator: Coordinator) {}
    public func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: UIViewControllerType, context: Context) -> CGSize? { nil }
    public var body: Never { fatalError("UIViewControllerRepresentable has no body") }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        weak let window = UIWindow.of(inputs._graph)
        return _makePlatformViewHost(view: view, inputs: inputs, render: { provider, version in
            makeUIKitTree((provider as! ControllerProvider<Self>).controller.view, revision: version)
        }, make: { value, environment, transaction in
            UITraitCollection(environment: environment).withTraits {
                let context = Context(coordinator: value.makeCoordinator(), transaction: transaction, environment: environment)
                return ControllerProvider(controller: value.makeUIViewController(context: context), representable: value, context: context)
            }
        }, update: { provider, value, environment, transaction in
            let provider = provider as! ControllerProvider<Self>
            let controller = provider.controller
            let context = Context(coordinator: provider.context.coordinator, transaction: transaction, environment: environment)
            (provider.representable, provider.context) = (value, context)
            if !controller.hasPresenter {
                controller.closeSheet = environment.isPresented ? { environment.dismiss() } : nil
            }
            provider.attachNavigation(environment)
            controller.view.applyEnvironment(environment)
            controller.traitCollection.withTraits {
                value.updateUIViewController(controller, context: context)
            }
            controller.view.applyEnvironment(environment)
            mount(controller.view, in: environment.uiKitHostingParent?.view ?? window)
            if let recognizer = controller.navigationController?.interactivePopGestureRecognizer, recognizer.delegate != nil {
                environment._interactivePop?.recognizer = recognizer
            }
        })
    }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        _ViewListOutputs.unaryElement(view: view, inputs: inputs)
    }
}

private final class ControllerProvider<R: UIViewControllerRepresentable>: _PlatformViewProvider {
    let controller: R.UIViewControllerType
    var representable: R
    var context: R.Context
    private var navigation: UINavigationController?

    init(controller: R.UIViewControllerType, representable: R, context: R.Context) {
        (self.controller, self.representable, self.context) = (controller, representable, context)
    }

    func attachNavigation(_ environment: EnvironmentValues) {
        guard navigation == nil, controller.navigationController == nil,
              environment._interactivePop != nil, let pages = environment._navigationPages else { return }
        let stack = UINavigationController()
        navigation = stack
        stack.mirror(pages)
        controller.navigationController = stack
    }

    var platformView: AnyObject { controller.view }
    func setInvalidationHandler(_ invalidate: (() -> Void)?) {
        controller.onViewChange = invalidate
        controller.view.onLooksChange = invalidate
    }

    func setFrame(_ frame: CGRect) { place(controller.view, frame: frame) }
    func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { measure(controller.view, proposal) }

    func sizeThatFits(_ proposal: ProposedViewSize, measuringContent: (ProposedViewSize) -> CGSize) -> CGSize {
        if let size = representable.sizeThatFits(proposal, uiViewController: controller, context: context) { return finite(size) }
        if controller.view.hostingContent != nil { return finite(measuringContent(proposal)) }
        let preferred = controller.preferredContentSize
        var size = measure(controller.view, proposal)
        if preferred.width > 0 { size.width = preferred.width }
        if preferred.height > 0 { size.height = preferred.height }
        return size
    }

    func dismantle() {
        endInteraction(in: controller.view)
        controller.dismissOwnedPresentation()
        controller.view.removeFromSuperview()
        controller.view.isPlatformPlaced = false
        controller.view.isGraphMounted = false
        controller.closeSheet = nil
        R.dismantleUIViewController(controller, coordinator: context.coordinator)
        if navigation === controller.navigationController { controller.navigationController = nil }
    }
}

@MainActor
private func mount(_ view: UIView, in parent: UIView?) {
    guard let parent, view.superview !== parent else { return }
    view.isGraphMounted = true
    parent.addSubview(view)
}

@MainActor
private func place(_ view: UIView, frame: CGRect) {
    view.isPlatformPlaced = true
    view.frame = view.superview?.convert(frame, from: nil) ?? frame
    view.layoutIfNeeded()
}

@MainActor
private func endInteraction(in view: UIView) {
    (view as? UIButton)?.endMenu()
    if let field = view as? UITextField { _ = field.changeFocus(false, force: true) }
    if let textView = view as? UITextView { _ = textView.changeFocus(false, force: true) }
    for child in view.subviews { endInteraction(in: child) }
}

/// The view's measured or intrinsic size, then the proposed or initial frame size.
@MainActor
private func measure(_ view: UIView, _ proposal: ProposedViewSize) -> CGSize {
    let intrinsic = view.intrinsicContentSize
    let hasConstraints = !view.constraints.isEmpty || view.subviews.contains { !$0.constraints.isEmpty }
    let offered = CGSize(width: proposal.width ?? .infinity, height: proposal.height ?? .infinity)
    let fitting = hasConstraints
        ? view.systemLayoutSizeFitting(CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0),
                                      withHorizontalFittingPriority: proposal.width?.isFinite == true ? .required : .fittingSizeLevel,
                                      verticalFittingPriority: proposal.height?.isFinite == true ? .required : .fittingSizeLevel)
        : view.sizeThatFits(offered)
    func side(_ own: CGFloat, _ fit: CGFloat, _ offered: CGFloat?, _ frame: CGFloat) -> CGFloat {
        if own >= 0 { return fit.isFinite ? fit : own }
        if let offered, offered.isFinite { return max(0, offered) }
        if fit.isFinite, fit > 0 { return fit }
        return frame > 0 ? frame : 10
    }
    return finite(CGSize(width: side(intrinsic.width, fitting.width, proposal.width, view.frame.width),
                         height: side(intrinsic.height, fitting.height, proposal.height, view.frame.height)))
}

private func finite(_ size: CGSize) -> CGSize {
    CGSize(width: size.width.isFinite ? max(0, size.width) : 10, height: size.height.isFinite ? max(0, size.height) : 10)
}
