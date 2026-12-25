import Foundation
import Testing
@testable import _SwiftUICore

/// Expected: what Apple's SwiftUI gives for the same shapes (read on macOS 27.3; iOS 27.3 draws the same). M move, L line, C curve.
@MainActor
struct CornerTests {
    /// Radii: top leading, bottom leading, bottom trailing, top trailing.
    private func path(_ width: CGFloat, _ height: CGFloat, _ radii: [CGSize], _ style: RoundedCornerStyle) -> Path {
        var path = Path()
        path.addCorners(of: CGRect(x: 0, y: 0, width: width, height: height), topLeading: radii[0], bottomLeading: radii[1], bottomTrailing: radii[2], topTrailing: radii[3], style: style)
        return path
    }

    private func expect(_ path: Path, _ apple: String, _ name: Comment) {
        var verbs = "", points: [CGPoint] = []
        for element in path.elements {
            switch element {
            case .move(let to): verbs += "M"; points.append(to)
            case .line(let to): verbs += "L"; points.append(to)
            case .quadCurve(let to, let control): verbs += "Q"; points += [control, to]
            case .curve(let to, let control1, let control2): verbs += "C"; points += [control1, control2, to]
            case .closeSubpath: verbs += "Z"
            }
        }
        let numbers = apple.split { !"0123456789.".contains($0) }.map { Double($0)! }
        #expect(verbs == apple.filter(\.isLetter), name)
        #expect(points.count * 2 == numbers.count, name)
        for (index, point) in points.enumerated() where index * 2 + 1 < numbers.count {
            #expect(abs(point.x - numbers[index * 2]) < 0.002 && abs(point.y - numbers[index * 2 + 1]) < 0.002, "\(name) point \(index): \(point)")
        }
    }

