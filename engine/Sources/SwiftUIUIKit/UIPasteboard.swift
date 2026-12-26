import Foundation
import _SwiftUICore

public final class UIPasteboard: NSObject, Sendable {
    public static let general = UIPasteboard()

    /// The text of the system's pasteboard.
    public var string: String? {
        get {
            onMainActor {
                var text: String?
                withBackend("UIPasteboard") { text = $0.readPasteboardString() }
                return text
            }
        }
        set { onMainActor { withBackend("UIPasteboard") { $0.writeToPasteboard(newValue.map { [$0] } ?? []) } } }
    }
}
