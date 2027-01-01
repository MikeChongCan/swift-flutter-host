import CHost
import Foundation
import _SwiftUICore

/// The two directions of one presentation. Updates come from the activity.
/// Changes and the single final result go back to that same activity.
@MainActor
public final class ScreenChannel<Update: Decodable, Change: Encodable, Result: Encodable> {
    private weak var backend: FlutterBackend?

    init(_ backend: FlutterBackend) { self.backend = backend }

    /// Install the receiver when constructing the root, before its first frame.
    public func onUpdate(_ receive: @escaping @MainActor (Update) -> Void) {
        guard let backend, !backend.sessionEnded else { return }
        backend.screenUpdate = { json in
            do { receive(try JSONDecoder().decode(Update.self, from: Data(json.utf8))) }
            catch { HostLog.write("error: cannot decode Swift screen update") }
        }
    }

    public func send(_ change: Change) { write(change, final: false) }
    public func finish(_ result: Result) { write(result, final: true) }

    private func write(_ value: some Encodable, final: Bool) {
        guard let backend, !backend.sessionEnded else { return }
        do {
            let bytes = try JSONEncoder().encode(value)
            backend.screenMessage(String(decoding: bytes, as: UTF8.self), final: final)
            if final {
                backend.screenUpdate = nil
                self.backend = nil
            }
        } catch {
            HostLog.write("error: cannot encode Swift screen message")
        }
    }
}

/// Call from the app's swift_screen_attach entry point. The start value is
/// local to this call, including when a library or engine refuses attachment.
public func attachSwiftScreen<Start: Decodable & Sendable, Update, Change, Result, Root: View>(
    _ info: UnsafeRawPointer, _ bytes: UnsafePointer<UInt8>, _ count: Int32,
    _ content: @escaping @MainActor (Start, ScreenChannel<Update, Change, Result>) -> Root
) -> UnsafeRawPointer? {
    guard sf_check_threads() == 3, count > 0 else { return nil }
    let data = Data(bytes: bytes, count: Int(count))
    guard let start = try? JSONDecoder().decode(Start.self, from: data) else { return nil }
    let record = attachScene(info.assumingMemoryBound(to: sf_attach_info.self)) { backend in
        let channel = ScreenChannel<Update, Change, Result>(backend as! FlutterBackend)
        return ViewGraph(rootView: content(start, channel), backend: backend)
    }
    return record.map(UnsafeRawPointer.init)
}
