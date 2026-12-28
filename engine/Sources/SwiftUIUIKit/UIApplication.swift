import Foundation
import _SwiftUICore

@MainActor
public final class UIApplication: NSObject {
    public static let shared = UIApplication()

    /// The one of `UIApplicationDelegateAdaptor`, which keeps it.
    public private(set) weak var delegate: (any UIApplicationDelegate)?
    private var owned: AnyObject?
    private var lastTask = 0

    func own(_ delegate: any UIApplicationDelegate) { (self.delegate, owned) = (delegate, delegate) }

    public struct LaunchOptionsKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
    }

    public enum State: Int, Sendable { case active, inactive, background }

    /// Of the window that is most in front. Without a window: in the background.
    public var applicationState: State {
        let phases = ViewGraph._live.map(\._environment.scenePhase)
        return phases.contains(.active) ? .active : phases.contains(.inactive) ? .inactive : .background
    }

    public var shortcutItems: [UIApplicationShortcutItem]? {
        didSet {
            #if os(Android)
            pendingShortcuts = true
            connectShortcuts()
            #else
            if shortcutItems?.isEmpty == false { note("UIApplication.shortcutItems") }
            #endif
        }
    }

    private var pendingShortcuts = false
    private weak var listening: (any RenderBackend)?

    func connectShortcuts() {
        guard let backend = ViewGraph._live.last?._backend else { return }
        if pendingShortcuts {
            let items = shortcutItems ?? []
            if items.contains(where: { $0.icon != nil }) { note("UIApplicationShortcutIcon system image") }
            let options = ["types": items.map(\.type), "titles": items.map(\.localizedTitle),
                           "subtitles": items.map { $0.localizedSubtitle ?? "" }]
            pendingShortcuts = false
            if !backend.systemActivity("shortcuts", options: options, completion: { _ in }) { note("UIApplication.shortcutItems") }
        }
        guard listening !== backend else { return }
        listening = backend
        if !backend.systemActivity("shortcutTap", options: [:], completion: { [weak self, weak backend] values in
            guard let self, let backend, self.listening === backend else { return }
            self.listening = nil
            guard let values, values.count == 3 else { return }
            let item = UIApplicationShortcutItem(type: values[0], localizedTitle: values[1],
                                                localizedSubtitle: values[2].isEmpty ? nil : values[2])
            self.perform(item)
            self.connectShortcuts()
        }) {
            listening = nil
            note("UIApplication shortcut delivery")
        }
    }

    func perform(_ item: UIApplicationShortcutItem) {
        let done: (Bool) -> Void = { handled in if !handled { note("Unhandled launcher shortcut") } }
        if let graph = ViewGraph._live.last, let scene = UIWindow.of(graph).windowScene,
           let target = scene.delegate as? any UIWindowSceneDelegate {
            target.windowScene(scene, performActionFor: item, completionHandler: done)
        } else if let delegate {
            delegate.application(self, performActionFor: item, completionHandler: done)
        } else { done(false) }
    }

    /// Reported. The system may stop the app in the background at any time: the task gives no time, and `handler` is never called.
    public func beginBackgroundTask(withName taskName: String? = nil, expirationHandler handler: (@MainActor @Sendable () -> Void)? = nil) -> UIBackgroundTaskIdentifier {
        note("UIApplication.beginBackgroundTask")
        lastTask += 1
        return UIBackgroundTaskIdentifier(rawValue: lastTask)
    }

    public func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {}

    public struct NoRemoteNotifications: LocalizedError {
        public var errorDescription: String? { "Remote notifications are not supported on this system." }
    }

    /// Reported, and the delegate hears that it failed.
    public func registerForRemoteNotifications() {
        note("UIApplication.registerForRemoteNotifications")
        DispatchQueue.main.async { [self] in delegate?.application(self, didFailToRegisterForRemoteNotificationsWithError: NoRemoteNotifications()) }
    }

    #if os(Android)
    /// Posted by the Flutter host for system clock, time zone, and local day changes.
    public nonisolated static let significantTimeChangeNotification = Notification.Name("UIApplicationSignificantTimeChangeNotification")
    #else
    public nonisolated static var significantTimeChangeNotification: Notification.Name { neverPosted("UIApplicationSignificantTimeChangeNotification") }
    #endif

    public struct OpenExternalURLOptionsKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
    }

    /// The address of the app's own page in the system's settings, for `open`.
    public nonisolated static let openSettingsURLString = "app-settings:"

    /// `completion`: whether the link was opened, as far as the backend knows; false if there is no window yet.
    public func open(_ url: URL, options: [OpenExternalURLOptionsKey: Any] = [:], completionHandler completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        if ViewGraph._live.isEmpty { completion?(false) }
        withBackend("UIApplication.open") { $0.openURL(url) { completion?($0) } }
    }
}
