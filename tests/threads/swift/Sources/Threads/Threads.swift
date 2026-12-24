// Gate 0, check 1: which thread is which? Every function is called by Dart on its UI thread.
import Dispatch
import Foundation

#if os(Android)
import Android
func threadID() -> Int64 { Int64(gettid()) }
#elseif os(Windows)
import WinSDK
func threadID() -> Int64 { Int64(GetCurrentThreadId()) }
#endif

@_silgen_name("_dispatch_main_queue_callback_4CF")
func drainMainQueue(_ message: UnsafeMutableRawPointer?)

/// Written only by the main queue and read by Dart's thread. If those are two threads the check has failed before the first read.
nonisolated(unsafe) var queueThread: Int64 = 0
nonisolated(unsafe) var taskThread: Int64 = 0

@_cdecl("threads_swift_call")
public func swiftCall() -> Int64 { threadID() }

@_cdecl("threads_is_main_thread")
public func isMainThread() -> Int32 { Thread.isMainThread ? 1 : 0 }

/// Queues one block and one main-actor task.
@_cdecl("threads_queue")
public func queue() {
    DispatchQueue.main.async { queueThread = threadID() }
    Task { @MainActor in taskThread = threadID() }
}

/// Runs what is queued. libdispatch ends the process here if this is not the main queue's thread.
@_cdecl("threads_drain")
public func drain() { drainMainQueue(nil) }

@_cdecl("threads_queue_thread")
public func readQueueThread() -> Int64 { queueThread }

@_cdecl("threads_task_thread")
public func readTaskThread() -> Int64 { taskThread }

/// Swift ends the process here if the caller is not on the main actor's executor.
@_cdecl("threads_assume_main_actor")
public func assumeMainActor() -> Int64 { MainActor.assumeIsolated { threadID() } }

/// Swift asks Dart for a value in the middle of a call, as layout does for a text size.
@_cdecl("threads_measure")
public func measure(_ callback: @convention(c) @Sendable (Double) -> Double) -> Double {
    MainActor.assumeIsolated { callback(20) + 1 }
}
