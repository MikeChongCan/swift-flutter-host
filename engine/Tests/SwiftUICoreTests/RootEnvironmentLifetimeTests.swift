import SwiftUIHeadless
import Testing
import _SwiftUICore

@MainActor
struct RootEnvironmentLifetimeTests {
    private final class Token {}
    private enum Item: EnvironmentKey {
        static var defaultValue: Token? { nil }
    }

    @Test func resumingAWindowDoesNotKeepItsPriorPhasesAndColorSchemes() {
        let host = TestHost(Text("Home"), interfaceFamily: .phone)
        let graph = host.graph
        func cycle() {
            for phase in [ScenePhase.inactive, .background, .inactive, .active] {
                graph.setEnvironment { $0.scenePhase = phase }
            }
        }
        cycle()
        let warm = graph._environment._entryCount
        for _ in 0..<300 { cycle() }
        let current = graph._environment
        #expect(current.scenePhase == .active)
        #expect(current._entryCount == warm)
    }

    @Test func overwritingAValuePreservesOldSnapshotsButDoesNotKeepThemAlive() {
        let host = TestHost(Text("Home"), interfaceFamily: .phone)
        let graph = host.graph
        graph.setEnvironment {
            $0[Item.self] = Token()
            $0.layoutDirection = .rightToLeft
        }
        var snapshot: EnvironmentValues? = graph._environment
        weak var prior: Token?
        prior = snapshot?[Item.self]
        graph.setEnvironment {
            $0[Item.self] = Token()
            $0[Item.self] = nil
            $0.scenePhase = .inactive
        }
        #expect(prior != nil && snapshot?[Item.self] === prior)
        #expect(graph._environment[Item.self] == nil)
        #expect(graph._environment.layoutDirection == .rightToLeft)
        snapshot = nil
        host.flush()
        #expect(prior == nil)
    }
}
