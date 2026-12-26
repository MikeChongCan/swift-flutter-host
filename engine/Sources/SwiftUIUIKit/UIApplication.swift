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

    /// Kept, but the system shows no quick actions: reported unless empty.
    public var shortcutItems: [UIApplicationShortcutItem]? {
        didSet { if shortcutItems?.isEmpty == false { note("UIApplication.shortcutItems") } }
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

    /// Never posted here, and reported when an app asks for it.
    public nonisolated static var significantTimeChangeNotification: Notification.Name { neverPosted("UIApplicationSignificantTimeChangeNotification") }

    public struct OpenExternalURLOptionsKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
    }

    /// The address of the app's own page in the system's settings, for `open`.
    public nonisolated static let openSettingsURLString = "app-settings:"

    /// `completion`: false if there is no window yet, else true, also if the system knows no app for the link.
    public func open(_ url: URL, options: [OpenExternalURLOptionsKey: Any] = [:], completionHandler completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        let hasWindow = !ViewGraph._live.isEmpty
        if hasWindow, url.absoluteString == Self.openSettingsURLString {
            // No backend knows this address.
            note("UIApplication.openSettingsURLString")
            completion?(false)
            return
        }
        withBackend("UIApplication.open") { $0.openURL(url) }
        completion?(hasWindow)
    }
}
