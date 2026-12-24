import CHost
import Foundation
import _SwiftUICore

// The functions Dart calls (host.h). All on the UI thread; Dart checks the threads first.

@_cdecl("sf_check_threads")
public func sf_check_threads() -> Int32 {
    (sf_is_process_main_thread() ? 1 : 0) | (Thread.isMainThread ? 2 : 0)
}

/// Runs a call from Dart on the main actor: Dart's thread is the main thread, or `sf_attach` has refused. For the functions of this file
/// and for those that an app or a test exports to Dart itself.
public func callFromDart(_ body: @MainActor () -> Void) -> UnsafePointer<sf_record> {
    nonisolated(unsafe) var record: UnsafePointer<sf_record>!
    MainActor.assumeIsolated { record = Calls.run(body) }
    return record
}

@MainActor private var measurer: DartTextMeasurer?
@MainActor private var nextSession: Int32 = 0

/// Ends the session. Nothing of it calls Dart afterwards.
@MainActor private func detach() {
    sf_pump_detach()
    sf_native_timer_cancel()
    measurer?.close()
    measurer = nil
    let session = Session.current
    Session.current = nil
    session?.tearDown()
}

@_cdecl("sf_attach")
public func sf_attach(_ info: UnsafePointer<sf_attach_info>) -> UnsafePointer<sf_record>? {
    guard sf_check_threads() == 3, info.pointee.abi_version == SF_ABI_VERSION else { return nil }
    let info = info.pointee
    guard let post = info.post, let measure = info.measure else { return nil }
    let isReady = MainActor.assumeIsolated {
        guard Session.makeScene != nil else { return false }
        // A hot restart ends the isolate without a word: its session is still here.
        detach()
        Calls.startPump()
        return true
    }
    guard isReady else { return nil }
    return callFromDart {
        let dart = DartTextMeasurer(measure)
        measurer = dart
        nextSession += 1
        Session.current = Session(
            id: nextSession, measurer: dart, size: CGSize(width: info.width, height: info.height), pixelRatio: info.pixel_ratio,
            time: info.time, isVisible: info.visible != 0) { Session.makeScene!(info.scene, $0) }
        // Work from before goes first. Only then may the pump's thread wait again.
        Calls.drain()
        sf_pump_attach(post, info.port)
    }
}

@_cdecl("sf_detach")
public func sf_detach(_ session: Int32) {
    MainActor.assumeIsolated { if Session.current?.id == session { detach() } }
}

@_cdecl("sf_frame")
public func sf_frame(_ time: Double, _ width: Double, _ height: Double, _ pixelRatio: Double) -> UnsafePointer<sf_record> {
    callFromDart { Session.current?.frame(time: time, size: CGSize(width: width, height: height), pixelRatio: pixelRatio) }
}

@_cdecl("sf_drain")
public func sf_drain() -> UnsafePointer<sf_record> { callFromDart { Calls.drain() } }

@_cdecl("sf_timers")
public func sf_timers() -> UnsafePointer<sf_record> { callFromDart {} }

@_cdecl("sf_event")
public func sf_event(_ node: Int32, _ type: Int32, _ a: Double, _ b: Double, _ c: Double, _ text: UnsafePointer<UInt8>?, _ length: Int32) -> UnsafePointer<sf_record> {
    callFromDart {
        guard let event = Session.Event(rawValue: type) else {
            HostLog.write("error: unknown event \(type)")
            return
        }
        Session.current?.handle(event, node: node, a: a)
    }
}

@_cdecl("sf_edit")
public func sf_edit(
    _ node: Int32, _ sequence: Int64, _ text: UnsafePointer<UInt8>?, _ length: Int32, _ start: Int32, _ end: Int32, _ composing: Int32
) -> UnsafePointer<sf_record> {
    let string = String(decoding: UnsafeBufferPointer(start: text, count: Int(length)), as: UTF8.self)
    let count = string.utf16.count, lower = min(max(0, Int(start)), count), upper = min(max(lower, Int(end)), count)
    return callFromDart {
        Session.current?.edit(.init(text: string, selection: lower..<upper, isComposing: composing != 0), node: node, sequence: sequence)
    }
}

@_cdecl("sf_phase")
public func sf_phase(_ phase: Int32) -> UnsafePointer<sf_record> {
    callFromDart { Session.current?.setPhase(Session.Phase(rawValue: phase) ?? .active) }
}

@_cdecl("sf_read_session_stats")
public func sf_read_session_stats(_ stats: UnsafeMutablePointer<sf_session_stats>) {
    stats.pointee = MainActor.assumeIsolated { Session.current?.stats ?? sf_session_stats() }
}
