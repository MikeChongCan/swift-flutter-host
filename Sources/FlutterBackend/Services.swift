import CHost
import Foundation
import UniformTypeIdentifiers
import _SwiftUICore

/// Services of the system that answer at once (host.h). Tests replace them.
@MainActor
struct SystemServices {
    enum Answer: Equatable { case missing, failed, done }

    /// `completion` is called later on Windows.
    var open: (_ url: URL, _ completion: @escaping @MainActor (Answer) -> Void) -> Void
    /// `completion` is called later on Windows.
    var openFile: (_ file: URL, _ completion: @escaping @MainActor (Answer) -> Void) -> Void
    /// Nil empties the clipboard.
    var writeText: (String?) -> Answer
    /// The text only with `.done`.
    var readText: () -> (answer: Answer, text: String)
    /// `completion` is called later, and only with `.done`.
    var pickMedia: (MediaPickerRequest, _ completion: @escaping @MainActor ([PickedMedia]?) -> Void) -> Answer
    /// Whether `app-settings:` opens the app's page in the system's settings.
    var hasAppSettings: Bool
    /// Else an impact plays for success, warning and error.
    var hasNotificationHaptics: Bool
    var screenChanged: () -> Bool = {
        #if os(Android)
        sf_screen_changed()
        #else
        false
        #endif
    }
    var startActivity: (Int32, Data, Int32) -> Bool = { id, data, size in
        data.withUnsafeBytes { sf_activity(id, $0.bindMemory(to: UInt8.self).baseAddress, size, activityResult) }
    }

    static let native: SystemServices = {
        @Sendable func answer(_ code: Int32) -> Answer { code == Int32(SF_SERVICE_DONE) ? .done : code == Int32(SF_SERVICE_FAILED) ? .failed : .missing }
        #if os(Android)
        let hasAppSettings = true
        #else
        let hasAppSettings = false
        #endif
        @MainActor func open(_ text: String, with function: @escaping @Sendable (UnsafePointer<UInt8>?, Int32) -> Int32, _ completion: @escaping @MainActor (Answer) -> Void) {
            let bytes = Array(text.utf8)
            #if os(Windows)
            Thread.detachNewThread {
                let code = function(bytes, Int32(bytes.count))
                DispatchQueue.main.async { completion(answer(code)) }
            }
            #else
            completion(answer(function(bytes, Int32(bytes.count))))
            #endif
        }
        return SystemServices(
            open: { open($0.absoluteString, with: { sf_open_link($0, $1) }, $1) },
            openFile: { file, completion in file.withUnsafeFileSystemRepresentation { open($0.map { String(cString: $0) } ?? "", with: { sf_open_file($0, $1) }, completion) } },
            writeText: { text in
                guard let text else { return answer(sf_write_clipboard(nil, 0)) }
                let bytes = Array(text.utf8)
                // An empty text is not the same as none, and an empty array may have no address.
                return bytes.isEmpty ? answer(sf_write_clipboard([0], 0)) : answer(sf_write_clipboard(bytes, Int32(bytes.count)))
            },
            readText: {
                var text: UnsafePointer<UInt8>?, length: Int32 = 0
                let result = answer(sf_read_clipboard(&text, &length))
                return (result, result == .done ? String(decoding: UnsafeBufferPointer(start: text, count: Int(length)), as: UTF8.self) : "")
            },
            pickMedia: { request, completion in
                #if !os(Android)
                guard request.maxSelectionCount == 1 else { return .missing }
                #endif
                let id = MediaPicks.add(completion)
                #if os(Android)
                let limit = request.maxSelectionCount.map { Int32(clamping: max(1, $0)) } ?? 0
                let result = answer(sf_pick_media_batch(id, request.images, request.videos, limit, request.ordered, mediaBatchPicked))
                #else
                let result = answer(sf_pick_media(id, request.images, request.videos, mediaPicked))
                #endif
                if result != .done { MediaPicks.remove(id) }
                return result
            },
            hasAppSettings: hasAppSettings, hasNotificationHaptics: sf_has_notification_haptics())
    }()
}

private struct MediaEntry: Decodable {
    let url: String
    let type: String?
    let name: String?
}

/// Copies the answer before returning to JNI. This can run on any thread.
func mediaBatchPicked(_ id: Int32, _ bytes: UnsafePointer<UInt8>?, _ length: Int32) {
    let media: [PickedMedia]?
    if let bytes, length > 0 {
        let payload = Data(bytes: bytes, count: Int(length))
        if let entries = try? JSONDecoder().decode([MediaEntry].self, from: payload), !entries.isEmpty {
            media = entries.map { MediaPicks.media($0.url, mimeType: $0.type, name: $0.name) }
        } else {
            HostLog.write("error: invalid photo picker result")
            media = nil
        }
    } else {
        media = nil
    }
    DispatchQueue.main.async { MediaPicks.end(id, media) }
}
#if !os(Android)
/// The answer of the system's picker (`sf_picked_fn`), on any thread. Not a closure in main-actor code: Swift would check there that it runs on
/// the main thread, and end the app.
func mediaPicked(
    _ id: Int32, _ url: UnsafePointer<UInt8>?, _ urlLength: Int32, _ type: UnsafePointer<UInt8>?, _ typeLength: Int32,
    _ name: UnsafePointer<UInt8>?, _ nameLength: Int32
) {
    func text(_ bytes: UnsafePointer<UInt8>?, _ length: Int32) -> String? {
        bytes.map { String(decoding: UnsafeBufferPointer(start: $0, count: Int(length)), as: UTF8.self) }
    }
    let media = text(url, urlLength).map { [MediaPicks.media($0, mimeType: text(type, typeLength), name: text(name, nameLength))] }
    // The app hears of it in the next call from Dart, which this wakes.
    DispatchQueue.main.async { MediaPicks.end(id, media) }
}
#endif

