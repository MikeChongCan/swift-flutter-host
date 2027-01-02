import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension Path {
    public init(roundedRect rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle = .continuous) {
        self.init()
        addRoundedRect(in: rect, cornerSize: cornerSize, style: style)
    }

    public init(roundedRect rect: CGRect, cornerRadii: RectangleCornerRadii, style: RoundedCornerStyle = .continuous) {
        self.init()
        addRoundedRect(in: rect, cornerRadii: cornerRadii, style: style)
    }

    public mutating func addRoundedRect(in rect: CGRect, cornerRadii: RectangleCornerRadii,
                                        style: RoundedCornerStyle = .continuous, transform: CGAffineTransform = .identity) {
        func size(_ r: CGFloat) -> CGSize { CGSize(width: r, height: r) }
        var path = Path()
        path.addCorners(of: rect, topLeading: size(cornerRadii.topLeading), bottomLeading: size(cornerRadii.bottomLeading),
                        bottomTrailing: size(cornerRadii.bottomTrailing), topTrailing: size(cornerRadii.topTrailing), style: style)
        addPath(path, transform: transform)
    }

    public mutating func addPath(_ path: Path, transform: CGAffineTransform) {
        addPath(transform == .identity ? path : path.applying(transform))
    }

    public mutating func addRect(_ rect: CGRect, transform: CGAffineTransform) {
        addPath(Path(rect), transform: transform)
    }

    public mutating func addRects(_ rects: [CGRect], transform: CGAffineTransform = .identity) {
        for rect in rects { addRect(rect, transform: transform) }
    }

    public mutating func addEllipse(in rect: CGRect, transform: CGAffineTransform) {
        addPath(Path(ellipseIn: rect), transform: transform)
    }

    public var currentPoint: CGPoint? {
        guard let last = elements.last else { return nil }
        switch last {
        case .move(let point), .line(let point), .quadCurve(let point, _), .curve(let point, _, _): return point
        case .closeSubpath:
            for case let .move(start) in elements.reversed() { return start }
            return nil
        }
    }

    public func forEach(_ body: (Element) -> Void) { elements.forEach(body) }

    #if canImport(CoreGraphics)
    public func contains(_ point: CGPoint, eoFill: Bool = false) -> Bool {
        cgPath.contains(point, using: eoFill ? .evenOdd : .winding)
    }
    #endif

    public mutating func addArc(center: CGPoint, radius: CGFloat, startAngle: Angle, endAngle: Angle,
                                clockwise: Bool, transform: CGAffineTransform) {
        var delta = endAngle.radians - startAngle.radians
        let turn = 2 * Double.pi
        if clockwise && delta > 0 { delta = delta.truncatingRemainder(dividingBy: turn) - turn }
        if !clockwise && delta < 0 { delta = delta.truncatingRemainder(dividingBy: turn) + turn }
        addRelativeArc(center: center, radius: radius, startAngle: startAngle, delta: .radians(delta), transform: transform)
    }

    public mutating func addRelativeArc(center: CGPoint, radius: CGFloat, startAngle: Angle, delta: Angle,
                                       transform: CGAffineTransform = .identity) {
        guard startAngle.radians.isFinite, delta.radians.isFinite, radius.isFinite else {
            UnsupportedNotes.shared.add("Path.addRelativeArc: nonfinite geometry")
            return
        }
        // Each cubic spans at most one quadrant. Transform the controls as well as the endpoints.
        let angle = CGFloat(startAngle.radians)
        let sweep = CGFloat(delta.radians)
        func point(_ a: CGFloat, tangent: CGFloat = 0) -> CGPoint {
            CGPoint(x: center.x + radius * (cos(a) - tangent * sin(a)),
                    y: center.y + radius * (sin(a) + tangent * cos(a))).applying(transform)
        }
        guard abs(sweep) <= 4096 * .pi else {
            UnsupportedNotes.shared.add("Path.addRelativeArc: excessive sweep")
            return
        }
        let start = point(angle)
        if isEmpty { move(to: start) } else if currentPoint != start { addLine(to: start) }
        guard sweep != 0 else { return }
        let count = max(1, Int(ceil(abs(sweep) / (.pi / 2))))
        let step = sweep / CGFloat(count)
        let k = 4 / 3 * tan(step / 4)
        for index in 0..<count {
            let a = angle + CGFloat(index) * step, b = a + step
            addCurve(to: point(b), control1: point(a, tangent: k), control2: point(b, tangent: -k))
        }
    }

    public mutating func addArc(tangent1End corner: CGPoint, tangent2End end: CGPoint, radius: CGFloat,
                                transform: CGAffineTransform = .identity) {
        guard let currentPoint else { move(to: corner.applying(transform)); return }
        let start = currentPoint.applying(transform.inverted())
        let a = start - corner, b = end - corner
        let cross = a.x * b.y - a.y * b.x
        guard radius > 0, cross != 0 else { addLine(to: corner.applying(transform)); return }
        let turn = atan2(-cross, -(a.x * b.x + a.y * b.y))
        let distance = radius * tan(abs(turn) / 2)
        let length = hypot(a.x, a.y)
        let direction = CGPoint(x: -a.x / length, y: -a.y / length)
        let signedRadius = turn > 0 ? radius : -radius
        let tangent = CGPoint(x: corner.x - distance * direction.x, y: corner.y - distance * direction.y)
        let center = CGPoint(x: tangent.x - signedRadius * direction.y, y: tangent.y + signedRadius * direction.x)
        let angle = atan2(tangent.y - center.y, tangent.x - center.x)
        addRelativeArc(center: center, radius: radius, startAngle: .radians(Double(angle)), delta: .radians(Double(turn)), transform: transform)
    }
}

