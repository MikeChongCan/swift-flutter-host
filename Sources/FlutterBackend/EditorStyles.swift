import Foundation
import _SwiftUICore

extension ByteWriter {
    mutating func editorStyles(_ field: ResolvedTextField) {
        let colors = field.foregroundRuns
        let styles = field.styleRuns.filter { $0.preview == nil && $0.shows != .preview }
        i32(field.text.utf16.count)
        f32(field.lineSpacing)
        i32(colors.count + styles.count)
        if !colors.isEmpty {
            // Foreground ranges can arrive out of order. Map their scalar
            // boundaries in a single pass, without slicing at a surrogate.
            let boundaries = Set(colors.flatMap { [$0.range.lowerBound, $0.range.upperBound] })
            var offsets = [Int: Int]()
            var unit = 0
            for (index, scalar) in field.text.unicodeScalars.enumerated() {
                if boundaries.contains(index) { offsets[index] = unit }
                unit += scalar.utf16.count
            }
            for run in colors {
                i32(offsets[run.range.lowerBound] ?? unit)
                i32(offsets[run.range.upperBound] ?? unit)
                integer(UInt16(1))
                color(run.color)
            }
        }
        for run in styles {
            i32(run.range.lowerBound)
            i32(run.range.upperBound)
            var flags: UInt16 = 0
            if run.background != nil { flags |= 2 }
            if run.isBold { flags |= 4 }
            if run.isItalic { flags |= 8 }
            if run.isStruckThrough { flags |= 16 }
            if run.isMonospaced { flags |= 32 }
            if run.isUnderlined { flags |= 64 }
            if run.font != nil { flags |= 128 }
            if run.tracking != nil { flags |= 256 }
            if run.scale != 1 { flags |= 512 }
            integer(flags)
            if let background = run.background { color(background) }
            if let resolved = run.font { font(resolved) }
            if let tracking = run.tracking { f32(tracking) }
            if run.scale != 1 { f32(run.scale) }
        }
    }
}
