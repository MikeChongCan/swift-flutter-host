# How unsupported API shows itself

One of the fixed rules in [VISION.md](../VISION.md) is **never silent**: an API that does not work must tell you, instead of doing nothing.

## 1. At compile time

APIs that the engine does not declare fail to compile. The same is true for `URLSession` features left out of `HostNet` on Windows (such as background sessions and WebSockets; see [Web requests on Windows](http.md)).

[API status](API-STATUS.md) lists what is declared in the engine and what is not.

## 2. In debug builds (visible UI and log)

When an app runs in debug mode (`kDebugMode` is true):

- **Red banner in the bottom-right corner.** `UnsupportedBanner` shows `<N> not supported`. Tap it to expand the list. Each name appears once. Reports include missing assets and symbols, unavailable platform services, unsupported modifier options such as `speechAdjustedPitch`, and custom notes from `UnsupportedNotes.shared.add(...)`.
- **Red placeholder box.** If the backend cannot draw a node, for example an image missing from the asset catalog, it draws a red outline and the missing item's name. [Representable views](uikit-bridge.md) mount supported UIKit content directly in the SwiftUI graph.

## 3. In release builds (log only)

In release builds (`kDebugMode` is false):

- Neither the red banner nor the red placeholder box is shown.
- Each new unsupported API name is logged once:
  - From Swift: `unsupported <name> at <place>` (where `<place>` is the view path when available, or `?`)
  - From Dart: `unsupported <name> on <platform>`
- Logs go to the Android system log (`logcat`) under the tag **`GATE`**, and to **`stderr`** on other platforms.
- Every occurrence (not just the first) is counted in `SessionStats.unsupported` (`sf_read_session_stats`).

## Reporting from your own code

Use a note when an app-owned bridge cannot perform an operation on the current platform. See [SDKs of other companies](other-sdks.md).

```swift
import SwiftUI

UnsupportedNotes.shared.add("Print preview requires a printer service")
```

The Flutter backend collects `UnsupportedNotes.shared` on the next batch, shows each name once in the debug banner, and logs it once in release builds.

## Modifiers that report without changing the view

[API status](API-STATUS.md) lists the current results. A requested exception to system color inversion reports because Android applies inversion to the whole display. Flutter semantics cannot set a screen reader’s pitch, force punctuation or control the announcement queue. The engine reports these requests through `speechAdjustedPitch`, `speechAlwaysIncludesPunctuation` and `speechAnnouncementsQueued`.

## Drawing limits

Flutter applies scene transforms to text fields and scroll indicators. Flutter paints those widgets separately, so their pixels cannot be included in a scene shadow, blur, mask, blend or compositing group. The backend reports the affected widget and modifier. Shapes used as clip paths also clip embedded widgets.

The default drawing group uses the same isolated layer as a compositing group. The opaque optimization and linear color modes report missing support. `plusDarker` uses the scene or Canvas backdrop when the renderer owns those pixels. Embedded Flutter layers and some nested effects can prevent this. Canvas reports asynchronous rendering and linear color modes. See the drawing effects guide for the shader asset format and renderer limits. [Drawing effects](drawing-effects.md)

Symbol palettes and variable values depend on which independently drawable layers are available. [System symbol rendering](symbol-rendering.md)
