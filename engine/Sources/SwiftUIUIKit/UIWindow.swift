import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@_spi(UIKit) import _SwiftUICore

@MainActor
public final class UIScreen: NSObject {
    private weak var window: UIWindow?
    fileprivate init(window: UIWindow) { self.window = window }

    /// The current host surface, in points. Android may resize it in split screen.
    public var bounds: CGRect { window?.bounds ?? .zero }
    public var scale: CGFloat { window?.graph?._environment.displayScale ?? 1 }
}

/// The window around a SwiftUI hierarchy. One that an app makes itself shows nothing.
open class UIWindow: UIView {
    weak var graph: ViewGraph?
    open private(set) weak var windowScene: UIWindowScene?
    /// The graph keeps the window, the window keeps its scene.
    private var scene: UIWindowScene?

    static func of(_ graph: ViewGraph) -> UIWindow {
        _ = observeFocus
        if let window = graph._window as? UIWindow { return window }
        let window = UIWindow(frame: .zero)
        window.graph = graph
        graph._window = window
        let scene = UIWindowScene(window: window)
        (window.scene, window.windowScene) = (scene, scene)
        if graph._isWindow { scene.connect() }
        return window
    }

    // The host still draws and edits the text. UIKit identifies the input for the duration
    // of editing, including while observers handle the end notification.
    private weak var editingNode: RenderNode?
    private weak var editingInput: UIView?
    nonisolated static let observeFocus: Void = ViewGraph.observeFocus { graph, node in
        guard let node, case .textField(let field) = node.content, field.isEnabled, !field.hasUIKitTextInput else {
            (graph._window as? UIWindow)?.finishEditing()
            return
        }
        let window = UIWindow.of(graph)
        guard window.editingNode !== node else { return }
        window.finishEditing()
        let input: UIView
        if field.isMultiline {
            let editor = UITextView()
            editor.text = field.text
            input = editor
        } else {
            let control = UITextField()
            control.text = field.text
            control.isSecureTextEntry = field.isSecure
            input = control
        }
        window.editingNode = node
        window.editingInput = input
        window.addSubview(input)
        if !input.becomeFirstResponder() { window.finishEditing() }
    }

    private func finishEditing() {
        guard let input = editingInput else { return }
        editingNode = nil
        editingInput = nil
        if let field = input as? UITextField { field.changeFocus(false, force: true) }
        if let editor = input as? UITextView { editor.changeFocus(false, force: true) }
        input.removeFromSuperview()
    }

    open override var window: UIWindow? { self }
    open override var frame: CGRect {
        get { graph.map { CGRect(x: 0, y: 0, width: $0.proposedSize.width ?? 0, height: $0.proposedSize.height ?? 0) } ?? super.frame }
        set { super.frame = newValue }
    }
    open override var traitCollection: UITraitCollection { UITraitCollection(environment: environmentValues) }
    override var environmentValues: EnvironmentValues { graph?._environment ?? EnvironmentValues() }
    open override var safeAreaInsets: UIEdgeInsets {
        guard let graph else { return .zero }
        let insets = graph._platformContainerInsets
        let rtl = environmentValues.layoutDirection == .rightToLeft
        return UIEdgeInsets(top: insets.top, left: rtl ? insets.trailing : insets.leading,
                            bottom: insets.bottom, right: rtl ? insets.leading : insets.trailing)
    }
    private lazy var ownScreen = UIScreen(window: self)
    open var screen: UIScreen { ownScreen }

    private var keyboardFrame: CGRect?

    /// Flutter reports the bottom overlap in logical points, separately from the navigation bar.
    @_spi(Host) public static func updateKeyboard(in graph: ViewGraph, bottom: CGFloat) {
        guard bottom > 0 || graph._window != nil else { return }
        of(graph).updateKeyboard(bottom: bottom)
    }

    func updateKeyboard(bottom: CGFloat) {
        let bounds = screen.bounds
        let height = min(bounds.height, max(0, bottom))
        guard keyboardFrame != nil || height > 0 else { return }
        let start = keyboardFrame ?? CGRect(x: 0, y: bounds.height, width: bounds.width, height: 0)
        let end = CGRect(x: 0, y: bounds.height - height, width: bounds.width, height: height)
        guard start != end else { return }
        keyboardFrame = height > 0 ? end : nil
        NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: screen,
                                        userInfo: [UIResponder.keyboardFrameBeginUserInfoKey: start,
                                                   UIResponder.keyboardFrameEndUserInfoKey: end])
    }

    /// Each connected scene has one host window, including in split screen.
    open var isKeyWindow: Bool {
        guard let graph, let windowScene, windowScene.activationState != .unattached else { return false }
        return ViewGraph._live.contains { $0 === graph }
    }

    private weak var firstResponder: UIResponder?

    func takeFirstResponder(_ responder: UIResponder) -> Bool {
        if let old = firstResponder, old !== responder, !old.resignFirstResponder() { return false }
        firstResponder = responder
        return true
    }

    func releaseFirstResponder(_ responder: UIResponder) {
        if firstResponder === responder { firstResponder = nil }
    }

    private lazy var root = UIViewController()
    open var rootViewController: UIViewController? { root.hostWindow = self; return root }

}

@MainActor
open class UIScene: UIResponder {
    public enum ActivationState: Int, Sendable { case unattached = -1, foregroundActive, foregroundInactive, background }

    public let session: UISceneSession
    /// Made by the app (`UISceneConfiguration.delegateClass`).
    public internal(set) var delegate: AnyObject?

    init(session: UISceneSession) { self.session = session }

    public final class ConnectionOptions: NSObject {
        /// The quick action that started the app: none here.
        public let shortcutItem: UIApplicationShortcutItem? = nil
    }

