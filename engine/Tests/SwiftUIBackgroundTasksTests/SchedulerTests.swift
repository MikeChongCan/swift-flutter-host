import Foundation
import Testing
@_spi(FlutterBackend) @testable import SwiftUIBackgroundTasks

@Suite
struct SchedulerTests {
    private final class Recorder: @unchecked Sendable {
        let lock = NSLock()
        private var storage: [(BGTaskScheduler.Operation, Data)] = []
        let completed = DispatchSemaphore(value: 0)
        var calls: [(BGTaskScheduler.Operation, Data)] { lock.withLock { storage } }

        func send(_ operation: BGTaskScheduler.Operation, _ data: Data) -> Data? {
            lock.withLock { storage.append((operation, data)) }
            if operation == .complete { completed.signal() }
            if operation == .pending, let request = calls.first(where: { $0.0 == .submit }) {
                return Data([91]) + request.1 + Data([93])
            }
            return Data([0])
        }
    }

    @Test func snapshotsAndCancelsPendingRequests() async throws {
        let scheduler = BGTaskScheduler()
        let recorder = Recorder()
        scheduler.install(recorder.send)
        let request = BGProcessingTaskRequest(identifier: "process")
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = true
        request.earliestBeginDate = Date(timeIntervalSince1970: 2100000000)
        #expect(scheduler.register(forTaskWithIdentifier: request.identifier, using: nil) { _ in })
        #expect(!scheduler.register(forTaskWithIdentifier: request.identifier, using: nil) { _ in })
        try scheduler.submit(request)
        request.earliestBeginDate = nil
        request.requiresExternalPower = false
        let pending = await scheduler.pendingTaskRequests()
        let copy = try #require(pending.first as? BGProcessingTaskRequest)
        #expect(copy.identifier == "process")
        #expect(copy.requiresNetworkConnectivity && copy.requiresExternalPower)
        #expect(copy.earliestBeginDate?.timeIntervalSince1970 == 2100000000)
        scheduler.cancel(taskRequestWithIdentifier: copy.identifier)
        scheduler.cancelAllTaskRequests()
        #expect(recorder.calls.map(\.0) == [.submit, .pending, .cancel, .cancelAll])
        #expect(String(decoding: recorder.calls[2].1, as: UTF8.self) == "process")
    }

    @Test func unavailableOrRejectedRequestsThrow() {
        let request = BGAppRefreshTaskRequest(identifier: "refresh")
        let scheduler = BGTaskScheduler()
        func rejected(_ code: BGTaskScheduler.Error.Code) {
            do {
                try scheduler.submit(request)
                Issue.record("Unexpectedly submitted work")
            } catch let error as BGTaskScheduler.Error {
                #expect(error.code == code)
            } catch { Issue.record("Wrong error type") }
        }
        rejected(.notPermitted)
        #expect(scheduler.register(forTaskWithIdentifier: request.identifier, using: nil) { _ in })
        rejected(.unavailable)
        scheduler.install { _, _ in Data([2]) }
        rejected(.tooManyPendingTaskRequests)
    }

    @Test func clientsCanCatchSchedulerCodesWithoutCatchingOtherDomains() {
        func rejected(_ error: any Error) -> Bool {
            do { throw error }
            catch BGTaskScheduler.Error.notPermitted { return true }
            catch { return false }
        }
        let denied = BGTaskScheduler.Error(.notPermitted)
        #expect(rejected(denied))
        #expect(rejected(NSError(domain: BGTaskScheduler.errorDomain, code: denied.errorCode)))
        #expect(!rejected(NSError(domain: "Other", code: denied.errorCode)))
        #expect(!rejected(BGTaskScheduler.Error(.unavailable)))
        #expect(Set([denied, BGTaskScheduler.Error(.notPermitted)]).count == 1)
        #expect(BGTaskScheduler.Error.tooManyPendingTaskRequests == .tooManyPendingTaskRequests)
        #expect(BGTaskScheduler.Error.unavailable == .unavailable)
        #expect(BGTaskScheduler.Error.immediateRunIneligible == .immediateRunIneligible)
    }

    @Test func runningHandlerCanEnqueueItsSuccessorAndCompleteOnlyOnce() throws {
        let scheduler = BGTaskScheduler()
        let recorder = Recorder()
        scheduler.install(recorder.send)
        let queue = DispatchQueue(label: "test.worker")
        queue.suspend()
        let registered = scheduler.register(forTaskWithIdentifier: "refresh", using: queue) { task in
            dispatchPrecondition(condition: .onQueue(queue))
            #expect(task is BGAppRefreshTask)
            try? scheduler.submit(BGAppRefreshTaskRequest(identifier: task.identifier))
            task.setTaskCompleted(success: true)
            task.setTaskCompleted(success: false)
        }
        #expect(registered)
        #expect(!scheduler.launch(identifier: "unknown", processing: true, token: "old"))
        #expect(scheduler.launch(identifier: "refresh", processing: false, token: "one"))
        #expect(!scheduler.launch(identifier: "refresh", processing: false, token: "one"))
        queue.resume()
        #expect(recorder.completed.wait(timeout: .now() + 3) == .success)
        queue.sync {}
        scheduler.expire(token: "one")
        #expect(recorder.calls.map(\.0) == [.submit, .complete])
        let result = try #require(try JSONSerialization.jsonObject(with: recorder.calls[1].1) as? [String: Any])
        #expect(result["token"] as? String == "one")
        #expect(result["success"] as? Bool == true)
    }

    @Test func expirationIsScopedToTheExecutionAndLateCompletionIsIgnored() {
        let scheduler = BGTaskScheduler()
        let recorder = Recorder()
        scheduler.install(recorder.send)
        let queue = DispatchQueue(label: "test.expiry")
        let called = DispatchSemaphore(value: 0)
        let expired = DispatchSemaphore(value: 0)
        let delivered = DispatchSemaphore(value: 0)
        let registered = scheduler.register(forTaskWithIdentifier: "work", using: queue) { task in
            #expect(task is BGProcessingTask)
            task.expirationHandler = {
                expired.signal()
                task.setTaskCompleted(success: true)
            }
            called.signal()
        }
        #expect(registered)
        #expect(scheduler.launch(identifier: "work", processing: true, token: "run"))
        #expect(called.wait(timeout: .now() + 3) == .success)
        scheduler.expire(token: "wrong")
        scheduler.expire(token: "run") {
            dispatchPrecondition(condition: .onQueue(queue))
            #expect(expired.wait(timeout: .now()) == .success)
            delivered.signal()
        }
        scheduler.expire(token: "run")
        queue.sync {}
        #expect(delivered.wait(timeout: .now()) == .success)
        #expect(expired.wait(timeout: .now()) == .timedOut)
        #expect(recorder.calls.isEmpty)
    }
}
