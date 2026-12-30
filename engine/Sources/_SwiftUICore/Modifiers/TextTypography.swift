import Foundation

struct TextTypography: Sendable {
    var scale: TextScale = .default
    var language: TypesettingLanguage = .automatic
    var direction: Text.WritingDirectionStrategy = .default
    var alignment: Text.AlignmentStrategy = .default
    var affinity: TextSelectionAffinity = .automatic

    func writingDirection(of string: String, fallback: LayoutDirection) -> LayoutDirection {
        guard direction != .layoutBased else { return fallback }
        return TextTypography.firstDirection(in: string) ?? fallback
    }

    func alignmentDirection(layout: LayoutDirection, writing: LayoutDirection, editable: Bool) -> LayoutDirection {
        alignment == .writingDirectionBased || (editable && alignment == .default) ? writing : layout
    }

    // ICU's Unicode bidi classes include characters such as Arabic presentation
    // forms and scripts outside the BMP. Directional isolates can also set a base.
    private static let strongBidi = try? NSRegularExpression(pattern: #"([\p{bc=L}\u2066])|([\p{bc=R}\p{bc=AL}\u2067])"#)

    private static func firstDirection(in text: String) -> LayoutDirection? {
        guard let match = strongBidi?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return match.range(at: 1).location == NSNotFound ? .rightToLeft : .leftToRight
    }

    func hasMixedParagraphDirections(_ string: String, fallback: LayoutDirection) -> Bool {
        guard direction != .layoutBased, string.contains(where: \.isNewline) else { return false }
        let base = writingDirection(of: string, fallback: fallback)
        return string.split(whereSeparator: \.isNewline).contains { paragraph in
            TextTypography.firstDirection(in: String(paragraph)).map { $0 != base } ?? false
        }
    }

    func font(_ font: Font, in environment: EnvironmentValues) -> Font.Resolved {
        var font = font.resolve(in: environment)
        if scale == .secondary, font.design != .monospaced, font.name == nil, font.size.isFinite, font.size > 0 {
            font.nominalSize = font.size
            font.size *= Self.secondaryFactor(font.size)
        }
        return font
    }

    // Effective system-font advances from ImageRenderer at a range of point sizes.
    private static func secondaryFactor(_ size: CGFloat) -> CGFloat {
        let curve: [(size: CGFloat, factor: CGFloat)] = [
            (6, 0.856), (17, 0.844), (20, 0.820), (30, 0.731), (44, 0.644),
            (60, 0.543), (72, 0.479), (160, 0.474),
        ]
        guard size > curve[0].size else { return curve[0].factor }
        for (a, b) in zip(curve, curve.dropFirst()) where size <= b.size {
            return a.factor + (b.factor - a.factor) * (size - a.size) / (b.size - a.size)
        }
        return curve.last!.factor
    }
}

extension TypesettingLanguage {
    var identifier: String? { language?.minimalIdentifier }
}

private struct TextTypographyKey: EnvironmentKey { static let defaultValue = TextTypography() }

extension EnvironmentValues {
    var _textTypography: TextTypography {
        get { self[TextTypographyKey.self] }
        set { self[TextTypographyKey.self] = newValue }
    }
}