/// The pickers that are open.
@MainActor
enum MediaPicks {
    private static var waiting: [Int32: @MainActor ([PickedMedia]?) -> Void] = [:]
    private static var lastID: Int32 = 0

    static func add(_ completion: @escaping @MainActor ([PickedMedia]?) -> Void) -> Int32 {
        lastID = lastID == .max ? 1 : lastID + 1
        waiting[lastID] = completion
        return lastID
    }

    static func remove(_ id: Int32) { waiting[id] = nil }
    static func end(_ id: Int32, _ media: [PickedMedia]?) { waiting.removeValue(forKey: id)?(media) }

    /// `url`: a path, or on Android an address that only the system can read.
    nonisolated static func media(_ url: String, mimeType: String?, name: String?) -> PickedMedia {
        guard url.hasPrefix("content:") else { return PickedMedia(file: URL(fileURLWithPath: url)) }
        let isVideo = mimeType?.hasPrefix("video/") ?? false, kind: UTType = isVideo ? .movie : .image
        let type = mimeType.flatMap { UTType(mimeType: $0, conformingTo: kind) } ?? kind
        let file = fileName(name, type)
        return PickedMedia(contentTypes: [type]) { (try await copy(url, named: file), true) }
    }

    /// Another app has given the name: only its last part, and only one that a file system takes.
    nonisolated static func fileName(_ name: String?, _ type: UTType) -> String {
        if let last = name.map({ ($0 as NSString).lastPathComponent }), !["", ".", "..", "/"].contains(last), last.utf8.count <= 255 { return last }
        return "file" + (type.preferredFilenameExtension.map { ".\($0)" } ?? "")
    }

    private nonisolated static func copy(_ url: String, named name: String) async throws -> URL {
        try await withCheckedThrowingContinuation { waiting in
            // Not on Swift's own few threads: a film can take long.
            DispatchQueue.global(qos: .userInitiated).async {
                waiting.resume(with: Result {
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let file = folder.appendingPathComponent(name), from = Array(url.utf8), to = Array(file.path.utf8)
                    guard sf_copy_media(from, Int32(from.count), to, Int32(to.count)) == Int32(SF_SERVICE_DONE) else {
                        try? FileManager.default.removeItem(at: folder)
                        throw CocoaError(.fileReadUnknown)
                    }
                    return file
                })
            }
        }
    }
}

/// What Dart does for Swift with what Flutter has in itself (Wire.Op.service).
enum DartService: Equatable {
    /// In the order of Dart's list.
    enum Haptic: UInt8 { case light, medium, heavy, selection, success, warning, error }

    case haptic(Haptic)
    // The receiver determines the meaning of the text. Share the encoder so
    // an app without a screen does not link a separate branch for its replies.
    enum Message: UInt8 { case announcement = 1, dragOffer, screenChange, screenResult }
    case message(Message, String)

    static func announcement(_ text: String) -> Self { .message(.announcement, text) }
    static func dragOffer(_ json: String) -> Self { .message(.dragOffer, json) }
    static func screen(_ json: String, final: Bool) -> Self { .message(final ? .screenResult : .screenChange, json) }

    func write(to writer: inout ByteWriter) {
        switch self {
        case .haptic(let haptic):
            writer.u8(0)
            writer.u8(haptic.rawValue)
        case .message(let kind, let text):
            writer.u8(kind.rawValue)
            writer.string(text)
        }
    }
}

extension DartService.Haptic {
    /// Nil: iOS plays nothing for it either. Flutter has no soft or rigid one, so the nearest strength plays.
    init?(_ feedback: SensoryFeedback, hasNotifications: Bool) {
        switch feedback.kind {
        case .success, .pathComplete: self = hasNotifications ? .success : .medium
        case .warning: self = hasNotifications ? .warning : .medium
        case .error: self = hasNotifications ? .error : .heavy
        case .selection, .alignment: self = .selection
        case .increase, .decrease, .start, .stop, .levelChange: return nil
        case .impact:
            if feedback.weight == .light || feedback.flexibility == .soft {
                self = .light
            } else if feedback.weight == .heavy || feedback.flexibility == .rigid {
                self = .heavy
            } else {
                self = .medium
            }
        }
    }
}
