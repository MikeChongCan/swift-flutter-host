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

    public nonisolated static let didFinishLaunchingNotification = Notification.Name("UIApplicationDidFinishLaunchingNotification")
    public nonisolated static let willEnterForegroundNotification = Notification.Name("UIApplicationWillEnterForegroundNotification")
    public nonisolated static let didBecomeActiveNotification = Notification.Name("UIApplicationDidBecomeActiveNotification")
    public nonisolated static let willResignActiveNotification = Notification.Name("UIApplicationWillResignActiveNotification")
    public nonisolated static let didEnterBackgroundNotification = Notification.Name("UIApplicationDidEnterBackgroundNotification")

    private var launched = false
    func finishLaunch() {
        guard !launched else { return }
        launched = true
        NotificationCenter.default.post(name: Self.didFinishLaunchingNotification, object: self)
    }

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

    /// The app supplies its native notification transport and calls the reply with its token.
    public struct RemoteNotificationRegistration {
        public let register: @MainActor (@escaping @Sendable (Result<Data, any Error>) -> Void) -> Void
        public let unregister: @MainActor () -> Void

        public init(register: @escaping @MainActor (@escaping @Sendable (Result<Data, any Error>) -> Void) -> Void,
                    unregister: @escaping @MainActor () -> Void) {
            self.register = register
            self.unregister = unregister
        }
    }

    public var remoteNotificationRegistration: RemoteNotificationRegistration? {
        didSet {
            cancelRemoteNotificationRegistration()
            oldValue?.unregister()
        }
    }
    public private(set) var isRegisteredForRemoteNotifications = false
    private var requestingRemoteToken = false
    private var remoteNotificationRequest = 0

    public func registerForRemoteNotifications() {
        guard !requestingRemoteToken else { return }
        requestingRemoteToken = true
        remoteNotificationRequest += 1
        let request = remoteNotificationRequest
        let reply: @Sendable (Result<Data, any Error>) -> Void = { [weak self] result in
            DispatchQueue.main.async { self?.finishRemoteRegistration(request, result) }
        }
        if let provider = remoteNotificationRegistration {
            provider.register(reply)
        } else {
            note("UIApplication.registerForRemoteNotifications")
            reply(.failure(NoRemoteNotifications()))
        }
    }

    private struct EmptyRemoteNotificationToken: LocalizedError {
        var errorDescription: String? { "The notification provider returned an empty device token." }
    }

    private func finishRemoteRegistration(_ request: Int, _ result: Result<Data, any Error>) {
        guard request == remoteNotificationRequest, requestingRemoteToken else { return }
        requestingRemoteToken = false
        switch result {
        case .success(let token) where !token.isEmpty:
            isRegisteredForRemoteNotifications = true
            delegate?.application(self, didRegisterForRemoteNotificationsWithDeviceToken: token)
        case .success:
            isRegisteredForRemoteNotifications = false
            delegate?.application(self, didFailToRegisterForRemoteNotificationsWithError: EmptyRemoteNotificationToken())
        case .failure(let error):
            isRegisteredForRemoteNotifications = false
            delegate?.application(self, didFailToRegisterForRemoteNotificationsWithError: error)
        }
    }

    public func unregisterForRemoteNotifications() {
        cancelRemoteNotificationRegistration()
        remoteNotificationRegistration?.unregister()
    }

    private func cancelRemoteNotificationRegistration() {
        remoteNotificationRequest += 1
        requestingRemoteToken = false
        isRegisteredForRemoteNotifications = false
    }

    @MainActor private final class NotificationFetchCompletion {
        var action: ((UIBackgroundFetchResult) -> Void)?
        init(_ action: @escaping (UIBackgroundFetchResult) -> Void) { self.action = action }

        func finish(_ result: UIBackgroundFetchResult) {
            let action = self.action
            self.action = nil
            action?(result)
        }
    }

    /// Called by the app's transport when it receives a remote notification.
    public func receiveRemoteNotification(_ userInfo: [AnyHashable: Any],
                                          completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard let delegate else { completionHandler(.noData); return }
        let reply = NotificationFetchCompletion(completionHandler)
        let complete: @Sendable (UIBackgroundFetchResult) -> Void = { result in
            DispatchQueue.main.async { reply.finish(result) }
        }
        delegate.application(self, didReceiveRemoteNotification: userInfo, fetchCompletionHandler: complete)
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
