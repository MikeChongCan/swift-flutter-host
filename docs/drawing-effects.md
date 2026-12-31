# Drawing effects in the Flutter renderer

## Inline text colors

Concatenated text can give each run a solid foreground color, including runs beside inline
symbols. The renderer shapes the whole paragraph together. Underlines and strikethroughs
inherit the run color unless given a separate color. Weight and tracking apply to the same
UTF-16 range. Redacted text omits all run records.

## Gradients and shadows

Linear, radial, angular, elliptical and mesh gradients draw into shapes and Canvas paths. Canvas linear and radial gradients can repeat or mirror outside their endpoints. `linearColor` converts the interpolated light back to sRGB before sending stops to Flutter. Empty gradients are transparent. A uniform text foreground can use the same paints through the glyph alpha. Individually styled runs, animated numbers and independently colored decorations continue to report when combined with these text paints.

`MeshGradient` takes a grid of colored points or explicit Bézier controls. Each cell is a tessellated Coons patch. When `smoothsColors` is set, its color interpolation uses cubic tangents from neighboring vertices. Interpolation is premultiplied and takes place in device sRGB or perceptual OKLab. The background fills the area outside the mesh without bleeding into translucent cells. The renderer quantizes the resulting vertex colors to 8-bit sRGB. Exact Apple tessellation and color interpolation at the edges of distorted patches has not been measured.

Shapes support drop and inner shadows. Canvas shadow filters also support `shadowOnly`, `shadowAbove`, inverted alpha and separate compositing. An inverted `shadowAbove` using `sourceAtop` creates an inner shadow. `plusDarker` as a shadow filter's internal blend mode reports a limitation. Canvas still reports asynchronous and opaque rendering options, linear color modes, blur dithering and unsupported image shading.

## Sheet backdrops

An opaque host can cache a reduced image of the page behind a sheet. The cache draws the page and its blur in the same coordinate space, so the blur keeps the same radius as a live backdrop on Impeller. Text fields, live textures and other independently painted content still use a live backdrop.

## Offscreen layers and masks

SwiftUI frames can be smaller than their contents. For opacity, blend groups, blur, shadows and masks the renderer follows the painted paths, glyphs and Canvas commands through transforms and clips. It includes filter halos, rounds out for pixel coverage and clips the render pass before saving the layer. The active clip supplies the limit when the output has no finite bound, such as a projection through infinity or a filter that makes transparent pixels visible.

A single opaque fill can clip the drawing directly. A color masked by a circle draws the circle in that color. Overlapping fills share a bounded group when the antialiased edge or opacity must apply once. With a translucent mask, the destination-in operation covers the whole visible intersection so it also clears gaps between the mask's fills.

A plain mask made from an opaque strip and a fading edge can use a smaller source layer. The renderer draws the masked content into its own layer before clearing pixels outside the visible fills. This preserves filtered and antialiased pixels cast in from beyond the mask. Destination-in then applies only along the remaining edge with one physical pixel of overlap. Masks with groups, transforms, shadows or paths extending outside the fill frame keep the general compositing path.

A masked scroll view keeps its Flutter gesture surface mounted. The scene paints the thumb inside its mask. The renderer splits the picture for the Flutter refresh indicator only while the user pulls it into view.

The optional `SceneProfile.maskPixels` counts the recorded source area inside mask frames in physical pixels. This describes drawing coverage. Actual graphics memory depends on sampling, depth buffers, resolves and how the renderer reuses render targets.

## `plusDarker`

The Flutter runtime shader blends each overlapping color channel with `max(0, source + destination - 1)`. It preserves source and destination contributions outside the overlap and applies source-over alpha. This works inside Canvas drawing layers and when an ordinary Swift scene owns its backdrop. A separate Flutter widget, live glass or an isolated effect between the scene and a `plusDarker` view can prevent backdrop access. Such scenes report and use normal compositing for that blend. A capture is limited to 4096 pixels per axis. Each blend operation rasterizes a source and a destination, so this mode has a higher render cost than a native Flutter blend mode.

## Shader assets

Keep the Metal implementation in the Apple build. For the Flutter build, port the function to a Flutter GLSL fragment program and declare its `.frag` file in the Flutter app's `pubspec.yaml` under `flutter.shaders`. The Flutter tool compiles that asset before deployment. `ShaderLibrary.example(...)` looks up `shaders/example.frag` by default. Use `ShaderLibrary.flutter(assets:)` on the Flutter build to map function names to other asset keys. The function name and bindings can stay the same in shared Swift code.

```swift
let tint = ShaderLibrary.example(.boundingRect, .color(.orange))
Circle().fill(tint)
```

The fragment API uses `FlutterFragCoord()` for the local position and outputs premultiplied RGBA. Declare scalar and vector uniforms in Swift argument order. `.boundingRect` binds a `vec4` with logical `x`, `y`, width and height. A `Color` argument binds a premultiplied sRGB `vec4`. `GraphicsContext.Shading.shader(_:bounds:)` uses the given bounds for this argument.

```glsl
#include <flutter/runtime_effect.glsl>

uniform vec4 uBounds;
uniform vec4 uTint;
out vec4 fragColor;

void main() {
  float fraction = clamp((FlutterFragCoord().x - uBounds.x) / uBounds.z, 0.0, 1.0);
  fragColor = uTint * fraction;
}
```

For `colorEffect`, `distortionEffect`, `layerEffect`, and their Canvas filter equivalents, write the sampling and color operations in the fragment program. The first float uniform is a `vec2` that Flutter sets to the input texture size in pixels. The first `sampler2D` is the input texture. The Swift arguments follow the reserved size uniform. `maxSampleOffset` adds transparent padding in the effect's local coordinates. The shader must account for that padding when selecting samples. On Impeller OpenGL ES, flip the input texture's y-coordinate using `IMPELLER_TARGET_OPENGLES`. Layer filters also work in a view's `visualEffect` chain. For `scrollTransition`, shader effects report a limitation.

Flutter fragment paints work where Flutter supports runtime fragment programs. Layer filters require Impeller. Missing shader assets and unavailable filter support are reported in the debug banner and release log. Layer filters fall back to their source. Metal library bytes and URLs, additional image samplers, arrays, raw uniform data and automatic color dithering are reported when used. A color-producing shader can implement its own dithering in GLSL.

References [SwiftUI MeshGradient](https://developer.apple.com/documentation/swiftui/meshgradient) · [SwiftUI Shader](https://developer.apple.com/documentation/swiftui/shader) · [Flutter fragment shaders](https://docs.flutter.dev/ui/design/graphics/fragment-shaders) · [Flutter ImageFilter.shader](https://api.flutter.dev/flutter/dart-ui/ImageFilter/ImageFilter.shader.html)
