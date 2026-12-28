import Foundation
import _SwiftUICore

extension NSAttributedString.Key {
    public static let font = NSAttributedString.Key("NSFont")
    public static let kern = NSAttributedString.Key("NSKern")
    public static let tracking = NSAttributedString.Key("NSTracking")
    public static let foregroundColor = NSAttributedString.Key("NSColor")
    public static let backgroundColor = NSAttributedString.Key("NSBackgroundColor")
}

extension NSString {
    public func size(withAttributes attrs: [NSAttributedString.Key: Any]? = nil) -> CGSize {
        guard length > 0 else { return .zero }
        let run = MeasurementRun(self as String, attributes: attrs ?? [:])
        return onMainActor { measureString([run], api: "NSString.size") }
    }
}

extension NSAttributedString {
    public func size() -> CGSize {
        guard length > 0 else { return .zero }
        let source = string as NSString
        var runs: [MeasurementRun] = []
        var range = NSRange(location: 0, length: 0)
        while NSMaxRange(range) < length {
            let attributes = self.attributes(at: NSMaxRange(range), effectiveRange: &range)
            let run = MeasurementRun(source.substring(with: range), attributes: attributes)
            // Colour alone must not break shaping.
            if let last = runs.last, last.font == run.font, last.tracking == run.tracking {
                runs[runs.count - 1].string += run.string
            } else {
                runs.append(run)
            }
        }
        return onMainActor { [runs] in measureString(runs, api: "NSAttributedString.size") }
    }
}

/// Extract values before asking the renderer. The input may be mutable and
/// its attribute dictionary need not be safe to transfer to the main thread.
private struct MeasurementRun: Sendable {
    var string: String
    let font: Font.Resolved
    let tracking: CGFloat

    init(_ string: String, attributes: [NSAttributedString.Key: Any]) {
        self.string = string
        if let value = attributes[.font] as? UIFont {
            font = Font(value).resolve()
        } else {
            if attributes[.font] != nil { note("String measurement: invalid font") }
            font = Font.system(size: 12).resolve()
        }
        if let raw = attributes[.tracking] ?? attributes[.kern] {
            if let amount = raw as? CGFloat, amount.isFinite {
                tracking = amount
            } else if let number = raw as? NSNumber, number.doubleValue.isFinite {
                tracking = CGFloat(number.doubleValue)
            } else {
                note("String measurement: invalid character spacing")
                tracking = 0
            }
        } else {
            tracking = 0
        }
        for key in attributes.keys {
            switch key {
            case .font, .kern, .tracking, .foregroundColor, .backgroundColor: break
            default: note("String measurement: unsupported attribute")
            }
        }
    }
}

@MainActor private func measureString(_ runs: [MeasurementRun], api: String) -> CGSize {
    guard let backend = ViewGraph._live.last?._backend else {
        note("\(api) before the first window")
        return .zero
    }

    // A paragraph carries one font face, with weight and tracking per range.
    // When faces differ, shape adjacent compatible runs together and align
    // their baselines. Glyphs across the group boundary cannot kern together.
    var groups: [ResolvedText] = []
    for run in runs {
        var text = Text(verbatim: run.string).resolve(in: EnvironmentValues())
        text.font = run.font
        text.tracking = run.tracking
        var face = run.font
        if let previous = groups.last { face.weight = previous.font.weight }
        if groups.last?.font == face {
            let i = groups.count - 1
            if groups[i].runs.isEmpty { groups[i].runs = groups[i].effectiveRuns }
            groups[i].runs.append(contentsOf: text.effectiveRuns)
            groups[i].string += run.string
        } else {
            groups.append(text)
        }
    }

    if groups.count == 1 {
        let text = groups[0]
        return CGSize(width: backend.unroundedTextWidth(text), height: backend.measureText(text, proposal: .unspecified).height)
    }
    note("NSAttributedString.size: mixed font faces measured separately")
    if runs.contains(where: { $0.string.contains(where: \.isNewline) }) {
        // The largest line determines the width, even when its first and
        // last words come from different font groups.
        var size = CGSize.zero
        var line: [MeasurementRun] = []
        for run in runs {
            for (index, part) in run.string.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
                if index > 0 {
                    let measured = measureString(line, api: api)
                    size.width = max(size.width, measured.width)
                    size.height += measured.height
                    line.removeAll(keepingCapacity: true)
                }
                var piece = run
                piece.string = String(part)
                if line.last?.string.isEmpty == true { line.removeLast() }
                if !piece.string.isEmpty || line.isEmpty { line.append(piece) }
            }
        }
        let last = measureString(line, api: api)
        return CGSize(width: max(size.width, last.width), height: size.height + last.height)
    }
    var width: CGFloat = 0, above: CGFloat = 0, below: CGFloat = 0
    for group in groups {
        let height = backend.measureText(group, proposal: .unspecified).height
        let baseline = backend.firstBaseline(of: group)
        width += backend.unroundedTextWidth(group)
        above = max(above, baseline)
        below = max(below, height - baseline)
    }
    return CGSize(width: width, height: above + below)
}
