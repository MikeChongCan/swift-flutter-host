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

    /// The newest window has the keyboard.
    open var isKeyWindow: Bool { graph != nil && graph === ViewGraph._live.last }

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

    init(window: UIWindow) {
        only = window
        super.init(session: UISceneSession())
    }

    public var windows: [UIWindow] { only.map { [$0] } ?? [] }
    public var keyWindow: UIWindow? { windows.first { $0.isKeyWindow } }
    public override var activationState: ActivationState {
        guard let graph = only?.graph else { return .unattached }
        switch graph._environment.scenePhase {
        case .active: return .foregroundActive
        case .inactive: return .foregroundInactive
        case .background: return .background
        }
    }

    /// The app's delegate decides who the scene's delegate is.
    func connect() {
        guard let app = UIApplication.shared.delegate else { return }
        guard let type = app.application(.shared, configurationForConnecting: session, options: ConnectionOptions()).delegateClass else { return }
        guard let type = type as? any UIWindowSceneDelegate.Type else { note("UISceneConfiguration.delegateClass \(type)"); return }
        delegate = type.init()
    }
}

extension UIApplication {
    /// A scene for each window.
    public var connectedScenes: Set<UIScene> { Set(ViewGraph._live.compactMap { UIWindow.of($0).windowScene }) }
}
