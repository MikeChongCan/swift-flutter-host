import CHost
import Foundation
import _SwiftUICore

/// Services of the system that answer at once (host.h). Tests replace them.
@MainActor
struct SystemServices {
    enum Answer: Equatable { case missing, failed, done }

    /// `completion` is called later on Windows.
    var open: (_ url: URL, _ completion: @escaping @MainActor (Answer) -> Void) -> Void
    /// Nil empties the clipboard.
    var writeText: (String?) -> Answer
    /// The text only with `.done`.
    var readText: () -> (answer: Answer, text: String)
    /// Whether `app-settings:` opens the app's page in the system's settings.
    var hasAppSettings: Bool
    /// Else an impact plays for success, warning and error.
    var hasNotificationHaptics: Bool

    static let native: SystemServices = {
        @Sendable func answer(_ code: Int32) -> Answer { code == Int32(SF_SERVICE_DONE) ? .done : code == Int32(SF_SERVICE_FAILED) ? .failed : .missing }
        #if os(Android)
        let hasAppSettings = true
        #else
        let hasAppSettings = false
        #endif
        return SystemServices(
            open: { url, completion in
                let link = Array(url.absoluteString.utf8)
                #if os(Windows)
                Thread.detachNewThread {
                    let code = sf_open_link(link, Int32(link.count))
                    DispatchQueue.main.async { completion(answer(code)) }
                }
                #else
                completion(answer(sf_open_link(link, Int32(link.count))))
                #endif
            },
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
            hasAppSettings: hasAppSettings, hasNotificationHaptics: sf_has_notification_haptics())
    }()
}

/// What Dart does for Swift with what Flutter has in itself (Wire.Op.service).
enum DartService: Equatable {
    /// In the order of Dart's list.
    enum Haptic: UInt8 { case light, medium, heavy, selection, success, warning, error }

    case haptic(Haptic)
    /// A screen reader says it.
    case announcement(String)

    func write(to writer: inout ByteWriter) {
        switch self {
        case .haptic(let haptic):
            writer.u8(0)
            writer.u8(haptic.rawValue)
        case .announcement(let text):
            writer.u8(1)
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
