import Foundation
import _SwiftUICore

extension ResolvedGradient {
    /// The stops for Flutter, which mixes the colours between two stops in sRGB. SwiftUI's default is OKLab with premultiplied opacity
    /// (measured on iOS 27.3), so there are stops in between, close enough that no channel is off by more than half of 1/255.
    var stopsInSRGB: [Stop] {
        guard colorSpace != .device, var last = stops.first else { return stops }
        var result = [last]
        for stop in stops.dropFirst() {
            // What cannot be seen has no part in the colour: red to clear blue stays red.
            var from = last, to = stop
            if from.color.opacity == 0 { from.color = to.color; from.color.opacity = 0 }
            if last.color.opacity > 0, to.color.opacity == 0 { to.color = from.color; to.color.opacity = 0 }
            if from != last { result.append(from) }
            if to.location > from.location { Self.addStops(between: from, and: to, to: &result) }
            result.append(to)
            if to != stop { result.append(stop) }
            last = stop
        }
        return result
    }

    private static func addStops(between from: Stop, and to: Stop, to result: inout [Stop]) {
        let start = OKLab(from.color), end = OKLab(to.color)
        func add(_ low: Double, _ lowColor: Color.Resolved, _ high: Double, _ highColor: Color.Resolved, _ depth: Int) {
            guard depth > 0 else { return }
            func mixed(_ part: Double) -> Color.Resolved { OKLab.mix(start, end, low + (high - low) * part).color }
            let middle = mixed(0.5)
            func isOff(_ part: Double, _ color: Color.Resolved) -> Bool {
                [\Color.Resolved.red, \.green, \.blue].contains { channel in
                    let straight = lowColor[keyPath: channel] + (highColor[keyPath: channel] - lowColor[keyPath: channel]) * Float(part)
                    return abs(color[keyPath: channel] - straight) > 0.5 / 255
                }
            }
            guard isOff(0.5, middle) || isOff(0.25, mixed(0.25)) || isOff(0.75, mixed(0.75)) else { return }
            let half = (low + high) / 2
            add(low, lowColor, half, middle, depth - 1)
            var stop = from
            stop.color = middle
            stop.location = from.location + (to.location - from.location) * CGFloat(half)
            result.append(stop)
            add(half, middle, high, highColor, depth - 1)
        }
        add(0, from.color, 1, to.color, 6)
    }
}

/// A colour in OKLab (Björn Ottosson, public domain), where equal steps look equal.
private struct OKLab {
    var l: Double, a: Double, b: Double, opacity: Double

    /// Premultiplied: each colour counts as much as it covers.
    static func mix(_ from: OKLab, _ to: OKLab, _ part: Double) -> OKLab {
        let opacity = from.opacity + (to.opacity - from.opacity) * part
        let share = opacity > 0 ? to.opacity * part / opacity : part
        func value(_ from: Double, _ to: Double) -> Double { from + (to - from) * share }
        return OKLab(l: value(from.l, to.l), a: value(from.a, to.a), b: value(from.b, to.b), opacity: opacity)
    }

    init(l: Double, a: Double, b: Double, opacity: Double) { (self.l, self.a, self.b, self.opacity) = (l, a, b, opacity) }

    init(_ color: Color.Resolved) {
        func linear(_ value: Float) -> Double { let v = Double(min(max(value, 0), 1)); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let (r, g, b) = (linear(color.red), linear(color.green), linear(color.blue))
        let long = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let medium = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let short = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        self.init(
            l: 0.2104542553 * long + 0.7936177850 * medium - 0.0040720468 * short,
            a: 1.9779984951 * long - 2.4285922050 * medium + 0.4505937099 * short,
            b: 0.0259040371 * long + 0.7827717662 * medium - 0.8086757660 * short,
            opacity: Double(color.opacity))
    }

    var color: Color.Resolved {
        func cube(_ value: Double) -> Double { value * value * value }
        let long = cube(l + 0.3963377774 * a + 0.2158037573 * b), medium = cube(l - 0.1055613458 * a - 0.0638541728 * b), short = cube(l - 0.0894841775 * a - 1.2914855480 * b)
        func gamma(_ value: Double) -> Float { let v = min(max(value, 0), 1); return Float(v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055) }
        return Color.Resolved(
            red: gamma(4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short),
            green: gamma(-1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short),
            blue: gamma(-0.0041960863 * long - 0.7034186147 * medium + 1.7076147010 * short),
            opacity: Float(opacity))
    }
}
