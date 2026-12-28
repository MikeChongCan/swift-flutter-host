import Observation
import SwiftUIHeadless
import Testing
import _SwiftUICore

@MainActor
struct SceneChangeTests {
    @Observable final class Model {
        var progress = 0
        var phases: [ScenePhase] = []
        var previous: [ScenePhase] = []
        var completed: [Int] = []
    }

    private struct ObservedScene: Scene {
        let model: Model
        @Environment(\.scenePhase) private var phase

        var body: some Scene {
            WindowGroup { Text("Window") }
                .onChange(of: phase, initial: true) { old, new in
                    model.previous.append(old)
                    model.phases.append(new)
                }
                .defaultSize(width: 240, height: 400)
                .onChange(of: model.progress) { model.completed.append(model.progress) }
        }
    }

    @Test func eachWindowStartsFromItsOwnPhaseAndDeliversOnlySettledChanges() throws {
        let model = Model()
        var windows: [WindowDescription] = []
        ObservedScene(model: model).environment(\.scenePhase, .inactive)._collectWindows(into: &windows)
        let window = try #require(windows.first)
        let first = TestHost(graph: window.makeGraph)
        let second = TestHost(graph: window.makeGraph)
        #expect(model.phases == [.inactive, .inactive])
        #expect(model.previous == [.inactive, .inactive])
        first.graph.setEnvironment { $0.scenePhase = .background }
        first.graph.setEnvironment { $0.scenePhase = .inactive }
        first.flush()
        #expect(model.phases.count == 2)
        first.graph.setEnvironment { $0.scenePhase = .active }
        first.flush()
        second.graph.setEnvironment { $0.scenePhase = .background }
        second.flush()
        #expect(model.phases == [.inactive, .inactive, .active, .background])
        #expect(model.previous == [.inactive, .inactive, .inactive, .inactive])
    }

    @Test func observableSceneValueChangesEvenWhenTheWindowContentDoesNotReadIt() throws {
        let model = Model()
        var windows: [WindowDescription] = []
        ObservedScene(model: model)._collectWindows(into: &windows)
        let window = try #require(windows.first)
        let host = TestHost(graph: window.makeGraph)
        #expect(model.completed.isEmpty)
        model.progress = 1
        model.progress = 2
        host.flush()
        #expect(model.completed == [2])
        host.graph.setEnvironment { $0.scenePhase = .inactive }
        host.flush()
        #expect(model.completed == [2])
    }
}
