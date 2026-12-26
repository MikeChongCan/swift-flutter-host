import Foundation
import _SwiftUICore
#if canImport(Accessibility)
import Accessibility
#endif

@MainActor
public enum UIAccessibility {
    public enum Notification: Sendable { case announcement }

    /// Always false here, and reported: the system does not tell whether a screen reader is on.
    public static var isVoiceOverRunning: Bool {
        note("UIAccessibility.isVoiceOverRunning")
        return false
    }

    /// Lets the screen reader say `argument`, a text.
    public static func post(notification: Notification, argument: Any?) {
        guard let text = argument as? String ?? (argument as? NSAttributedString)?.string else {
            note("UIAccessibility.post without a text")
            return
        }
        #if !canImport(Accessibility)
        if AccessibilityNotification.poster == nil { note("AccessibilityNotification") }
        #endif
        AccessibilityNotification.Announcement(text).post()
    }
}
