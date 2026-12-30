# ImagePaint

`ImagePaint(image:sourceRect:scale:)` and `.image(_:sourceRect:scale:)` repeat a bitmap region across a shape fill, stroke, Canvas path, or uniformly styled text. `sourceRect` uses normalized image coordinates. The crop's logical size is its pixel size divided by the selected asset's backing scale, then multiplied by the style's `scale`. The pattern starts at the path's bounds or the text's drawing bounds.

Catalog images use the same density variants and decoded cache as `Image`. Bitmap data supplied through the host shares one decode across every use in the scene. A cropped cell is retained while the source stays the same and repeats on the GPU.

Flutter reports missing assets, unsupported unnamed image objects, system symbols, invalid source rectangles or scales, and cropped tiles larger than 4,096 pixels per side. Those patterns draw transparently. Template images use their bitmap colors and report the unsupported template intent. Images with cap insets use the source bitmap and report that limitation. Styled text runs and native editing controls retain their existing custom-paint diagnostics.

[Apple’s ImagePaint reference](https://developer.apple.com/documentation/swiftui/imagepaint)
