import FieldNotesCore
import SwiftUI

/// The entry's own mountains, in the light of the hour when the outing began.
struct RidgelineView: View {
    let ridgeline: Ridgeline
    let color: Color

    var body: some View {
        Canvas { context, size in
            let frame = CGRect(origin: .zero, size: size)
            context.fill(
                Path(frame),
                with: .linearGradient(Gradient(colors: sky), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.8)))
            let radius = size.height * (ridgeline.light == .night ? 0.06 : 0.085)
            let center = CGPoint(x: size.width * ridgeline.skyBody.x, y: size.height * ridgeline.skyBody.y)
            context.fill(circle(center, radius * 2.2), with: .color(.white.opacity(0.12)))
            context.fill(circle(center, radius), with: .color(.white.opacity(0.85)))
            for (index, heights) in ridgeline.layers.enumerated() {
                let depth = Double(index + 1) / Double(ridgeline.layers.count)
                // Air between the ridges: far ones take the color of the sky.
                context.fill(ridge(heights, in: size), with: .color(color.opacity(0.25 + 0.6 * depth)))
                context.fill(ridge(heights, in: size), with: .color(.black.opacity(0.08 + 0.16 * depth)))
            }
        }
        .accessibilityHidden(true)
    }

    private var sky: [Color] {
        switch ridgeline.light {
        case .dawn: [Color(red: 0.55, green: 0.66, blue: 0.84), Color(red: 0.98, green: 0.82, blue: 0.68)]
        case .day: [Color(red: 0.42, green: 0.67, blue: 0.90), Color(red: 0.86, green: 0.93, blue: 0.96)]
        case .dusk: [Color(red: 0.30, green: 0.32, blue: 0.56), Color(red: 0.95, green: 0.60, blue: 0.46)]
        case .night: [Color(red: 0.06, green: 0.09, blue: 0.20), Color(red: 0.20, green: 0.28, blue: 0.44)]
        }
    }

    private func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private func ridge(_ heights: [Double], in size: CGSize) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        for (index, height) in heights.enumerated() {
            path.addLine(to: CGPoint(x: size.width * Double(index) / Double(heights.count - 1), y: size.height * (1 - height)))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        return path
    }
}
