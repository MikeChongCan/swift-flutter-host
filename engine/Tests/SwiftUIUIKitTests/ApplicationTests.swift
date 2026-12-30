import Foundation
import SwiftUIHeadless
@testable import SwiftUIUIKit
import Testing
@testable import _SwiftUICore

@MainActor private var heard: [String] = []

private final class Delegate: NSObject, UIApplicationDelegate {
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
            #expect(heard == ["scene, no action"])
            #expect(UIWindow.of(host.graph).windowScene?.delegate is SceneDelegate)
            #expect(heard == ["scene, no action"])
            let item = TestHost { ViewGraph(rootView: Text("item"), backend: $0, _isWindow: false) }
            #expect(heard == ["scene, no action"] && UIApplication.shared.connectedScenes.count == 1)
            withExtendedLifetime(item) {}
            UIApplication.shared.perform(UIApplicationShortcutItem(type: "new", localizedTitle: "New"))
            #expect(heard == ["scene, no action", "new"])

            heard = []
            #expect(Shared.notes { UIApplication.shared.registerForRemoteNotifications() } == ["UIApplication.registerForRemoteNotifications"])
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
            #expect(heard == ["Remote notifications are not supported on this system."])

            // A Flutter app can supply a root view directly without calling AppRuntime.prepare.
            host.graph.tearDown()
            heard = []
            let direct = TestHost { ViewGraph(rootView: DirectRoot(), backend: $0) }
            #expect(heard == ["direct launch", "direct window"])
            direct.graph.tearDown()
            let next = TestHost { ViewGraph(rootView: DirectRoot(), backend: $0) }
            #expect(heard == ["direct launch", "direct window", "direct window"])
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
