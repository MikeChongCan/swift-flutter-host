import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@_spi(UIKit) import _SwiftUICore

public enum UIModalPresentationStyle: Int, Sendable {
    case automatic = -2, fullScreen = 0, pageSheet, formSheet, currentContext, custom, overFullScreen, overCurrentContext, popover
}

@MainActor
open class UIViewController: UIResponder {
    private var loaded: UIView?
    private var isLoading = false
    var onViewChange: (() -> Void)?
    private weak var appearanceWindow: UIWindow?
    private var appearanceGeneration = 0
    private(set) var appearanceAnimated = false

    public init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init()
        if nibNameOrNil != nil { note("UIViewController.init(nibName:bundle:)") }
    }
    public convenience override init() { self.init(nibName: nil, bundle: nil) }
    public required init?(coder: NSCoder) {
        super.init()
        note("UIViewController.init(coder:)")
    }

    open var view: UIView! {
        get { loadViewIfNeeded(); return loaded }
        set {
            let previous = loaded
            guard previous !== newValue else { return }
            let parent = previous?.superview
            let index = parent?.subviews.firstIndex { $0 === previous }
            let frame = previous?.frame
            let environment = previous?.hostedEnvironment
            let placed = previous?.isPlatformPlaced ?? false
            let graphMounted = previous?.isGraphMounted ?? false
            previous?.onLooksChange = nil
            previous?.removeFromSuperview()
            previous?.isGraphMounted = false
            if previous?.viewController === self { previous?.viewController = nil }
            loaded = newValue
            if let newValue {
                newValue.viewController = self
                newValue.onLooksChange = onViewChange
                if let frame { newValue.frame = frame }
                if let environment { newValue.applyEnvironment(environment) }
                newValue.isPlatformPlaced = placed
                newValue.isGraphMounted = graphMounted
                if let parent, let index { parent.insertSubview(newValue, at: index) }
            }
            onViewChange?()
        }
    }

    open var isViewLoaded: Bool { loaded != nil }
    open var viewIfLoaded: UIView? { loaded }
    open func loadView() { view = UIView(frame: .zero) }

    public func loadViewIfNeeded() {
        guard loaded == nil, !isLoading else { return }
        isLoading = true
        loadView()
        if loaded == nil {
            note("UIViewController.loadView: no view assigned")
            view = UIView(frame: .zero)
        }
        isLoading = false
        viewDidLoad()
    }

    open func viewDidLoad() {}
    open func viewWillLayoutSubviews() {}
    open func viewDidLayoutSubviews() {}
    open func viewWillAppear(_ animated: Bool) {}
    open func viewDidAppear(_ animated: Bool) {}
    open func viewWillDisappear(_ animated: Bool) {}
    open func viewDidDisappear(_ animated: Bool) {}
    open func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {}
    open var traitCollection: UITraitCollection { loaded?.traitCollection ?? hostWindow?.traitCollection ?? UITraitCollection(userInterfaceStyle: .light) }
    open internal(set) weak var navigationController: UINavigationController?
    open private(set) weak var parent: UIViewController?
    open private(set) var children: [UIViewController] = []

    open func willMove(toParent parent: UIViewController?) {}
    open func didMove(toParent parent: UIViewController?) {}

    open func addChild(_ childController: UIViewController) {
        var ancestor: UIViewController? = self
        while let controller = ancestor {
            guard controller !== childController else { note("UIViewController.addChild: cyclic containment"); return }
            ancestor = controller.parent
        }
        guard childController.parent !== self else { return }
        childController.removeFromParent()
        childController.willMove(toParent: self)
        childController.parent = self
        children.append(childController)
    }

    open func removeFromParent() {
        guard let parent else { return }
        self.parent = nil
        parent.children.removeAll { $0 === self }
        didMove(toParent: nil)
    }

    func willLeaveWindow() {
        if appearanceWindow != nil { viewWillDisappear(appearanceAnimated) }
    }

    func windowChanged(_ window: UIWindow?) {
        guard appearanceWindow !== window else { return }
        appearanceGeneration &+= 1
        let generation = appearanceGeneration
        if appearanceWindow != nil { viewDidDisappear(appearanceAnimated) }
        if let window {
            appearanceWindow = window
            viewWillAppear(appearanceAnimated)
            if let graph = window.graph {
                graph._afterPlatformUpdate { [weak self] in
                    guard let self, generation == appearanceGeneration, appearanceWindow != nil else { return }
                    viewDidAppear(appearanceAnimated)
                    let completion = afterAppearance
                    afterAppearance = nil
                    completion?()
                }
            } else {
                viewDidAppear(appearanceAnimated)
            }
        } else {
            appearanceWindow = nil
            afterAppearance = nil
        }
    }

    open var preferredContentSize = CGSize.zero { didSet { if oldValue != preferredContentSize { onViewChange?() } } }
    open var modalPresentationStyle: UIModalPresentationStyle = .automatic
    weak var hostWindow: UIWindow?
    private var presented: UIViewController?
    private weak var presenter: UIViewController?
    private var updatePresentation: ((EnvironmentValues) -> Void)?
    private var afterAppearance: (() -> Void)?
    private var afterDismissal: (() -> Void)?
    private var dismissWithAnimation: ((Bool) -> Void)?
    var hasPresenter: Bool { presenter != nil }

    open var presentedViewController: UIViewController? { presented }
    open var presentingViewController: UIViewController? { presenter }
    open private(set) var isBeingDismissed = false
    open private(set) lazy var presentationController: UIPresentationController? = UIPresentationController()

    open func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        let window = hostWindow ?? viewIfLoaded?.window
        guard presented == nil, viewControllerToPresent !== self, viewControllerToPresent.presenter == nil else {
            note("UIViewController.present: controller is already presenting or presented")
            return
        }
        if let system = viewControllerToPresent as? any SystemController,
           let backend = window?.graph?._backend ?? ViewGraph._live.last?._backend {
            presented = viewControllerToPresent
            viewControllerToPresent.presenter = self
            viewControllerToPresent.closeSheet = { [weak self, weak viewControllerToPresent] in
                guard let self, let viewControllerToPresent else { return }
                finishPresenting(viewControllerToPresent, interactive: false)
            }
            system.show(using: backend)
            completion?()
            return
        }
        guard let graph = window?.graph else { note("UIViewController.present: no attached SwiftUI window"); return }
        let fullScreen: Bool
        switch viewControllerToPresent.modalPresentationStyle {
        case .fullScreen: fullScreen = true
        case .automatic, .pageSheet, .formSheet: fullScreen = false
        default:
            fullScreen = false
            note("UIViewController.modalPresentationStyle: \(viewControllerToPresent.modalPresentationStyle) uses a sheet")
        }
        presented = viewControllerToPresent
        viewControllerToPresent.presenter = self
        viewControllerToPresent.appearanceAnimated = flag
        viewControllerToPresent.afterAppearance = completion
        var environment = viewIfLoaded?.hostedEnvironment
        environment?.uiKitHostingParent = nil
        let presentation = graph._presentPlatformController(
            AnyView(PresentedController(controller: viewControllerToPresent)),
            fullScreen: fullScreen, animated: flag, environment: environment
        ) { [weak self, weak viewControllerToPresent] interactive in
            guard let self, let viewControllerToPresent else { return }
            finishPresenting(viewControllerToPresent, interactive: interactive)
        }
        viewControllerToPresent.dismissWithAnimation = presentation.dismiss
        viewControllerToPresent.closeSheet = { presentation.dismiss(false) }
        updatePresentation = presentation.updateEnvironment
    }

    func updatePresentedEnvironment(_ environment: EnvironmentValues) {
        guard let updatePresentation else { return }
        var environment = environment
        environment.uiKitHostingParent = nil
        updatePresentation(environment)
    }

    private func finishPresenting(_ controller: UIViewController, interactive: Bool) {
        guard presented === controller else { return }
        presented = nil
        updatePresentation = nil
        controller.closeSheet = nil
        controller.dismissWithAnimation = nil
        controller.presenter = nil
        controller.afterAppearance = nil
        let completion = controller.afterDismissal
        controller.afterDismissal = nil
        let notify: @MainActor () -> Void = {
            controller.isBeingDismissed = false
            if interactive, let presentationController = controller.presentationController {
                presentationController.delegate?.presentationControllerDidDismiss(presentationController)
            }
            completion?()
        }
        if let graph = controller.viewIfLoaded?.window?.graph { graph._afterPlatformUpdate(notify) }
        else { notify() }
    }

    func dismissOwnedPresentation() { presented?.closeSheet?() }

    open func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        let dismissed = closeSheet == nil ? presented : self
        guard let dismissed, let close = dismissed.closeSheet else { note("UIViewController.dismiss: no active presentation"); return }
        dismissed.isBeingDismissed = true
        dismissed.appearanceAnimated = flag
        if let dismissWithAnimation = dismissed.dismissWithAnimation {
            dismissed.afterDismissal = completion
            dismissWithAnimation(flag)
            return
        }
        close()
        if let graph = (dismissed.viewIfLoaded?.window ?? hostWindow)?.graph {
            graph._afterPlatformUpdate { [weak dismissed] in
                dismissed?.isBeingDismissed = false
                completion?()
            }
        } else {
            dismissed.isBeingDismissed = false
            completion?()
        }
    }

    var closeSheet: (() -> Void)?
    var drawsItself: Bool { false }
}

