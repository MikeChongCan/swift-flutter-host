import Foundation
import SwiftUIHeadless
@_spi(Host) @testable import SwiftUIUIKit
import Testing
@testable import _SwiftUICore

@MainActor private var heard: [String] = []

private final class Delegate: NSObject, UIApplicationDelegate {
    func applicationDidBecomeActive(_ application: UIApplication) { heard.append("duplicate activation") }
    func applicationDidEnterBackground(_ application: UIApplication) { heard.append("duplicate background") }
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        heard.append("launched")
        application.shortcutItems = [UIApplicationShortcutItem(type: "new", localizedTitle: "New", localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "plus"))]
        return true
    }
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        heard.append("scene, \(options.shortcutItem == nil ? "no action" : "action")")
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) { heard.append(error.localizedDescription) }
}

private final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        heard.append(scene.session === session ? "connected" : "wrong session")
    }
    func sceneWillEnterForeground(_ scene: UIScene) { heard.append("foreground") }
    func sceneDidBecomeActive(_ scene: UIScene) { heard.append("active \(scene.activationState == .foregroundActive)") }
    func sceneWillResignActive(_ scene: UIScene) { heard.append("resign \(scene.activationState == .foregroundActive)") }
    func sceneDidEnterBackground(_ scene: UIScene) { heard.append("background \(scene.activationState == .background)") }
    func sceneDidDisconnect(_ scene: UIScene) { heard.append("disconnect \(scene.activationState == .unattached)") }
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        heard.append(shortcutItem.type)
        completionHandler(true)
    }
}

private struct TestApp: App {
    @UIApplicationDelegateAdaptor(Delegate.self) private var delegate
    init() { heard.append("app") }
    var body: some Scene {
        heard.append("body, \(delegate === UIApplication.shared.delegate)")
        return WindowGroup { Text("a") }
    }
}

private final class DirectDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, willFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        heard.append("direct prepare")
        return true
    }
    func applicationWillEnterForeground(_ application: UIApplication) { heard.append("app foreground") }
    func applicationDidBecomeActive(_ application: UIApplication) { heard.append("app active") }
    func applicationWillResignActive(_ application: UIApplication) { heard.append("app resign") }
    func applicationDidEnterBackground(_ application: UIApplication) { heard.append("app background") }
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        heard.append("direct launch")
        return true
    }
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        heard.append("direct window")
        return UISceneConfiguration(name: nil, sessionRole: session.role)
    }
}

private struct DirectRoot: View {
    @UIApplicationDelegateAdaptor(DirectDelegate.self) private var delegate
    var body: some View { Text("Direct") }
}

extension Shared {
    @MainActor @Suite(.enabled(if: Shared.canShowViews)) struct ApplicationTests {
        /// One test, because a process has one application.
        @Test func theDelegateHearsOfTheLaunchTheWindowAndTheFailure() async {
            #expect(Shared.notes { _ = AppRuntime.prepare(TestApp.self) } == ["UIApplication.shortcutItems"])
            // The engine reads the body once for the scenes and once for the commands.
            #expect(heard.prefix(3) == ["app", "launched", "body, true"] && !heard.dropFirst(3).contains("launched"))
            #expect(UIApplication.shared.shortcutItems?.map(\.type) == ["new"])

            heard = []
            let host = TestHost { ViewGraph(rootView: Text("a"), backend: $0) }
            // Nobody asked for the window.
            #expect(heard == ["scene, no action", "connected"])
            #expect(UIWindow.of(host.graph).windowScene?.delegate is SceneDelegate)
            #expect(heard == ["scene, no action", "connected"])
            let item = TestHost { ViewGraph(rootView: Text("item"), backend: $0, _isWindow: false) }
            #expect(heard == ["scene, no action", "connected"] && UIApplication.shared.connectedScenes.count == 1)
            withExtendedLifetime(item) {}
            UIApplication.shared.perform(UIApplicationShortcutItem(type: "new", localizedTitle: "New"))
            #expect(heard == ["scene, no action", "connected", "new"])

            heard = []
            let center = NotificationCenter.default
            let appObserver = center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: UIApplication.shared, queue: nil) { _ in
                MainActor.assumeIsolated { heard.append("app notification") }
            }
            let sceneObserver = center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: UIWindow.of(host.graph).windowScene, queue: nil) { _ in
                MainActor.assumeIsolated { heard.append("scene notification") }
            }
            for phase: ScenePhase in [.active, .active, .inactive, .background, .background, .active] {
                UIWindow.setPhase(phase, in: host.graph)
            }
            UIWindow.disconnect(from: host.graph)
            UIWindow.disconnect(from: host.graph)
            #expect(UIApplication.shared.connectedScenes.isEmpty)
            #expect(UIWindow.of(host.graph).windowScene?.keyWindow == nil)
            #expect(!UIWindow.of(host.graph).isKeyWindow)
            center.removeObserver(appObserver)
            center.removeObserver(sceneObserver)
            #expect(heard == [
                "foreground", "active true", "app notification", "resign true", "background true", "scene notification",
                "foreground", "active true", "app notification", "resign true", "background true", "scene notification", "disconnect true"
            ])

            heard = []
            #expect(Shared.notes { UIApplication.shared.registerForRemoteNotifications() } == ["UIApplication.registerForRemoteNotifications"])
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
            #expect(heard == ["Remote notifications are not supported on this system."])

            // A Flutter app can supply a root view directly without calling AppRuntime.prepare.
            host.graph.tearDown()
            heard = []
            let direct = TestHost { ViewGraph(rootView: DirectRoot(), backend: $0) }
            #expect(heard == ["direct prepare", "direct launch", "direct window"])
            direct.graph.tearDown()
            let next = TestHost { ViewGraph(rootView: DirectRoot(), backend: $0) }
            #expect(heard == ["direct prepare", "direct launch", "direct window", "direct window"])
            heard = []
            for phase: ScenePhase in [.background, .inactive, .active, .background] {
                UIWindow.setPhase(phase, in: next.graph)
            }
            #expect(heard == ["app foreground", "app active", "app resign", "app background"])
            next.graph.tearDown()
        }

        @Test func backgroundTasksHaveTheirOwnNumbersAndAreReported() {
            var tasks: [UIBackgroundTaskIdentifier] = []
            #expect(Shared.notes { for _ in 0..<2 { tasks.append(UIApplication.shared.beginBackgroundTask(withName: "a") {}) } } == ["UIApplication.beginBackgroundTask"])
            #expect(Set(tasks).count == 2 && !tasks.contains(.invalid))
            for task in tasks { UIApplication.shared.endBackgroundTask(task) }
        }

        @Test func theStateIsThatOfTheWindows() {
            #expect(UIApplication.shared.applicationState == .background)
            let host = TestHost { ViewGraph(rootView: Text("a"), backend: $0) }
            #expect(UIApplication.shared.applicationState == .active)
            host.graph.setEnvironment { $0.scenePhase = .inactive }
            #expect(UIApplication.shared.applicationState == .inactive)
        }
    }
}
