# Canvas color matrices

`GraphicsContext.Filter.colorMatrix(_:)` transforms straight RGBA components for subsequent draws. Each output channel gets four multipliers and an offset. `ColorMatrix()` is the identity and the fifth-column offsets use normalized channel values. Filters respect the context's clip, draw order, opacity, and blend mode. [Apple's matrix formula](https://developer.apple.com/documentation/swiftui/graphicscontext/filter/colormatrix(_:))

Pass `.linearColor` to `addFilter` to convert sRGB into linear RGB before applying the matrix, then convert back. `colorMatrix(_:isPremultiplied:)` with `true` operates on alpha-weighted components through an Impeller fragment filter. Its SDR output is clamped to valid premultiplied values. Other Flutter backends report that this overload requires Impeller and draw the original source. [Apple's premultiplied overload](https://developer.apple.com/documentation/swiftui/graphicscontext/filter/colormatrix(_:ispremultiplied:))

## Dynamic range

`allowedDynamicRange` requires control over how image highlights above SDR white reach the display. The Android and Windows hosts decode catalog assets with `ExactAssetImage` and encoded data with `decodeImageFromList`, then use the Flutter view's canvas. Flutter exposes gamut metadata and float readback. A working dynamic-range policy also needs per-image highlight headroom and output tone mapping at presentation, which this pipeline lacks. The API remains unsupported. [Host image decoding](../flutter/lib/src/image.dart) · [Host presentation](../flutter/lib/src/view.dart) · [Apple's dynamic range description](https://developer.apple.com/documentation/swiftui/image/dynamicrange) · [Flutter image color space](https://api.flutter.dev/flutter/dart-ui/Image/colorSpace.html)