private struct PresentedController: UIViewControllerRepresentable {
    let controller: UIViewController
    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

@MainActor
open class UIPresentationController: NSObject {
    public weak var delegate: (any UIAdaptivePresentationControllerDelegate)?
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
    open private(set) var viewControllers: [UIViewController] = []
    open var topViewController: UIViewController? { viewControllers.last }
    open var visibleViewController: UIViewController? { presentedViewController ?? topViewController }
    private var isMirrored = false

    public override init(nibName: String?, bundle: Bundle?) { super.init(nibName: nibName, bundle: bundle) }
    public required init?(coder: NSCoder) { super.init(coder: coder) }

    public init(rootViewController: UIViewController) {
        super.init(nibName: nil, bundle: nil)
        pushViewController(rootViewController, animated: false)
    }

    /// The SwiftUI navigation stack owns these pages. UIKit exposes their order and depth to the delegate.
    func mirror(_ pages: [AnyView]) {
        isMirrored = true
        viewControllers = pages.map { page in
            let controller = UIHostingController(rootView: page)
            controller.navigationController = self
            return controller
        }
    }

    open func pushViewController(_ viewController: UIViewController, animated: Bool) {
        guard !isMirrored, !viewControllers.contains(where: { $0 === viewController }) else {
            note("UINavigationController.pushViewController: use the enclosing NavigationStack for mirrored pages")
            return
        }
        topViewController?.viewIfLoaded?.removeFromSuperview()
        viewControllers.append(viewController)
        addChild(viewController)
        viewController.navigationController = self
        showTop()
        viewController.didMove(toParent: self)
        if animated { note("UINavigationController.pushViewController: UIKit navigation animation") }
    }

    @discardableResult
    open func popViewController(animated: Bool) -> UIViewController? {
        guard !isMirrored else { note("UINavigationController.popViewController: use the enclosing NavigationStack"); return nil }
        guard viewControllers.count > 1, let previous = viewControllers.popLast() else { return nil }
        previous.willMove(toParent: nil)
        previous.view.removeFromSuperview()
        previous.removeFromParent()
        previous.navigationController = nil
        showTop()
        if animated { note("UINavigationController.popViewController: UIKit navigation animation") }
        return previous
    }

    private func showTop() {
        if let viewToShow = topViewController?.view {
            viewToShow.frame = view.bounds
            view.addSubview(viewToShow)
        }
    }

    open override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !isMirrored { topViewController?.view.frame = view.bounds }
    }
}
