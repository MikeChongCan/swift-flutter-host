import Foundation

extension ButtonStyleKind {
    var hasBorder: Bool { self == .bordered || self == .borderedProminent }
}

/// The two bordered styles add padding to the label at every text size.
/// A circle uses the vertical inset in both directions and centers its disk
/// even when the label is wider than the disk.
struct PhoneButtonFace: View {
    let role: ButtonRole?
    @Environment(\.drawnButtonStyle) private var style
    @Environment(\.buttonBorderShape) private var shape
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.tint) private var tint

    init(role: ButtonRole?) {
        self.role = role
    }

    static func metrics(_ size: ControlSize, circle: Bool) -> ControlMetrics {
        let horizontal: CGFloat
        let vertical: CGFloat
        switch size {
        case .mini, .small: (horizontal, vertical) = (10, 5)
        case .regular: (horizontal, vertical) = (12, 7)
        case .large, .extraLarge: (horizontal, vertical) = (20, 15)
        }
        let side = circle ? vertical : horizontal
        return ControlMetrics(contentInsets: EdgeInsets(top: vertical, leading: side, bottom: vertical, trailing: side))
    }

    static func configureLabel(_ env: inout EnvironmentValues, role: ButtonRole?) {
        env.dimsDisabledContent = false
        if !env.isEnabled {
            env.foregroundStyle = AnyShapeStyle(Color.dynamic(
                Color.rgb(60 / 255, 60 / 255, 67 / 255, 0.225),
                Color.rgb(235 / 255, 235 / 255, 245 / 255, 0.225)))
        } else if env.drawnButtonStyle == .borderedProminent {
            env.foregroundStyle = AnyShapeStyle(Color.white)
        } else if role == .destructive {
            env.foregroundStyle = AnyShapeStyle(Color.red)
        } else if env.foregroundStyle == nil {
            env.foregroundStyle = AnyShapeStyle(env.tint ?? .accentColor)
        }
    }

    private var fill: Color {
        if enabled {
            if style == .borderedProminent {
                return role == .destructive ? .red : tint ?? .accentColor
            }
            if let tint { return tint.opacity(scheme == .dark ? 0.25 : 0.18) }
        }
        return .dynamic(Color.rgb(120 / 255, 120 / 255, 128 / 255, 0.16),
                        Color.rgb(118 / 255, 118 / 255, 128 / 255, 0.32))
    }

    @ViewBuilder var body: some View {
        if style.hasBorder {
            switch shape._kind {
            case .automatic, .capsule: Capsule().fill(fill)
            case .circle: Circle().fill(fill)
            case .roundedRectangle(let radius): RoundedRectangle(cornerRadius: radius ?? 5).fill(fill)
            }
        }
    }
}
