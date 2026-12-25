import CHost
import FlutterBackend
import Foundation
import _SwiftUICore

// What the test calls from Dart besides the backend's own interface.

@_cdecl("gate0_setup")
public func setup() { MainActor.assumeIsolated { Session.makeScene = makeScene } }

@_cdecl("gate0_change_text")
public func changeText(_ session: Int32) -> UnsafePointer<sf_record> { callFromDart(session: session) { TextModel.change() } }

@_cdecl("gate0_nothing")
public func nothing(_ session: Int32) -> UnsafePointer<sf_record> { callFromDart(session: session) {} }

@_cdecl("gate0_start_sources")
public func startSources(_ session: Int32, _ count: Int32, _ interval: Double, _ port: Int32) -> UnsafePointer<sf_record> {
    callFromDart(session: session) { Sources.start(count: Int(count), interval: interval, port: port) }
}

@_cdecl("gate0_disturb")
public func disturb(_ session: Int32) -> UnsafePointer<sf_record> { callFromDart(session: session) { Sources.disturb() } }

/// Nothing is under way any more, except one wake from another thread after `delay` seconds.
@_cdecl("gate0_wake_later")
public func wakeLater(_ session: Int32, _ delay: Double) -> UnsafePointer<sf_record> {
    callFromDart(session: session) {
        Sources.stop()
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { DispatchQueue.main.async {} }
    }
}

@_cdecl("gate0_clear_fields")
public func clearFields(_ session: Int32) -> UnsafePointer<sf_record> {
    callFromDart(session: session) {
        let model = FieldModel.shared
        (model.message, model.limited, model.note, model.selection, model.sent) = ("", "", "one two three", nil, [])
    }
}

private struct Report: Codable {
    struct Field: Codable { var text: String, start: Int, end: Int }
    var sources: [String: Sources.Result]
    var ledger: [String: Sources.Ledger]
    var missing: [String]
    var tapTimer: Double?
    var savedPhase: String
    var stray: Int
    var message, limited: String
    var note: Field
    var sent: [String]
}

@MainActor private var reportText: UnsafeMutablePointer<CChar>?

/// JSON, valid until the next call.
@_cdecl("gate0_report")
public func report() -> UnsafePointer<CChar> {
    nonisolated(unsafe) var result: UnsafePointer<CChar>!
    MainActor.assumeIsolated {
        let model = FieldModel.shared
        var note = Report.Field(text: model.note, start: -1, end: -1)
        if case .selection(let range)? = model.selection?.indices {
            note.start = model.note.utf16.distance(from: model.note.startIndex, to: min(range.lowerBound, model.note.endIndex))
            note.end = model.note.utf16.distance(from: model.note.startIndex, to: min(range.upperBound, model.note.endIndex))
        }
        let report = Report(
            sources: Sources.results, ledger: Sources.ledger, missing: Sources.missing, tapTimer: Sources.tapTimer, savedPhase: Saved.phase, stray: Sources.stray, message: model.message,
            limited: model.limited, note: note, sent: model.sent)
        result = keep(String(decoding: (try? JSONEncoder().encode(report)) ?? Data(), as: UTF8.self), in: &reportText)
    }
    return result
}

@MainActor private func keep(_ text: String, in memory: inout UnsafeMutablePointer<CChar>?) -> UnsafePointer<CChar> {
    memory?.deallocate()
    let units = text.utf8CString
    memory = .allocate(capacity: units.count)
    units.withUnsafeBufferPointer { memory!.initialize(from: $0.baseAddress!, count: units.count) }
    return UnsafePointer(memory!)
}

// The test's own progress. This library outlives isolates and engines.

@MainActor private var progress = "", progressText: UnsafeMutablePointer<CChar>?

@_cdecl("gate0_store")
public func store(_ text: UnsafePointer<CChar>) {
    let text = String(cString: text)
    MainActor.assumeIsolated { progress = text }
}

@_cdecl("gate0_load")
public func load() -> UnsafePointer<CChar> {
    nonisolated(unsafe) var result: UnsafePointer<CChar>!
    MainActor.assumeIsolated { result = keep(progress, in: &progressText) }
    return result
}
