# Custom text rendering

Use `textRenderer` to draw the measured lines and runs of a `Text` view. `textRenderer` is inherited by texts inside the modified view hierarchy. Custom attributes stay in Swift and can be queried by type on a run or run slice. The inner attribute wins when the same type is attached more than once.

```swift
struct Marked: TextAttribute {}

struct Highlight: TextRenderer {
    var displayPadding: EdgeInsets { EdgeInsets(top: 2, leading: 2, bottom: 2, trailing: 2) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                if run[Marked.self] != nil {
                    let rect = run.typographicBounds.rect.insetBy(dx: -2, dy: -2)
                    context.fill(Path(rect), with: .color(.yellow.opacity(0.5)))
                }
                context.draw(run)
            }
        }
    }
}

(Text("Status: ") + Text("ready").customAttribute(Marked()))
    .textRenderer(Highlight())
```

`TextProxy.sizeThatFits(_:)` returns the ordinary text's size for the proposal you pass in. A renderer may override `sizeThatFits(proposal:text:)` when layout needs to accommodate extra content. `displayPadding` changes the drawing clip without adding to the measured size. The original text remains available for accessibility.

The Flutter backend shapes the paragraph and sends the resulting line metrics and visible grapheme cluster positions back to Swift. `Text.Layout` exposes those measurements, including baseline positions, run direction and truncation. A draw call can replay the entire layout or select a line, run or run slice. A drawing batch shares one shaped paragraph over those calls, preserving its original wrapping, kerning and bidirectional ordering.

Run slices use Flutter's grapheme metrics and clip the original paragraph to their measured intervals. Individual glyph outlines and ligature components are unavailable through Flutter's paragraph API. Ink that crosses an individual slice boundary can be clipped. Draw the whole layout when preserving every overhang matters. Flutter uses its own raster positioning precision, so `disablesSubpixelQuantization` reports a limitation when requested. Paragraph layout requests above 4096 UTF-16 units or without a Flutter measurement callback fall back to ordinary text and report. Redacted text uses the ordinary placeholder drawing.

References [SwiftUI TextRenderer](https://developer.apple.com/documentation/swiftui/textrenderer) · [SwiftUI Text.Layout](https://developer.apple.com/documentation/swiftui/text/layout) · [Flutter Paragraph](https://api.flutter.dev/flutter/dart-ui/Paragraph-class.html)