extension Path: LosslessStringConvertible {
    public var description: String {
        func pair(_ point: CGPoint) -> String { "\(point.x) \(point.y)" }
        return elements.map { element in
            switch element {
            case .move(let point): "\(pair(point)) m"
            case .line(let point): "\(pair(point)) l"
            case .quadCurve(let point, let control): "\(pair(control)) \(pair(point)) q"
            case .curve(let point, let first, let second): "\(pair(first)) \(pair(second)) \(pair(point)) c"
            case .closeSubpath: "h"
            }
        }.joined(separator: " ")
    }

    public init?(_ description: String) {
        self.init()
        var values: [CGFloat] = []
        func point(_ i: Int) -> CGPoint { CGPoint(x: values[i], y: values[i + 1]) }
        for token in description.split(whereSeparator: { $0.isWhitespace }) {
            if let number = Double(token) {
                guard number.isFinite, values.count < 6 else { return nil }
                values.append(CGFloat(number))
                continue
            }
            switch (token, values.count) {
            case ("m", 2): move(to: point(0))
            case ("l", 2): addLine(to: point(0))
            case ("q", 4): addQuadCurve(to: point(2), control: point(0))
            case ("c", 6): addCurve(to: point(4), control1: point(0), control2: point(2))
            case ("h", 0): closeSubpath()
            default: return nil
            }
            values.removeAll(keepingCapacity: true)
        }
        if !values.isEmpty { return nil }
    }
}

extension Path {
    public func normalized(eoFill: Bool = false) -> Path {
        #if canImport(ObjectiveC)
        Path(cgPath.normalized(using: eoFill ? .evenOdd : .winding))
        #else
        guard let operation = Self._platformOperation else {
            return _noteUnsupported(self, true, "Path.normalized: path operations unavailable")
        }
        return operation(self, self, .union, eoFill)
        #endif
    }

    #if canImport(ObjectiveC)
    public func strokedPath(_ style: StrokeStyle) -> Path {
        let cap: CGLineCap = switch style.lineCap {
        case .butt: .butt
        case .round: .round
        case .square: .square
        }
        let join: CGLineJoin = switch style.lineJoin {
        case .bevel: .bevel
        case .round: .round
        case .miter: .miter
        }
        let path = style.dash.isEmpty ? cgPath : cgPath.copy(dashingWithPhase: style.dashPhase, lengths: style.dash)
        return Path(path.copy(strokingWithWidth: style.lineWidth, lineCap: cap, lineJoin: join, miterLimit: style.miterLimit))
    }
    #else
    @available(*, unavailable, message: "The portable graphics backend cannot convert a stroke into a fill path")
    public func strokedPath(_ style: StrokeStyle) -> Path { fatalError("Unavailable") }
    #endif
}
