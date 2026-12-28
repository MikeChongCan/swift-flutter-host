import Foundation
import _SwiftUICore

/// Plays what SwiftUI's `sensoryFeedback` plays.
@MainActor
open class UIFeedbackGenerator: NSObject {
    public override init() {}
    open func prepare() { note("UIFeedbackGenerator.prepare") }

    func play(_ feedback: SensoryFeedback) { withBackend("UIFeedbackGenerator") { $0.performHapticFeedback(feedback) } }
}

public final class UIImpactFeedbackGenerator: UIFeedbackGenerator {
    public enum FeedbackStyle: Int, Sendable { case light, medium, heavy, soft, rigid }

    private let style: FeedbackStyle
    public init(style: FeedbackStyle) { self.style = style }

    public override convenience init() { self.init(style: .medium) }
    public func impactOccurred() { impactOccurred(intensity: 1) }

    public func impactOccurred(intensity: CGFloat) {
        switch style {
        case .light: play(.impact(weight: .light, intensity: Double(intensity)))
        case .medium: play(.impact(weight: .medium, intensity: Double(intensity)))
        case .heavy: play(.impact(weight: .heavy, intensity: Double(intensity)))
        case .soft: play(.impact(flexibility: .soft, intensity: Double(intensity)))
        case .rigid: play(.impact(flexibility: .rigid, intensity: Double(intensity)))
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
