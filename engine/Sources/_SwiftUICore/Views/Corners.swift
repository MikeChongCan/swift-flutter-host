import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Whether the corners of rounded shapes follow Apple's curve: the backend's `drawsAppleCorners`, set by the view graph.
/// Not in the environment, because a `Path` has none: apps make paths in shapes of their own, in a canvas and outside of views.
enum CornerRule {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var value = false

    static var isApple: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

extension Path {
    /// A rectangle with Apple's corners. All numbers and rules here are read from the paths that Apple's `Path`, `RoundedRectangle`,
    /// `UnevenRoundedRectangle` and `Capsule` give for rectangles of many sizes (iOS 27.3 and macOS 27.3).
    ///
    /// A continuous corner is three curves. It begins 1.53 radii before the corner, or earlier if the edge is too short for that.
    mutating func addCorners(of rect: CGRect, topLeading: CGSize, bottomLeading: CGSize, bottomTrailing: CGSize, topTrailing: CGSize, style: RoundedCornerStyle) {
        // In the order of drawing, from the lower right corner on: the edge after a corner goes to the next one.
        let asked = [bottomTrailing, bottomLeading, topLeading, topTrailing].map { CGSize(width: max(0, $0.width), height: max(0, $0.height)) }
        /// The corner at the other end of the horizontal and of the vertical edge.
        let acrossX = [1, 0, 3, 2], acrossY = [3, 2, 1, 0]
        // A radius gets half of an edge, or what the other corner leaves. A corner that is not round keeps its form.
        let radii = asked.indices.map { index -> CGSize in
            let size = asked[index]
            guard size.width > 0, size.height > 0 else { return .zero }
            let width = max(rect.width / 2, rect.width - asked[acrossX[index]].width), height = max(rect.height / 2, rect.height - asked[acrossY[index]].height)
            let scale = min(1, width / size.width, height / size.height)
            return CGSize(width: size.width * scale, height: size.height * scale)
        }
        guard radii.contains(where: { $0.width > 0 && $0.height > 0 }) else { return addRect(rect) }

        let corners = [CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY)]
        // The line starts in the middle of the right edge and goes down. Trims and dashes begin there.
        move(to: CGPoint(x: rect.maxX, y: (rect.minY + radii[3].height + rect.maxY - radii[0].height) / 2))
        for index in 0..<4 {
            let corner = corners[index], radius = radii[index]
            /// From the corner into the rectangle, in radii.
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: corner.x + (corner.x == rect.maxX ? -x : x) * radius.width, y: corner.y + (corner.y == rect.maxY ? -y : y) * radius.height)
            }
            let edgeX = CornerEdge(length: rect.width, radius: radius.width, other: radii[acrossX[index]].width, style: style)
            let edgeY = CornerEdge(length: rect.height, radius: radius.height, other: radii[acrossY[index]].height, style: style)
            /// `along`: on the edge where the line comes from. That is a vertical one at the lower right and the upper left.
            func place(_ along: CGFloat, _ across: CGFloat) -> CGPoint { index % 2 == 0 ? point(across, along) : point(along, across) }
            let (first, last): (CornerEdge, CornerEdge) = index % 2 == 0 ? (edgeY, edgeX) : (edgeX, edgeY)
            addLine(to: place(first.start, 0))
            switch style {
            case .circular:
                addCurve(to: place(0, 1), control1: place(first.near, 0), control2: place(0, last.near))
            case .continuous:
                addCurve(to: place(0.631494, 0.0749114), control1: place(first.far, 0), control2: place(first.near, 0))
                addCurve(to: place(0.0749114, 0.631494), control1: place(0.372824, 0.16906), control2: place(0.16906, 0.372824))
                addCurve(to: place(0, last.start), control1: place(0, last.near), control2: place(0, last.far))
            }
        }
        closeSubpath()
    }

    /// Where a corner begins on one of its edges, and the two control points there. In radii from the corner.
    private struct CornerEdge {
        var start: CGFloat, far: CGFloat, near: CGFloat

        init(length: CGFloat, radius: CGFloat, other: CGFloat, style: RoundedCornerStyle) {
            guard style == .continuous else {
                (start, far, near) = (1, 1, 1 - 0.5522847)
                return
            }
            // The corners of an edge share it in the ratio of their radii.
            let full: CGFloat = 1.5286649, room = radius > 0 ? length / (radius + other) : full
            guard room < full else {
                (start, far, near) = (full, 1.08849, 0.868407)
                return
            }
            let part = max(0, (room - 1) / (full - 1))
            (start, far, near) = (max(1, room), 0.96 + 0.12849 * part, 0.82 + 0.048407 * part)
        }
    }
}
