import CHost
import Foundation
@_spi(FlutterBackend) import _SwiftUICore

@_silgen_name("_dispatch_main_queue_callback_4CF")
private func runMainQueue(_ message: UnsafeMutableRawPointer?)

#if os(Windows)
@_silgen_name("_dispatch_get_main_queue_handle_4CF")
private func mainQueueHandle() -> UnsafeMutableRawPointer
#elseif !canImport(Darwin)
@_silgen_name("_dispatch_get_main_queue_handle_4CF")
private func mainQueueHandle() -> Int32
#endif

/// A direct call from Dart into Swift (plan, rules 3 and 4): the only time when Dart can be asked for a text size, and when main-actor code
/// runs, except for run loop timers on Windows (`nativeTimerFired`). Each call ends the same way: due timers fire, the focused field is
/// read, and one record goes back.
@MainActor
enum Calls {
    private(set) static var isInside = false
    private static let record = UnsafeMutablePointer<sf_record>.allocate(capacity: 1)
    private static var text = Memory(), batch = Memory()

    /// Memory that Dart reads until the next call.
    private struct Memory {
        private var buffer = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 1024)
        mutating func store(_ bytes: some Collection<UInt8>) -> UnsafePointer<UInt8> {
            if bytes.count > buffer.count {
                buffer.deallocate()
                buffer = .allocate(capacity: bytes.count * 2)
            }
            _ = buffer.update(fromContentsOf: bytes)
            return UnsafePointer(buffer.baseAddress!)
        }
    }

    /// `id`: the session that Dart means, nil for the call that makes one.
    static func run(session id: Int32?, _ body: () -> Void) -> UnsafePointer<sf_record> {
        // Dart does not call from a measure, and Swift does not call Dart for anything else.
        precondition(!isInside, "a call from Dart inside a call from Dart")
        isInside = true
        defer { isInside = false }
        if let id, Session.current?.id != id {
            record.initialize(to: sf_record())
            record.pointee.session = Session.current?.id ?? 0
            record.pointee.deadline = -1
            return UnsafePointer(record)
        }
        body()
        let deadline = fireTimers()
        Session.current?.observeField()
        #if os(Android)
        if let current = Session.current, current.graph._isWindow { current.saveScene() }
        #endif
        return finish(deadline: deadline)
    }

    private static func finish(deadline: Double) -> UnsafePointer<sf_record> {
        var result = sf_record()
        result.deadline = deadline
        result.selection_start = -1
        result.selection_end = -1
        if let session = Session.current {
            result.session = session.id
            if session.requestFrame() { result.flags |= UInt32(SF_WANTS_FRAME) }
            if session.graph.canGoBack { result.flags |= UInt32(SF_CAN_GO_BACK) }
            if session.takeBackAnswer() { result.flags |= UInt32(SF_HANDLED_BACK) }
            if session.transfer.takeAnswer() { result.flags |= UInt32(SF_HANDLED_DRAG) }
            if session.takeKeyAnswer() { result.flags |= UInt32(SF_HANDLED_KEY) }
            if let (field, answer) = session.takeAnswer() {
                let value: TextFieldValue
                switch answer {
                case .write(let written): (value, result.text_origin) = (written, Int32(SF_TEXT_FROM_APP))
                case .transform(let changed): (value, result.text_origin) = (changed, Int32(SF_TEXT_TRANSFORMED))
                }
                result.flags |= UInt32(SF_HAS_TEXT)
                result.text_node = field
                result.text = text.store(value.text.utf8)
                result.text_length = Int32(value.text.utf8.count)
                if let selection = value.selection {
                    result.selection_start = Int32(selection.lowerBound)
                    result.selection_end = Int32(selection.upperBound)
                }
            }
            if let changes = session.takeBatch() {
                #if os(Android)
                if session.graph.renderer.hasNewEntrances { result.flags |= UInt32(SF_REPORT_SUBMISSION) }
                #endif
                result.batch = batch.store(changes)
                result.batch_length = Int32(changes.count)
            }
        }
        record.initialize(to: result)
        return UnsafePointer(record)
    }

    // MARK: Main queue

    static func startPump() -> Bool {
        #if os(Windows)
        sf_pump_start(Int(bitPattern: mainQueueHandle()))
        #elseif !canImport(Darwin)
        sf_pump_start(Int(mainQueueHandle()))
        #else
        true
        #endif
    }

    /// `isAnswer`: a wake brought Dart here. Then one must be outstanding, else two were under way.
    static func drain(isAnswer: Bool) {
        let answers = sf_pump_begin_drain()
        if isAnswer && !answers { sf_pump_count_extra_wake() }
        runMainQueue(nil)
        sf_pump_end_drain(answers)
    }

    // MARK: Run loop timers (plan, rule 6)

    /// Nobody runs `RunLoop.main`, so its timers fire here. Returns the seconds until the next one, negative without any.
    private static func fireTimers() -> Double {
        guard Session.current != nil else { return -1 }
        #if os(Windows)
        // Foundation handles window messages while it looks at its timers. Inside a call from Dart that would enter Flutter again.
        sf_native_timer_arm(0) { MainActor.assumeIsolated { Calls.nativeTimerFired() } }
        return -1
        #else
        return nextDeadline()
        #endif
    }

    private static func nextDeadline() -> Double {
        guard let next = RunLoop.main.limitDate(forMode: .default), next != .distantFuture else { return -1 }
        // A later timer is looked at again after a day.
        return min(max(0, next.timeIntervalSinceNow), 86_400)
    }

    #if os(Windows)
    /// From the message loop, not from Dart: no layout here, and Dart is only woken if it must know something, else idle would spin.
    private static func nativeTimerFired() {
        // Foundation may run what is on the main queue here, and handles window messages: Flutter may call Swift, also to detach.
        let delay = nextDeadline()
        guard let session = Session.current else { return }
        if delay >= 0 { sf_native_timer_arm(delay) { MainActor.assumeIsolated { Calls.nativeTimerFired() } } }
        if session.mustWake { DispatchQueue.main.async {} }
    }
    #endif
}

