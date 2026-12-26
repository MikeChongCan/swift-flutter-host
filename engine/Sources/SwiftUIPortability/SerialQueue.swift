// `DispatchSerialQueue`, the queue of an actor's `unownedExecutor`. Apple's Dispatch has it as a class of its own; here every queue can be
// an executor, so it also goes wherever a `DispatchQueue` is asked for (`dispatchPrecondition(condition: .onQueue(queue))`).
#if !canImport(ObjectiveC)
import Dispatch

/// Never make it with `.concurrent`: Apple's cannot be, and here nothing would stop it.
public typealias DispatchSerialQueue = DispatchQueue

extension DispatchQueue: @retroactive Executor {}
extension DispatchQueue: @retroactive SerialExecutor {
    public func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        async { job.runSynchronously(on: self.asUnownedSerialExecutor()) }
    }

    /// For `assumeIsolated` in work that was given to the queue itself.
    public func checkIsolated() { dispatchPrecondition(condition: .onQueue(self)) }
}
#endif
