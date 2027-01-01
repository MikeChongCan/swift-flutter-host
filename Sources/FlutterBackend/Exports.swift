import CHost
import Foundation
@_spi(FlutterBackend) import _SwiftUICore

// The functions Dart calls (host.h). All on the UI thread; Dart checks the threads first.

@_cdecl("sf_check_threads")
public func sf_check_threads() -> Int32 {
    let result: Int32 = (sf_is_process_main_thread() ? 1 : 0) | (Thread.isMainThread ? 2 : 0)
    #if os(Android)
    // app_setup can register and submit work before the first session.
    if result == 3 { _ = HostBackgroundTasks.install }
    #endif
    return result
}

/// Runs a call from Dart on the main actor: Dart's thread is the main thread, or `sf_attach` has refused. For the functions of this file
/// and for those that an app or a test exports to Dart itself.
public func callFromDart(session: Int32, _ body: @MainActor () -> Void) -> UnsafePointer<sf_record> { call(session: session, body) }

private func call(session: Int32?, _ body: @MainActor () -> Void) -> UnsafePointer<sf_record> {
    nonisolated(unsafe) var record: UnsafePointer<sf_record>!
    MainActor.assumeIsolated { record = Calls.run(session: session, body) }
    return record
}

@MainActor private var nextSession: Int32 = 0

/// Ends the session, inside a call from Dart.
@MainActor private func detach() {
    sf_pump_detach()
    sf_native_timer_cancel()
    let session = Session.current
    Session.current = nil
    session?.tearDown()
    if session != nil && !sf_select_engine(-1) { HostLog.write("error: cannot disconnect activity services") }
}

@_cdecl("sf_attach")
public func sf_attach(_ info: UnsafePointer<sf_attach_info>) -> UnsafePointer<sf_record>? {
    attachScene(info, screen: nil)
}

func attachScene(
    _ info: UnsafePointer<sf_attach_info>, screen: (@MainActor (any RenderBackend) -> ViewGraph)?
) -> UnsafePointer<sf_record>? {
    guard sf_check_threads() == 3, info.pointee.abi_version == SF_ABI_VERSION else { return nil }
    #if os(Android)
    sf_startup_mark("swift_attach_begin")
    #endif
    // It has pointers of Dart, so the compiler cannot know that only this thread reads it.
    nonisolated(unsafe) let info = info.pointee
    guard let post = info.post, let measure = info.measure else { return nil }
    let headless = info.phase == 3
    // A foreground engine may already have claimed the process while the
    // worker's isolate was starting. A stale Swift session alone isn't proof.
    if headless && (screen != nil || !sf_background_available(info.engine)) { return nil }
    let isReady = MainActor.assumeIsolated {
        guard screen != nil || Session.makeScene != nil else { return false }
        // A hot restart ends the isolate without a word: its session is still here.
        detach()
        return Calls.startPump() && sf_select_engine(info.engine)
    }
    guard isReady else { return nil }
    // Before the app: it asks for notifications when it is launched.
    if NotificationSystems.current == nil { NotificationSystems.current = HostNotifications.shared }
    MainActor.assumeIsolated { HostTimeZone.start() }
    let images = CatalogImage.read(UnsafeBufferPointer(start: info.images, count: Int(info.images_length)))
    let record = call(session: nil) {
        // Work of the last session, before the app builds its new state.
        Calls.drain(isAnswer: false)
        let dart = DartTextMeasurer(measure)
        nextSession += 1
        Session.current = Session(
            id: nextSession, measurer: dart, images: images,
            size: CGSize(width: info.metrics.width, height: info.metrics.height), pixelRatio: info.metrics.pixel_ratio,
            time: info.time, phase: headless ? .background : Session.Phase(rawValue: info.phase) ?? .active) { backend in
                if let screen { return screen(backend) }
                if headless { return ViewGraph.forBackgroundTask { Session.makeScene!(info.scene, backend) } }
                return Session.makeScene!(info.scene, backend)
            }
        #if os(Android)
        if !headless { Session.current?.restoreScene(info.scene) }
        #endif
        Session.current?.setMetrics(info.metrics)
        // What the app started just now. Only then may the pump's thread wait again.
        Calls.drain(isAnswer: false)
        sf_pump_attach(post, info.port, info.engine)
    }
    #if os(Android)
    sf_startup_mark("swift_attach_end")
    #endif
    return record
}

@_cdecl("sf_detach")
public func sf_detach(_ session: Int32) {
    MainActor.assumeIsolated { if Session.current?.id == session { detach() } }
}