    @Test func cornersAreThoseOfApple() {
        func round(_ radii: CGFloat...) -> [CGSize] { radii.map { CGSize(width: $0, height: $0) } }
        expect(path(100, 60, round(40, 0, 0, 10), .continuous), """
            M 100,35 L 100,60 C 100,60 100,60 100,60 C 100,60 100,60 100,60 C 100,60 100,60 100,60 L 0,60 C 0,60 0,60 0,60 C 0,60 0,60 0,60 C
            0,60 0,60 0,60 L 0,60 C 0,43.2609 0,34.6313 2.9965,25.2598 C 6.7624,14.913 14.913,6.7624 25.2598,2.9965 C 34.7363,0 43.5396,0
            61.1466,0 L 84.7134,0 C 89.1151,0 91.3159,0 93.6851,0.7491 C 96.2718,1.6906 98.3094,3.7282 99.2509,6.3149 C 100,8.6841 100,10.8849
            100,15.2866 Z
            """, "UnevenRoundedRectangle, one edge too short")
        expect(path(100, 100, round(80, 0, 0, 40), .continuous), """
            M 100,70 L 100,100 C 100,100 100,100 100,100 C 100,100 100,100 100,100 C 100,100 100,100 100,100 L 0,100 C 0,100 0,100 0,100 C
            0,100 0,100 0,100 C 0,100 0,100 0,100 L 0,91.7199 C 0,65.3094 0,52.1044 4.4947,37.8896 C 10.1436,22.3694 22.3694,10.1436
            37.8896,4.4947 C 49.2,0 57.6,0 60,0 L 60,0 C 61.6,0 67.2,0 74.7402,2.9965 C 85.087,6.7624 93.2376,14.913 97.0035,25.2598 C
            100,34.7363 100,43.5396 100,61.1466 Z
            """, "two radii too large for their edge")
        expect(path(100, 100, round(30, 30, 30, 30), .continuous), """
            M 100,50 L 100,54.1401 C 100,67.3453 100,73.9478 97.7527,81.0552 C 94.9282,88.8153 88.8153,94.9282 81.0552,97.7527 C 73.9478,100
            67.3453,100 54.1401,100 L 45.8599,100 C 32.6547,100 26.0522,100 18.9448,97.7527 C 11.1847,94.9282 5.0718,88.8153 2.2473,81.0552 C
            0,73.9478 0,67.3453 0,54.1401 L 0,45.8599 C 0,32.6547 0,26.0522 2.2473,18.9448 C 5.0718,11.1847 11.1847,5.0718 18.9448,2.2473 C
            26.0522,0 32.6547,0 45.8599,0 L 54.1401,0 C 67.3453,0 73.9478,0 81.0552,2.2473 C 88.8153,5.0718 94.9282,11.1847 97.7527,18.9448 C
            100,26.0522 100,32.6547 100,45.8599 Z
            """, "all edges long enough or a little short")
        expect(path(40, 40, round(20, 20, 20, 20), .continuous), """
            M 40,20 L 40,20 C 40,20.8 40,23.6 38.5018,27.3701 C 36.6188,32.5435 32.5435,36.6188 27.3701,38.5018 C 23.6,40 20.8,40 20,40 L
            20,40 C 19.2,40 16.4,40 12.6299,38.5018 C 7.4565,36.6188 3.3812,32.5435 1.4982,27.3701 C 0,23.6 0,20.8 0,20 L 0,20 C 0,19.2 0,16.4
            1.4982,12.6299 C 3.3812,7.4565 7.4565,3.3812 12.6299,1.4982 C 16.4,0 19.2,0 20,0 L 20,0 C 20.8,0 23.6,0 27.3701,1.4982 C
            32.5435,3.3812 36.6188,7.4565 38.5018,12.6299 C 40,16.4 40,19.2 40,20 Z
            """, "a capsule in a square")
        expect(path(100, 60, round(80, 20, 30, 50), .circular), """
            M 100,30 L 100,30 C 100,46.5685 86.5685,60 70,60 L 20,60 C 8.9543,60 0,51.0457 0,40 L 0,40 C 0,17.9086 17.9086,0 40,0 L 70,0 C
            86.5685,0 100,13.4315 100,30 Z
            """, "four arcs, three too large")
        expect(path(200, 100, Array(repeating: CGSize(width: 150, height: 20), count: 4), .continuous), """
            M 200,50 L 200,79.6178 C 200,85.4868 200,88.4212 192.5089,91.5801 C 183.094,95.029 162.7176,97.7459 136.8506,99.0012 C 118,100
            104,100 100,100 L 100,100 C 96,100 82,100 63.1494,99.0012 C 37.2824,97.7459 16.906,95.029 7.4911,91.5801 C 0,88.4212 0,85.4868
            0,79.6178 L 0,20.3822 C 0,14.5132 0,11.5788 7.4911,8.4199 C 16.906,4.971 37.2824,2.2541 63.1494,0.9988 C 82,0 96,0 100,0 L 100,0 C
            104,0 118,0 136.8506,0.9988 C 162.7176,2.2541 183.094,4.971 192.5089,8.4199 C 200,11.5788 200,14.5132 200,20.3822 Z
            """, "not round, continuous")
        expect(path(200, 100, Array(repeating: CGSize(width: 150, height: 20), count: 4), .circular), """
            M 200,50 L 200,86.6667 C 200,94.0305 155.2285,100 100,100 L 100,100 C 44.7715,100 0,94.0305 0,86.6667 L 0,13.3333 C 0,5.9695
            44.7715,0 100,0 L 100,0 C 155.2285,0 200,5.9695 200,13.3333 Z
            """, "not round, circular")
        expect(path(200, 100, round(0, 0, -5, 0), .continuous), "M 0,0 L 200,0 L 200,100 L 0,100 Z", "no corner")
    }

    /// A backend that does not ask for Apple's corners gets arcs, whatever the style.
    @Test func otherBackendsGetArcs() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
        var arcs = Path()
        arcs.addRoundedRect(in: rect, cornerSize: CGSize(width: 20, height: 20))
        #expect(RoundedRectangle(cornerRadius: 20).path(in: rect) == arcs)
        #expect(Path(roundedRect: rect, cornerRadius: 20) == arcs)
    }
}
