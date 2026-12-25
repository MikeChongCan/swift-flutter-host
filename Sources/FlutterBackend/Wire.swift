import Foundation
import _SwiftUICore

/// Wire format version 1, little-endian, no padding. A batch is a header and operations; see `Op` and `NodeKind`.
/// Another major version refuses to start; a minor version only adds operations.
enum Wire {
    static let magic: UInt32 = 0x3142_4653 // "SFB1"
    static let major: UInt16 = 1
    static let minor: UInt16 = 1
    static let headerLength = 24

    enum Op: UInt8 {
        case create = 1, content, frame, children, destroy, presentation
        /// The name of something that is not supported, once per session. For node 0.
        case report
    }

    enum NodeKind: UInt8 {
        case container = 0, text, color, textField, button
        /// Drawn as an error box with the name of what is missing.
        case unsupported = 255
    }
}

struct ByteWriter {
    private(set) var bytes: [UInt8] = []

    var count: Int { bytes.count }
    mutating func removeAll() { bytes.removeAll(keepingCapacity: true) }

    mutating func integer<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }
    mutating func u8(_ value: UInt8) { bytes.append(value) }
    mutating func bool(_ value: Bool) { bytes.append(value ? 1 : 0) }
    mutating func i32(_ value: Int) { integer(Int32(truncatingIfNeeded: value)) }
    mutating func f32(_ value: CGFloat) { integer(Float(value).bitPattern) }
    mutating func string(_ value: String) {
        var value = value
        value.withUTF8 { utf8 in
            i32(utf8.count)
            bytes.append(contentsOf: utf8)
        }
    }
    mutating func overwrite(_ value: UInt32, at offset: Int) {
        withUnsafeBytes(of: value.littleEndian) { for (index, byte) in $0.enumerated() { bytes[offset + index] = byte } }
    }

    /// Alpha, red, green, blue, 8 bits each.
    mutating func color(_ color: Color.Resolved) {
        func channel(_ value: Float) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        integer(channel(color.opacity) << 24 | channel(color.red) << 16 | channel(color.green) << 8 | channel(color.blue))
    }

    mutating func font(_ font: Font.Resolved) {
        f32(font.size)
        integer(font.weight.cssValue)
        bool(font.italic)
        bool(font.monospacedDigit)
        u8(font.design == .monospaced ? 1 : 0)
    }

    mutating func text(_ text: ResolvedText) {
        font(text.font)
        color(text.color)
        i32(text.lineLimit ?? 0)
        u8(text.alignment == .leading ? 0 : text.alignment == .center ? 1 : 2)
        f32(text.tracking)
        f32(text.lineSpacing)
        string(text.string)
    }
}

extension Font.Weight {
    /// 100 to 900
    var cssValue: UInt16 {
        switch value {
        case ..<(-0.7): 100
        case ..<(-0.5): 200
        case ..<(-0.2): 300
        case ..<0.1: 400
        case ..<0.27: 500
        case ..<0.35: 600
        case ..<0.5: 700
        case ..<0.6: 800
        default: 900
        }
    }
}

extension ResolvedText {
    /// What this version of the wire format cannot say. Reported, never dropped in silence.
    var unsupportedParts: [String] {
        var parts: [String] = []
        if !runs.isEmpty { parts.append("styled runs") }
        if strikethrough || underline { parts.append("strikethrough, underline") }
        if baselineOffset != 0 { parts.append("baselineOffset") }
        if lineSpacing != 0 { parts.append("lineSpacing") }
        if background != nil { parts.append("text background") }
        if minimumScaleFactor != 1 { parts.append("minimumScaleFactor") }
        if truncationMode != .tail { parts.append("truncationMode") }
        if isRedacted { parts.append("redacted") }
        if gradient != nil { parts.append("gradient") }
        if link != nil { parts.append("link") }
        if allowsTightening { parts.append("allowsTightening") }
        if contentTransition != .interpolate { parts.append("contentTransition") }
        return parts + font.unsupportedParts
    }
}

extension Font.Resolved {
    var unsupportedParts: [String] {
        (name != nil ? ["custom font"] : []) + (design == .serif || design == .rounded ? ["font design"] : [])
    }
}

extension ResolvedTextField {
    var unsupportedParts: [String] {
        var parts = font.unsupportedParts
        if style == .roundedBorder || style == .squareBorder { parts.append("textFieldStyle") }
        if alignment != .leading { parts.append("multilineTextAlignment") }
        if keyboardType != 0 { parts.append("keyboardType") }
        if autocapitalization != nil { parts.append("textInputAutocapitalization") }
        if isAutocorrectionDisabled { parts.append("autocorrectionDisabled") }
        if contentType != nil { parts.append("textContentType") }
        if lineSpacing != 0 { parts.append("lineSpacing") }
        if !foregroundRuns.isEmpty || !styleRuns.isEmpty { parts.append("styled runs") }
        if showsLineNumbers { parts.append("line numbers") }
        if showsFindNavigator { parts.append("findNavigator") }
        if showsFormattingControls { parts.append("formatting controls") }
        return parts
    }
}

extension ResolvedButton {
    var unsupportedParts: [String] {
        var parts: [String] = []
        switch style {
        case .plain, .borderless, .link: break
        case .automatic, .bordered, .borderedProminent: parts.append("buttonStyle \(style)")
        }
        if tint != nil { parts.append("tint") }
        if repeats { parts.append("buttonRepeatBehavior") }
        if borderShape != .automatic { parts.append("buttonBorderShape") }
        if isOn { parts.append("selected toggle") }
        return parts
    }
}
