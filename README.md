# swift-flutter-host

[![CI](https://github.com/MikeChongCan/swift-flutter-host/actions/workflows/ci.yml/badge.svg)](https://github.com/MikeChongCan/swift-flutter-host/actions/workflows/ci.yml)

The goal: one SwiftUI code base for Apple platforms, Android and Windows. On Apple platforms your views use Apple's SwiftUI. On Android and
Windows the same Swift view code runs on an open SwiftUI engine, and **Flutter draws it**.

> **Early experiment, not ready for apps.** So far a test app proves the foundation: Swift and Flutter in one process, threads, text input,
> timers, web requests, hot restart. On Android its checks pass on a real phone (Pixel 3 XL). On Windows it runs, but not all checks pass yet.
> That one unchanged view file compiles on all systems is not shown yet: the test app imports the engine directly. Interfaces change without
> notice, and nothing is on pub.dev.

<img src="https://github.com/MikeChongCan/swift-flutter-host/releases/download/media/demo-android.webp" width="280" alt="The test app on a phone: 100 texts change, then text is typed into fields">

The test app on a Pixel 3 XL, release build. First 100 SwiftUI texts, one changes in each frame. Then the checks of the text fields, with
Chinese input and a limit of 5 characters; this part plays at half speed. [Video (H.265)](https://github.com/MikeChongCan/swift-flutter-host/releases/download/media/demo-android.mp4)

## How it works

```
your views (import SwiftUI) -> SwiftUI engine in Swift: state, layout -> C interface -> Flutter: pixels, text, input
```

Swift's main-actor code runs on the main thread of the system, inside direct calls from Dart. One exception: on Windows, timers of
Foundation's run loop fire from the message loop of that same thread. The aims and fixed rules are in
[VISION.md](VISION.md), the next steps in [ROADMAP.md](ROADMAP.md).

| Path | Content |
|---|---|
| `engine/` | SwiftUI engine, a fork of [v57/SwiftUI](https://github.com/v57/SwiftUI) |
| `Sources/` | Flutter backend and C interface |
| `flutter/` | Dart package `swift_host` |
| `addons/` | An example of a module for the SDK of another company: [PostHog](addons/PostHog/README.md). Your app [brings its own](docs/other-sdks.md) |
| `hostnet/` | `URLSession` for Windows, on Rust ([why](docs/http.md)) |
| `tests/` | Unit tests and the self-checking test apps |

How much of the SwiftUI API is there, and what does Flutter draw already? [docs/API-STATUS.md](docs/API-STATUS.md), measured against iOS 27.

Known limits: [Windows](docs/windows-limits.md), [web requests](docs/http.md).

## Use it without compiling it

[Releases](https://github.com/MikeChongCan/swift-flutter-host/releases) have ready binaries for Android arm64 and Windows x64: `canary` from
`main`, and stable versions. They need exactly Swift 6.4.4. How: [docs/prebuilt.md](docs/prebuilt.md).

## Build

Needs Swift 6.4.4 and Flutter 3.50.1; for Android also Swift's Android SDK and the NDK in `tools/android-ndk-version`; for Windows also Rust
1.99.1. The [CI workflow](.github/workflows/ci.yml) shows a complete setup for each system.

```sh
swift test --package-path engine   # on a Mac
swift test                         # on a Mac
swift test --package-path addons/PostHog
(cd flutter && flutter test)

# Test app for Android arm64, on Linux
tools/android-swift tests/gate0/swift tests/gate0/app
tools/android-apk tests/gate0/app release

# Test app for Windows
tools\gate0-windows.cmd release
```

Pictures: `tools/image-assets <folder with .xcassets> app/assets/swift_images` copies them out of the asset catalogs. Name that folder under
`assets:` in the app's `pubspec.yaml` and attach with `images: await ImageCatalog.load()`. Symbols need nothing: `Image(systemName:)` shows
the nearest glyph of Google's Material Symbols, because SF Symbols may only be used on Apple's systems. A name without a picture is reported.

CI builds the test app for Android and Windows but does not run it: its checks need a real phone and a visible desktop.

## Credits

- **[v57/SwiftUI](https://github.com/v57/SwiftUI)** by Dmitry Kozlov (MIT): the SwiftUI engine that this project stands on. State, view graph
  and layout are that work; `engine/` is our fork of it, with fixes and the parts that Flutter needs.
- **[OpenCombine](https://github.com/OpenCombine/OpenCombine)** (MIT): Combine on Android and Windows, included in the engine.
- **[Flutter](https://flutter.dev)**, **[Swift](https://www.swift.org)** with its Android and Windows toolchains, and
  **[reqwest](https://github.com/seanmonstar/reqwest)** with the Rust crates below it.

## Licence

MIT, see [LICENSE](LICENSE). Code from others and its licences: [PROVENANCE.md](PROVENANCE.md). This project is not connected with Apple or
Google.