    public nonisolated static let willConnectNotification = Notification.Name("UISceneWillConnectNotification")
    public nonisolated static let willEnterForegroundNotification = Notification.Name("UISceneWillEnterForegroundNotification")
    public nonisolated static let didActivateNotification = Notification.Name("UISceneDidActivateNotification")
    public nonisolated static let willDeactivateNotification = Notification.Name("UISceneWillDeactivateNotification")
    public nonisolated static let didEnterBackgroundNotification = Notification.Name("UISceneDidEnterBackgroundNotification")
    public nonisolated static let didDisconnectNotification = Notification.Name("UISceneDidDisconnectNotification")

    open var activationState: ActivationState { .unattached }
}

public final class UISceneSession: NSObject {
    public struct Role: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let windowApplication = Role(rawValue: "UIWindowSceneSessionRoleApplication")
    }

    /// New for each window and each start of the app. Apple's stays the same when a window comes back.
    public let persistentIdentifier = UUID().uuidString
    public let role = Role.windowApplication
}

public final class UIWindowScene: UIScene {
    private weak var only: UIWindow?
    private var disconnected = false
    private var lastPhase: ScenePhase?

    init(window: UIWindow) {
        only = window
        super.init(session: UISceneSession())
    }

    public var windows: [UIWindow] { only.map { [$0] } ?? [] }
    public var keyWindow: UIWindow? { windows.first { $0.isKeyWindow } }
    public override var activationState: ActivationState {
        guard !disconnected, let graph = only?.graph else { return .unattached }
        switch graph._environment.scenePhase {
        case .active: return .foregroundActive
        case .inactive: return .foregroundInactive
        case .background: return .background
        }
    }

    /// The app's delegate decides who the scene's delegate is.
    func connect() {
        let options = ConnectionOptions()
        if let type = UIApplication.shared.delegate?.application(.shared, configurationForConnecting: session, options: options).delegateClass {
            if let sceneType = type as? any UISceneDelegate.Type {
                let target = sceneType.init()
                delegate = target
                target.scene(self, willConnectTo: session, options: options)
            } else {
                note("UISceneConfiguration.delegateClass \(type)")
            }
        }
        NotificationCenter.default.post(name: UIScene.willConnectNotification, object: self)
    }

    /// Deliver "will" callbacks in the old state and "did" callbacks in the new
    /// one. A host can go directly from active to background or back.
    fileprivate func setPhase(_ phase: ScenePhase, in graph: ViewGraph) {
        guard !disconnected, lastPhase != phase else { return }
        let first = lastPhase == nil
        let old = lastPhase ?? .background
        lastPhase = phase
        let center = NotificationCenter.default
        let scene = delegate as? any UISceneDelegate
        let app = UIApplication.shared
        let fallback = scene == nil ? app.delegate : nil
        // Only the first window to enter or the last one to leave changes the app state.
        let others = ViewGraph._live.filter { $0 !== graph }.map(\._environment.scenePhase)
        let changesActive = !others.contains(.active)
        let changesForeground = changesActive && !others.contains(.inactive)
        if old == .active && phase != .active {
            scene?.sceneWillResignActive(self)
            center.post(name: UIScene.willDeactivateNotification, object: self)
            if changesActive {
                fallback?.applicationWillResignActive(app)
                center.post(name: UIApplication.willResignActiveNotification, object: app)
            }
        }
        if old == .background && phase != .background {
            scene?.sceneWillEnterForeground(self)
            center.post(name: UIScene.willEnterForegroundNotification, object: self)
            if !first && changesForeground {
                center.post(name: UIApplication.willEnterForegroundNotification, object: app)
                fallback?.applicationWillEnterForeground(app)
            }
        }
        if graph._environment.scenePhase != phase {
            graph.setEnvironment { $0.scenePhase = phase }
        }
        if phase == .active {
            scene?.sceneDidBecomeActive(self)
            center.post(name: UIScene.didActivateNotification, object: self)
            if changesActive {
                fallback?.applicationDidBecomeActive(app)
                center.post(name: UIApplication.didBecomeActiveNotification, object: app)
            }
        }
        if old != .background && phase == .background {
            scene?.sceneDidEnterBackground(self)
            center.post(name: UIScene.didEnterBackgroundNotification, object: self)
            if changesForeground {
                fallback?.applicationDidEnterBackground(app)
                center.post(name: UIApplication.didEnterBackgroundNotification, object: app)
            }
        }
    }

    fileprivate func disconnect() {
        guard !disconnected else { return }
        disconnected = true
        (delegate as? any UISceneDelegate)?.sceneDidDisconnect(self)
        NotificationCenter.default.post(name: UIScene.didDisconnectNotification, object: self)
        delegate = nil
    }
}

extension UIWindow {
    @_spi(Host) public static func setPhase(_ phase: ScenePhase, in graph: ViewGraph) {
        UIApplication.shared.finishLaunch()
        guard graph._isWindow else {
            graph.setEnvironment { $0.scenePhase = phase }
            return
        }
        of(graph).windowScene?.setPhase(phase, in: graph)
    }

    @_spi(Host) public static func disconnect(from graph: ViewGraph) {
        guard graph._isWindow, let scene = (graph._window as? UIWindow)?.windowScene else { return }
        scene.setPhase(.background, in: graph)
        scene.disconnect()
    }
}

extension UIApplication {
    /// A scene for each window.
    public var connectedScenes: Set<UIScene> {
        Set(ViewGraph._live.compactMap { graph in
            guard let scene = UIWindow.of(graph).windowScene, scene.activationState != .unattached else { return nil }
            return scene
        })
    }
}
