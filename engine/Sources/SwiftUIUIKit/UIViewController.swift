import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

/// Can present system controllers directly.
@MainActor
open class UIViewController: UIResponder {
    private var loaded: UIView?

    public init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) { super.init() }
    public convenience override init() { self.init(nibName: nil, bundle: nil) }

    open var view: UIView {
        if let loaded { return loaded }
        let view = ControllerView(frame: .zero)
        view.controller = self
        view.isDrawn = drawsItself
        loaded = view
        viewDidLoad()
        return view
    }

    open func viewDidLoad() {}
    open func viewDidLayoutSubviews() {}
    open func viewWillAppear(_ animated: Bool) {}
    open internal(set) weak var navigationController: UINavigationController?
    open func viewDidAppear(_ animated: Bool) {}

    weak var hostWindow: UIWindow?
    private var presented: UIViewController?
    open func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        guard presented == nil, let controller = viewControllerToPresent as? any SystemController,
              let backend = (hostWindow ?? view.window)?.graph?._backend ?? ViewGraph._live.last?._backend else {
            note("UIViewController.present")
            return
        }
        presented = viewControllerToPresent
        viewControllerToPresent.closeSheet = { [weak self, weak viewControllerToPresent] in
            if self?.presented === viewControllerToPresent { self?.presented = nil }
        }
        controller.show(using: backend)
        completion?()
    }

    /// Closes the SwiftUI sheet that shows this controller. Anywhere else there is nothing to close: reported.
    open func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        guard let closeSheet else { note("UIViewController.dismiss"); return }
        closeSheet()
        completion?()
    }

    var closeSheet: (() -> Void)?

    open var presentedViewController: UIViewController? { presented }
    open var isBeingDismissed: Bool { false }
    /// Its delegate is never asked, because nothing is presented: reported when it is set.
    open private(set) lazy var presentationController: UIPresentationController? = UIPresentationController()

    /// What the controller shows is a picture of UIKit's own.
    var drawsItself: Bool { false }
    var isInvisible: Bool { view.isInvisible }

    private final class ControllerView: UIView {
        weak var controller: UIViewController?
        /// The controller's `drawsItself`. The view can outlive it.
        var isDrawn = false
        override var drawsItself: Bool { isDrawn }
        override func layoutSubviews() { controller?.viewDidLayoutSubviews() }
    }
}

@MainActor
open class UIPresentationController: NSObject {
    public weak var delegate: (any UIAdaptivePresentationControllerDelegate)? {
        didSet { if delegate != nil { note("UIPresentationController.delegate") } }
    }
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
    open private(set) var interactivePopGestureRecognizer: UIGestureRecognizer? = UIGestureRecognizer()

    /// The stack owns the pages. These controllers expose their order and depth to the delegate.
    func mirror(_ pages: [AnyView]) {
        viewControllers = pages.map { page in
            let controller = UIHostingController(rootView: page)
            controller.navigationController = self
            return controller
        }
    }
    open private(set) var viewControllers: [UIViewController]

    public override init(nibName: String?, bundle: Bundle?) {
        viewControllers = []
        super.init(nibName: nibName, bundle: bundle)
    }

    public init(rootViewController: UIViewController) {
        viewControllers = [rootViewController]
        super.init(nibName: nil, bundle: nil)
        rootViewController.navigationController = self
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

@MainActor
public protocol UIGestureRecognizerDelegate: AnyObject {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool
}

extension UIGestureRecognizerDelegate {
    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { true }
}

@MainActor
open class UIGestureRecognizer: NSObject, _PopGesture {
    open weak var delegate: (any UIGestureRecognizerDelegate)?
    open var isEnabled = true

    public func _shouldBegin() -> Bool {
        guard isEnabled, let delegate else { return false }
        return delegate.gestureRecognizerShouldBegin(self)
    }
}