/// Asks Dart for text sizes. Dart's function pointer lives as long as its isolate, so it is used only inside a call from it.
@MainActor
final class DartTextMeasurer: TextMeasuring {
    private var function: sf_measure_fn?
    init(_ function: @escaping sf_measure_fn) { self.function = function }
    func close() { function = nil }

    func layout(_ text: [UInt8], capacity: Int) -> TextLayoutMeasurement? {
        let session = Session.current
        session?.stats.measures += 1
        guard Calls.isInside, let function else {
            session?.stats.measures_outside_call += 1
            HostLog.write("error: a text layout was measured outside of a call from Dart")
            return nil
        }
        return withUnsafeTemporaryAllocation(of: Float.self, capacity: capacity) { result in
            result[0] = .nan
            result[1] = .nan
            result[2] = .nan
            guard function(text, Int32(text.count), LayoutMeasurePacket.selector, result.baseAddress) == 0,
                  let measured = LayoutMeasurePacket.decode(UnsafeBufferPointer(result)) else {
                session?.stats.failed_measures += 1
                return nil
            }
            return measured
        }
    }

    func measure(_ text: [UInt8], width: CGFloat) -> TextSize? {
        let session = Session.current
        session?.stats.measures += 1
        guard Calls.isInside, let function else {
            session?.stats.measures_outside_call += 1
            HostLog.write("error: a text was measured outside of a call from Dart")
            return nil
        }
        return withUnsafeTemporaryAllocation(of: Float.self, capacity: 5) { result in
            result[4] = .nan
            guard function(text, Int32(text.count), Float(width), result.baseAddress) == 0 else {
                session?.stats.failed_measures += 1
                HostLog.write("error: Dart failed to measure a text")
                return nil
            }
            return TextSize(width: CGFloat(result[0]), height: CGFloat(result[1]), firstBaseline: CGFloat(result[2]), lineHeight: CGFloat(result[3]),
                            lastBaseline: result[4].isFinite ? CGFloat(result[4]) : nil)
        }
    }
}
