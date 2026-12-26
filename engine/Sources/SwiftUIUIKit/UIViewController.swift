import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

/// Hears about its view (`viewDidLoad`, `viewDidLayoutSubviews`, `viewDidAppear`). It cannot present another one.
@MainActor
open class UIViewController: UIResponder {
    private var loaded: UIView?

    public init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) { super.init() }
    public convenience override init() { self.init(nibName: nil, bundle: nil) }

    open var view: UIView {
        if let loaded { return loaded }
        let view = ControllerView(frame: .zero)
        view.controller = self
        loaded = view
        viewDidLoad()
        return view
    }

    open func viewDidLoad() {}
    open func viewDidLayoutSubviews() {}
    open func viewDidAppear(_ animated: Bool) {}

    /// Shows nothing here, and is reported. `completion` is not called.
    open func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) { note("UIViewController.present") }

    /// Reported: nothing was presented.
    open func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) { note("UIViewController.dismiss") }

    open var presentedViewController: UIViewController? { nil }
    open var isBeingDismissed: Bool { false }
    /// Keeps the delegate, which is never asked: nothing is presented.
    open private(set) lazy var presentationController: UIPresentationController? = UIPresentationController()

    /// What the controller shows is a picture of UIKit's own.
    var drawsItself: Bool { false }
    var isInvisible: Bool { !drawsItself && view.isInvisible }

    private final class ControllerView: UIView {
        weak var controller: UIViewController?
        override func layoutSubviews() { controller?.viewDidLayoutSubviews() }
    }
}

@MainActor
open class UIPresentationController: NSObject {
    public weak var delegate: (any UIAdaptivePresentationControllerDelegate)?
    override init() {}
}

@MainActor
public protocol UIAdaptivePresentationControllerDelegate: AnyObject {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController)
}

extension UIAdaptivePresentationControllerDelegate {
    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {}
}

@MainActor
public protocol UINavigationControllerDelegate: AnyObject {}

open class UINavigationController: UIViewController {
    open private(set) var viewControllers: [UIViewController]

    public override init(nibName: String?, bundle: Bundle?) {
        viewControllers = []
        super.init(nibName: nibName, bundle: bundle)
    }

    public init(rootViewController: UIViewController) {
        viewControllers = [rootViewController]
        super.init(nibName: nil, bundle: nil)
        view.addSubview(rootViewController.view)
    }

    open override func viewDidLayoutSubviews() { for controller in viewControllers { controller.view.frame = view.bounds } }
    open override func viewDidAppear(_ animated: Bool) { viewControllers.last?.viewDidAppear(animated) }
    /// Its bar.
    override var drawsItself: Bool { true }
}

/// Keeps a SwiftUI view for UIKit. It has no graph, so nothing shows it.
open class UIHostingController<Content: View>: UIViewController {
    open var rootView: Content

    public init(rootView: Content) {
        self.rootView = rootView
        super.init(nibName: nil, bundle: nil)
    }

    override var drawsItself: Bool { true }
}
