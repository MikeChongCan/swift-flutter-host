import Foundation
import _SwiftUICore

/// Application events forwarded by the Swift host and by the app's remote notification transport.
public protocol UIApplicationDelegate: AnyObject {
    /// `UIApplicationDelegateAdaptor` makes the delegate. Off Apple platforms `NSObject` does not promise this for its subclasses, so the class
    /// must be `final` or have a `required init()`. And so only the methods are on the main actor, not the whole class as with Apple's: a class
    /// on an actor does not inherit an initializer that fits.
    init()
    @MainActor func application(_ application: UIApplication, willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool
    @MainActor func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool
    @MainActor func applicationWillEnterForeground(_ application: UIApplication)
    @MainActor func applicationDidBecomeActive(_ application: UIApplication)
    @MainActor func applicationWillResignActive(_ application: UIApplication)
    @MainActor func applicationDidEnterBackground(_ application: UIApplication)
    @MainActor func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration
    @MainActor func application(_ application: UIApplication, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void)
    @MainActor func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void)
    @MainActor func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data)
    @MainActor func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error)
    @MainActor func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void)
}

@MainActor
extension UIApplicationDelegate {
    public func application(_ application: UIApplication, willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool { true }
    public func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool { true }
    public func applicationWillEnterForeground(_ application: UIApplication) {}
    public func applicationDidBecomeActive(_ application: UIApplication) {}
    public func applicationWillResignActive(_ application: UIApplication) {}
    public func applicationDidEnterBackground(_ application: UIApplication) {}
    public func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
    }
    public func application(_ application: UIApplication, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) { completionHandler(false) }
    public func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) { completionHandler() }
    public func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {}
    public func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {}
    public func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) { completionHandler(.noData) }
}

public enum UIBackgroundFetchResult: UInt, Sendable { case newData, noData, failed }

/// Makes the app's delegate once. It hears of the launch when the `App` value is there, before the first window.
@MainActor @propertyWrapper
public struct UIApplicationDelegateAdaptor<DelegateType: NSObject & UIApplicationDelegate> {
    public let wrappedValue: DelegateType

    public init(_ delegateType: DelegateType.Type = DelegateType.self) {
        if let existing = UIApplication.shared.delegate as? DelegateType {
            wrappedValue = existing
            return
        }
        func make<D: UIApplicationDelegate>(_ type: D.Type) -> D { type.init() }
        let delegate = make(delegateType)
        wrappedValue = delegate
        UIApplication.shared.own(delegate)
        ViewGraph._willShowWindow = { graph in
            _ = UIWindow.of(graph)
            #if os(Android)
            UIApplication.shared.connectShortcuts()
            #endif
        }
        AppRuntime._whenLaunched {
            _ = delegate.application(.shared, willFinishLaunchingWithOptions: nil)
            _ = delegate.application(.shared, didFinishLaunchingWithOptions: nil)
            UIApplication.shared.finishLaunch()
        }
    }
}

public final class UISceneConfiguration: NSObject {
    public let name: String?
    public let role: UISceneSession.Role
    /// Made for each window. Any class that does not conform to `UISceneDelegate` is ignored and reported.
    public var delegateClass: AnyClass?
    public init(name: String?, sessionRole: UISceneSession.Role) { (self.name, role) = (name, sessionRole) }
}

public protocol UISceneDelegate: AnyObject {
    /// The scene makes it. The class must be `final` or have a `required init()`.
    init()
    @MainActor func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions)
    @MainActor func sceneWillEnterForeground(_ scene: UIScene)
    @MainActor func sceneDidBecomeActive(_ scene: UIScene)
    @MainActor func sceneWillResignActive(_ scene: UIScene)
    @MainActor func sceneDidEnterBackground(_ scene: UIScene)
    @MainActor func sceneDidDisconnect(_ scene: UIScene)
}

@MainActor
extension UISceneDelegate {
    public func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {}
    public func sceneWillEnterForeground(_ scene: UIScene) {}
    public func sceneDidBecomeActive(_ scene: UIScene) {}
    public func sceneWillResignActive(_ scene: UIScene) {}
    public func sceneDidEnterBackground(_ scene: UIScene) {}
    public func sceneDidDisconnect(_ scene: UIScene) {}
}

public protocol UIWindowSceneDelegate: UISceneDelegate {
    /// The Android launcher sends dynamic shortcut taps here.
    @MainActor func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void)
}

@MainActor
extension UIWindowSceneDelegate {
    public func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) { completionHandler(false) }
}

public final class UIApplicationShortcutIcon: NSObject, Sendable {
    public let systemImageName: String
    public init(systemImageName: String) { self.systemImageName = systemImageName }
}

public final class UIApplicationShortcutItem: NSObject {
    public let type: String, localizedTitle: String, localizedSubtitle: String?, icon: UIApplicationShortcutIcon?
    public init(type: String, localizedTitle: String, localizedSubtitle: String? = nil, icon: UIApplicationShortcutIcon? = nil) {
        (self.type, self.localizedTitle, self.localizedSubtitle, self.icon) = (type, localizedTitle, localizedSubtitle, icon)
    }
}

public struct UIBackgroundTaskIdentifier: RawRepresentable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let invalid = UIBackgroundTaskIdentifier(rawValue: 0)
}
