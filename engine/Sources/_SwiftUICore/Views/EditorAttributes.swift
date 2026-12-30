import Foundation

extension _TextInput {
    /// Keep the editable string as the only source of indices. Flutter's editor
    /// and the selection binding both use UTF-16, including for emoji.
    static func styles(of text: AttributedString, in environment: EnvironmentValues) -> [ResolvedTextField.StyleRun] {
        var result = [ResolvedTextField.StyleRun]()
        var offset = 0
        for run in text.runs {
            let start = offset
            for scalar in text.unicodeScalars[run.range] { offset += scalar.utf16.count }
            let font = run[TextAttributes.FontAttribute.self]?.resolve(environment.dynamicTypeSize)
            let background = run[TextAttributes.BackgroundColorAttribute.self]?.resolve(in: environment)
            let intent = run.inlinePresentationIntent
            let bold = intent?.contains(.stronglyEmphasized) == true
            let italic = intent?.contains(.emphasized) == true
            let mono = intent?.contains(.code) == true
            var strike = intent?.contains(.strikethrough) == true
            var underline = false
            var tracking: CGFloat?
            #if os(Android) || os(Linux) || os(Windows)
            strike = strike || run[TextAttributes.StrikethroughStyleAttribute.self] != nil
            underline = run[TextAttributes.UnderlineStyleAttribute.self] != nil
            tracking = run[TextAttributes.TrackingAttribute.self] ?? run[TextAttributes.KerningAttribute.self]
            #endif
            guard font != nil || background != nil || bold || italic || mono || strike || underline || tracking != nil else { continue }
            result.append(.init(
                range: start..<offset, background: background, isBold: bold, isItalic: italic,
                isStruckThrough: strike, isMonospaced: mono, scale: 1, preview: nil, color: nil,
                shows: .always, block: nil, font: font, isUnderlined: underline, tracking: tracking))
        }
        return result
    }
}
