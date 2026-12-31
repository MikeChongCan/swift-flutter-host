# Pictures and symbols

## Asset catalog pictures (`Image("name")`)

For a prebuilt archive, run this from the folder containing `framework/` and `app/`.
Here `Art/` contains one or more `.xcassets` directories. From a source checkout
the same tool is `tools/image-assets`.

```sh
framework/tools/image-assets Art app/assets/swift_images
```

The tool writes the image files and an `index.json` with each picture's size in points, scale files, and template intent.

1. List the output folder in the Flutter app's `pubspec.yaml`:

   ```yaml
   flutter:
     assets:
       - assets/swift_images/
   ```

2. Use `Future<void> main() async` and load the catalog before attaching Swift. Swift needs image sizes before its first layout.

   ```dart
   final images = await ImageCatalog.load();
   final host = SwiftHost.attach(native, images: images);
   ```

   Dart loads the actual image files on demand when a view displays them, picking the smallest scale file that is at least the screen's pixel ratio (or the largest available).

### Formats and limits of `tools/image-assets`

- Needs **Python 3**.
- **PNG** and **JPEG** are copied as-is. EXIF orientation tags that swap width and height are handled.
- **SVG** is rendered to PNG at 1x, 2x, 3x, and 4x using `rsvg-convert` (`librsvg2-bin` on Debian/Ubuntu, `librsvg` in Homebrew). Without `rsvg-convert`, SVG files are skipped.
- Anything left out is printed to `stderr`, and the tool exits with code `2`:
  - Other file formats (such as PDF) that Flutter cannot show
  - Variants with special attributes (dark appearance, gamut, locale, or similar); only default-appearance `universal`, `iphone`, and `ipad` entries are used
  - `resizing` slices (`capInsets`) are ignored
  - Duplicate image names across catalogs (the second one is ignored)

### Runtime behavior for asset images

- `Image("name")`, `.resizable()`, and `.aspectRatio(...)` work without a report.
- Bitmap pictures support `resizable(capInsets:resizingMode:)`. Insets are in points. The corners stay fixed, the edges and center stretch or repeat, and the last tile is cropped. If the frame is too small, opposing caps shrink proportionally. Symbols still report `resizable capInsets or tile`.
- A picture marked with template rendering intent in the asset catalog without a tint is reported (`Image: template intent of the asset catalog`).
- An image name not in the loaded catalog is reported (`image <name>`).
- A redacted image view draws a placeholder at 20% of the foreground opacity. The image content stays out of the drawing commands.
- [ImagePaint](image-paint.md) repeats a bitmap or a cropped region inside shapes, text and Canvas paths.

## System symbols (`Image(systemName:)`)

SF Symbols may only be used on Apple platforms. On Android and Windows, `Image(systemName:)` draws the nearest glyph from Google's **Material Symbols Outlined** font (Apache 2.0), bundled inside the `swift_host` Dart package (`flutter/fonts/MaterialSymbolsOutlined.ttf`). No extra setup is needed in your app.

- The engine’s [lookup table](../engine/Sources/SwiftUISymbols/SymbolNames.swift) maps symbol names to Material Symbols ligatures. [System symbol rendering](symbol-rendering.md) covers foreground styles, layered symbols, variable values and transitions.
- `.fill` variants use the font's `FILL` axis (`1`), and font weights map to the `wght` axis (clamped to `100`–`700`).
- **Fallback:** if the full symbol name is not in the table, trailing dot-separated parts are dropped until a shorter name matches (for example, `person.crop.circle.badge.plus` falls back to `person.crop.circle`). When a fallback is used, the backend reports `image <name>, a simpler one is shown`.
- If no shorter name matches either, the backend reports `image <name>` (and draws a red placeholder box in debug builds).

### Screen reader names

A button with text or an explicit label uses those words. System symbols in the same label do not add their default descriptions. A name that the app supplies on an image still contributes to the combined label. This also applies to `accessibilityElement(children: .combine)`.

A standalone system symbol or an icon-only button has a fallback name. The [common symbol descriptions](../Sources/FlutterBackend/SymbolLabels.swift) follow the view’s language for English, French, German, Spanish, Japanese and Chinese. Other languages use English. Symbols outside that set use the words in the identifier, omitting the fill variant. Use `accessibilityLabel` to describe a specific action or `accessibilityHidden(true)` for decoration.

## `UIImage` and `Image(uiImage:)`

- `UIImage(data:)` reads PNG, JPEG, GIF, and WebP sizes. `UIImage(data:scale:)` divides the pixel dimensions by the scale. HEIC returns `nil` and reports `UIImage(data:) with HEIC`.
- `UIImage(systemName:)` turns into `Image(systemName:)`.
- `Image(uiImage:)` sends the file to Flutter once while views share the same picture. Flutter decodes the first frame, reports `image data` on failure and releases its pixels when the last view goes away. Inline pictures in `Text` still report `image data`.
- `PhotosPickerItem.loadTransferable(type: Image.self)` imports PNG and JPEG. For other supported files, load `Data.self` and pass the result to `UIImage(data:)`.
- `UIImage.jpegData`, `UIImage.cgImage`, `UIImage.draw`, and `UIGraphicsImageRenderer` are not implemented and report themselves when called.
