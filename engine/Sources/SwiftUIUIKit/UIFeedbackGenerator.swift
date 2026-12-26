import Foundation
import _SwiftUICore

/// Plays what SwiftUI's `sensoryFeedback` plays.
@MainActor
open class UIFeedbackGenerator: NSObject {
    public override init() {}

    func play(_ feedback: SensoryFeedback) { withBackend("UIFeedbackGenerator") { $0.performHapticFeedback(feedback) } }
}

public final class UIImpactFeedbackGenerator: UIFeedbackGenerator {
    public enum FeedbackStyle: Int, Sendable { case light, medium, heavy, soft, rigid }

    private let style: FeedbackStyle
    public init(style: FeedbackStyle) { self.style = style }

    public func impactOccurred() {
        switch style {
        case .light: play(.impact(weight: .light))
        case .medium: play(.impact(weight: .medium))
        case .heavy: play(.impact(weight: .heavy))
        case .soft: play(.impact(flexibility: .soft))
        case .rigid: play(.impact(flexibility: .rigid))
        }
    }
}

public final class UINotificationFeedbackGenerator: UIFeedbackGenerator {
    public enum FeedbackType: Int, Sendable { case success, warning, error }

    public func notificationOccurred(_ notificationType: FeedbackType) {
        switch notificationType {
        case .success: play(.success)
        case .warning: play(.warning)
        case .error: play(.error)
        }
    }
}

public final class UISelectionFeedbackGenerator: UIFeedbackGenerator {
    public func selectionChanged() { play(.selection) }
}
