import Foundation
import Testing
@testable import FlutterBackend
import SwiftUIBackgroundTasks
@_spi(FlutterBackend) @testable import _SwiftUICore

extension SessionTests {
    @Test func backgroundLaunchRunsRegistrationWithoutOpeningAWindow() {
        var launched = false
        let text = FixedText()
        AppRuntime._whenLaunched { launched = true }
        let cold = Session(id: 89, measurer: text, size: .zero, pixelRatio: 1, time: 0, phase: .background) { backend in
            ViewGraph.forBackgroundTask { ViewGraph(rootView: Text("Worker"), backend: backend) }
        }
        #expect(launched)
        #expect(cold.graph._environment.scenePhase == .background)
        #expect(!cold.graph._isWindow && cold.graph._window == nil)
        #expect(!ViewGraph._live.contains { $0 === cold.graph })
        #expect(!cold.requestFrame() && cold.takeBatch() == nil && text.count == 0)
        cold.tearDown()

        let window = session(Text("Window"))
        defer { window.tearDown() }
        #expect(window.graph._isWindow && window.requestFrame())
        #expect(frame(window, 110).texts.values.contains("Window"))
    }
}

struct BackgroundTaskTests {
    @Test func onlyRegisteredAttemptsRunAndExpire() {
        let name = "test.工"
        let queue = DispatchQueue(label: "background.task.test")
        let started = DispatchSemaphore(value: 0)
        let expired = DispatchSemaphore(value: 0)
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: name, using: queue) { task in
            dispatchPrecondition(condition: .onQueue(queue))
            #expect(task.identifier == name && task is BGProcessingTask)
            task.expirationHandler = { expired.signal() }
            started.signal()
        }
        #expect(registered)
        func deliver(_ id: String, _ token: Int64) -> Bool {
            Array(id.utf8).withUnsafeBufferPointer { sf_background_event(token, $0.baseAddress, Int32($0.count), true) }
        }
        #expect(!deliver("unknown", 1))
        #expect(!deliver(name, 0))
        #expect(deliver(name, 41))
        #expect(!deliver(name, 41))
        #expect(started.wait(timeout: .now() + 2) == .success)
        #expect(sf_background_event(42, nil, 0, false))
        #expect(expired.wait(timeout: .now()) == .timedOut)
        #expect(sf_background_event(41, nil, 0, false))
        #expect(expired.wait(timeout: .now() + 2) == .success)
        #expect(sf_background_event(41, nil, 0, false))
        queue.sync {}
        #expect(expired.wait(timeout: .now()) == .timedOut)
    }
}
