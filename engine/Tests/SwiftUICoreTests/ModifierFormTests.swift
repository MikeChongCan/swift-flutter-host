import Foundation
import Observation
import Testing
import SwiftUIHeadless
import _SwiftUICore

@MainActor
struct ModifierFormTests {
    @Test func fixedContentUsesTheRequestedAlignmentInTheExpandedRegion() throws {
        func y(_ alignment: Alignment?) throws -> CGFloat {
            let backend = HeadlessBackend(interfaceFamily: .phone)
            let content = Color.red.frame(height: 50)
                .ignoresSafeArea(.container, edges: .top, alignment: alignment)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            let graph = ViewGraph(rootView: content, backend: backend,
                                  proposedSize: ProposedViewSize(width: 220, height: 200))
            graph.setSafeAreaInsets(container: EdgeInsets(top: 24), keyboard: EdgeInsets())
            graph.update()
            return try #require(backend.root.allDescendants.first { $0.isFill }).absoluteFrame.minY
        }
        #expect(try y(.top) == 0)
        #expect(try y(nil) == 12)
        #expect(try y(.bottom) == 24)
    }

    @Test func centeredPreferencesDrawOnBothSidesOfTheirSource() throws {
        struct NumberKey: PreferenceKey {
            static let defaultValue = 0
            static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() }
        }
        let host = TestHost(Text("middle")
            .frame(width: 180, height: 60)
            .preference(key: NumberKey.self, value: 7)
            .backgroundPreferenceValue(NumberKey.self) { Text("back \($0)") }
            .overlayPreferenceValue(NumberKey.self) { Text("front \($0)") })
        #expect(host.texts == ["back 7", "middle", "front 7"])
        let middle = try #require(host.view(withText: "middle"))
        for name in ["back 7", "front 7"] {
            let view = try #require(host.view(withText: name))
            #expect(abs(view.absoluteFrame.midX - middle.absoluteFrame.midX) < 0.01)
            #expect(abs(view.absoluteFrame.midY - middle.absoluteFrame.midY) < 0.01)
        }
    }
}

@available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
private final class TrackedExecutor: TaskExecutor {
    private let count = NSLock()
    private nonisolated(unsafe) var jobs = 0

    var seen: Int { count.withLock { jobs } }
    func enqueue(_ job: consuming ExecutorJob) {
        count.withLock { jobs += 1 }
        let work = UnownedJob(job)
        DispatchQueue.global().async { work.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}

extension ModifierFormTests {
    @MainActor @Observable final class TaskState {
        var id = 0
        var started: [Int] = []
        var cancelled: [Int] = []
        var initialRuns = 0
    }

    @Test @available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
    func preferredExecutorReceivesJobsAndRestartCancelsThePreviousTask() async throws {
        struct Page: View {
            let state: TaskState
            let executor: TrackedExecutor
            var body: some View {
                let id = state.id
                Text("visible")
                    .task(name: "single", executorPreference: executor) { @MainActor in
                        if #available(macOS 26, *) { #expect(Task.name == "single") }
                        state.initialRuns += 1
                    }
                    .task(id: id, name: "restart", executorPreference: executor) { @MainActor in
                        if #available(macOS 26, *) { #expect(Task.name == "restart") }
                        state.started.append(id)
                        if id == 0 {
                            do { try await Task.sleep(for: .seconds(30)) }
                            catch is CancellationError { state.cancelled.append(id) }
                            catch { Issue.record(error) }
                        }
                    }
            }
        }
        let state = TaskState(), executor = TrackedExecutor()
        let host = TestHost(Page(state: state, executor: executor))
        for _ in 0..<200 where state.started.isEmpty || state.initialRuns == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(!state.started.isEmpty)
        state.id = 1
        host.flush()
        for _ in 0..<200 where state.cancelled.isEmpty || state.started.count < 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(state.started == [0, 1])
        #expect(state.cancelled == [0])
        #expect(state.initialRuns == 1)
        #expect(executor.seen >= 3)
    }
}