@_cdecl("sf_frame")
public func sf_frame(_ session: Int32, _ time: Double, _ metrics: UnsafePointer<sf_view_metrics>) -> UnsafePointer<sf_record> {
    callFromDart(session: session) { [value = metrics.pointee] in
        guard let current = Session.current else { return }
        current.setMetrics(value)
        current.frame(time: time, size: CGSize(width: value.width, height: value.height), pixelRatio: value.pixel_ratio)
    }
}

@_cdecl("sf_back")
public func sf_back(_ session: Int32) -> UnsafePointer<sf_record> {
    callFromDart(session: session) { Session.current?.handleBack() }
}

@_cdecl("sf_drain")
public func sf_drain(_ session: Int32) -> UnsafePointer<sf_record> { callFromDart(session: session) { Calls.drain(isAnswer: true) } }

@_cdecl("sf_timers")
public func sf_timers(_ session: Int32) -> UnsafePointer<sf_record> { callFromDart(session: session) {} }

@_cdecl("sf_event")
public func sf_event(_ session: Int32, _ node: Int32, _ type: Int32, _ a: Double, _ b: Double, _ c: Double, _ text: UnsafePointer<UInt8>?, _ length: Int32) -> UnsafePointer<sf_record> {
    if type == -76 {
        let data = text.flatMap { length > 0 ? Data(bytes: $0, count: Int(length)) : nil }
        return callFromDart(session: session) {
            guard let data, let update = Session.current?.backend.screenUpdate else {
                HostLog.write("error: no receiver or empty Swift screen update")
                return
            }
            do { try update(data) }
            catch { HostLog.write("error: cannot decode Swift screen update") }
        }
    }
    if type == -74 {
        return callFromDart(session: session) {
            Session.current?.backPreview(phase: a, fraction: b, fromRight: c == 1)
        }
    }
    if type == -73 {
        return callFromDart(session: session) {
            Session.current?.graph.renderer.submittedEntrances(at: a, interval: b)
        }
    }
    if type == -70 || type == -71 || type == -72 || type == -75 {
        guard length >= 0, text != nil || length == 0 else {
            return callFromDart(session: session) { HostLog.write("error: invalid event text") }
        }
        let string = String(decoding: UnsafeBufferPointer(start: text, count: Int(length)), as: UTF8.self)
        return callFromDart(session: session) {
            if type == -75, let current = Session.current {
                current.graph.graph.handlingEvent {
                    current.transfer.event(session: current, node: node, phase: a, x: b, y: c, text: string)
                }
            } else if type == -70 {
                Session.current?.key(node: node, scalar: a, modifiers: b, phase: c, characters: string)
            } else if type == -72 {
                Session.current?.setLocale(string)
            } else {
                Session.current?.openLink(string, initial: a == 1)
            }
        }
    }
    return callFromDart(session: session) {
        guard let event = Session.Event(rawValue: type) else {
            HostLog.write("error: unknown event \(type)")
            return
        }
        Session.current?.handle(event, node: node, a: a, b: b, c: c)
    }
}

@_cdecl("sf_edit")
public func sf_edit(
    _ session: Int32, _ node: Int32, _ sequence: Int64, _ text: UnsafePointer<UInt8>?, _ length: Int32, _ start: Int32, _ end: Int32, _ composing: Int32
) -> UnsafePointer<sf_record> {
    let string = String(decoding: UnsafeBufferPointer(start: text, count: Int(length)), as: UTF8.self)
    let count = string.utf16.count, lower = min(max(0, Int(start)), count), upper = min(max(lower, Int(end)), count)
    return callFromDart(session: session) {
        Session.current?.edit(.init(text: string, selection: start < 0 ? nil : lower..<upper, isComposing: composing != 0), node: node, sequence: sequence)
    }
}

@_cdecl("sf_phase")
public func sf_phase(_ session: Int32, _ phase: Int32) -> UnsafePointer<sf_record> {
    callFromDart(session: session) {
        guard let phase = Session.Phase(rawValue: phase) else {
            HostLog.write("error: unknown phase \(phase)")
            return
        }
        Session.current?.setPhase(phase)
    }
}

@_cdecl("sf_read_session_stats")
public func sf_read_session_stats(_ stats: UnsafeMutablePointer<sf_session_stats>) {
    stats.pointee = MainActor.assumeIsolated { Session.current?.stats ?? sf_session_stats() }
}
