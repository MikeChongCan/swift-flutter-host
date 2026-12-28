import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

public struct UIViewRepresentableContext<Representable: UIViewRepresentable> {
    public let coordinator: Representable.Coordinator
    public var transaction: Transaction
    public var environment: EnvironmentValues
}

/// The view is made, updated, put in its window, given its size and taken away as on iOS. Buttons use SwiftUI content. Other visible views are reported.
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
        // The graph keeps its window, not this closure.
        weak let window = UIWindow.of(inputs._graph)
        var render: (@MainActor (AnyObject, Int) -> AnyView)?
        if UIViewType.self is UIButton.Type {
            render = { AnyView(ButtonContent(button: $0 as! UIButton, version: $1)) }
        }
        return _makePlatformViewHost(view: view, inputs: inputs, render: render, make: { value, environment, transaction in
            let coordinator = value.makeCoordinator()
            let context = Context(coordinator: coordinator, transaction: transaction, environment: environment)
            return ViewProvider<Self>(view: value.makeUIView(context: context), coordinator: coordinator, representable: value, context: context)
        }, update: { provider, value, environment, transaction in
            let provider = provider as! ViewProvider<Self>
            let context = Context(coordinator: provider.coordinator, transaction: transaction, environment: environment)
            (provider.representable, provider.context) = (value, context)
            value.updateUIView(provider.view, context: context)
            if provider.view.superview == nil { window?.addSubview(provider.view) }
        })
    }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        _ViewListOutputs.unaryElement(view: view, inputs: inputs)
    }
}

private final class ViewProvider<R: UIViewRepresentable>: _PlatformViewProvider {
    let view: R.UIViewType
    let coordinator: R.Coordinator
    var representable: R
    var context: R.Context

    init(view: R.UIViewType, coordinator: R.Coordinator, representable: R, context: R.Context) {
        (self.view, self.coordinator, self.representable, self.context) = (view, coordinator, representable, context)
        reportLater(view, "UIViewRepresentable")
    }

    var platformView: AnyObject { view.texture ?? view }
    var isInvisible: Bool {
        if view.texture != nil { return view.alpha == 0 }
        return reportedInvisible(view.isInvisible, "UIViewRepresentable")
    }
    func setSize(_ size: CGSize) { view.frame.size = size }
    func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        representable.sizeThatFits(proposal, uiView: view, context: context) ?? measure(view, proposal)
    }

    func dismantle() {
        (view as? UIButton)?.endMenu()
        view.removeFromSuperview()
        R.dismantleUIView(view, coordinator: coordinator)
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
}

extension UIViewControllerRepresentable where Coordinator == Void {
    public func makeCoordinator() {}
}

extension UIViewControllerRepresentable {
    public static func dismantleUIViewController(_ uiViewController: UIViewControllerType, coordinator: Coordinator) {}
    public var body: Never { fatalError("UIViewControllerRepresentable has no body") }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        // The graph keeps its window, not this closure.
        weak let window = UIWindow.of(inputs._graph)
        return _makePlatformViewHost(view: view, inputs: inputs, make: { value, environment, transaction in
            let coordinator = value.makeCoordinator()
            let context = Context(coordinator: coordinator, transaction: transaction, environment: environment)
            return ControllerProvider<Self>(controller: value.makeUIViewController(context: context), coordinator: coordinator)
        }, update: { provider, value, environment, transaction in
            let provider = provider as! ControllerProvider<Self>
            provider.controller.closeSheet = environment.isPresented ? { environment.dismiss() } : nil
            provider.attachNavigation(environment)
            value.updateUIViewController(provider.controller, context: Context(coordinator: provider.coordinator, transaction: transaction, environment: environment))
            if provider.controller.view.superview == nil {
                provider.controller.viewWillAppear(false)
                if let recognizer = provider.controller.navigationController?.interactivePopGestureRecognizer,
                   recognizer.delegate != nil {
                    environment._interactivePop?.recognizer = recognizer
                }
                window?.addSubview(provider.controller.view)
                // After this update: the app's answer may change its state.
                DispatchQueue.main.async { [weak provider] in if let provider, !provider.isGone { provider.controller.viewDidAppear(false) } }
            }
        })
    }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        _ViewListOutputs.unaryElement(view: view, inputs: inputs)
    }
}

private final class ControllerProvider<R: UIViewControllerRepresentable>: _PlatformViewProvider {
    let controller: R.UIViewControllerType
    let coordinator: R.Coordinator
    private(set) var isGone = false
    private var navigation: UINavigationController?

    func attachNavigation(_ environment: EnvironmentValues) {
        guard navigation == nil, environment._interactivePop != nil, let pages = environment._navigationPages else { return }
        let stack = UINavigationController()
        navigation = stack
        stack.mirror(pages)
        controller.navigationController = stack
    }

    init(controller: R.UIViewControllerType, coordinator: R.Coordinator) { 
        (self.controller, self.coordinator) = (controller, coordinator)
        reportLater(controller.view, "UIViewControllerRepresentable")
    }

    var platformView: AnyObject { controller.view }
    var isInvisible: Bool { reportedInvisible(controller.isInvisible, "UIViewControllerRepresentable") }
    func setSize(_ size: CGSize) { controller.view.frame.size = size }
    func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { measure(controller.view, proposal) }

    func dismantle() {
        isGone = true
        controller.view.removeFromSuperview()
        R.dismantleUIViewController(controller, coordinator: coordinator)
    }
}

/// No backend draws these views, and not each one says so.
private func reportedInvisible(_ isInvisible: Bool, _ api: String) -> Bool {
    if !isInvisible { note(api) }
    return isInvisible
}

/// The view may get its colour or its subviews only when it is in its window, or later still.
@MainActor
private func reportLater(_ view: UIView, _ api: String) {
    view.onLooksChange = { [weak view] in if let view { _ = reportedInvisible(view.isInvisible, api) } }
}

/// The view's own size where it has one, else what is offered, 10 if nothing is.
@MainActor
private func measure(_ view: UIView, _ proposal: ProposedViewSize) -> CGSize {
    func side(_ own: CGFloat, _ offered: CGFloat?) -> CGFloat {
        let value = own == UIView.noIntrinsicMetric ? offered ?? 10 : own
        return value.isFinite ? value : 10
    }
    let own = view.intrinsicContentSize
    return CGSize(width: side(own.width, proposal.width), height: side(own.height, proposal.height))
}
