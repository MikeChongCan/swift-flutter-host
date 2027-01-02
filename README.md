# swift-flutter-host

[![CI](https://github.com/MikeChongCan/swift-flutter-host/actions/workflows/ci.yml/badge.svg)](https://github.com/MikeChongCan/swift-flutter-host/actions/workflows/ci.yml)

The goal: one SwiftUI code base for Apple platforms, Android and Windows. On Apple platforms your views use Apple's SwiftUI. On Android and
Windows the same Swift view code runs on an open SwiftUI engine, and **Flutter draws it**.

## Get started

Copy this prompt into an AI coding agent (Claude Code, Codex, or another) on a clean Linux x64 computer or a Mac with an Apple chip:

```text
Build a small Android arm64 release APK from one SwiftUI view using swift-flutter-host's
prebuilt `canary` archive (for Linux x64 or a Mac with an Apple chip).

Follow the full guide at:
https://github.com/MikeChongCan/swift-flutter-host/blob/main/docs/for-ai-agents.md

1. Check what is already installed first. Required exact versions: Swift 6.4.4 from swift.org
   (not Xcode's Swift on a Mac), Swift Android SDK 6.4.4, Android NDK 30.0.16248370,
   Flutter 3.50.1, and Java 17. Ask me before installing system packages or anything
   system-wide, and before accepting Google's Android SDK licence terms or letting Gradle
   download Android build tools.
2. Download `swift-flutter-host-canary-android-arm64-swift6.4.4.tar.gz` and `SHA256SUMS` from
   the `canary` release of `MikeChongCan/swift-flutter-host` and verify `SHA256SUMS`. If the
   checksum fails, `canary` was replaced during the download: download both files again.
3. Use `tests/prebuilt` in the repository as the model of a small app (CI builds that layout).
   Do not compile the framework from source.
4. Create a new small app from one SwiftUI view (`import SwiftUI`), build the Swift library
   with `framework/tools/android-swift`, and build the release APK with
   `framework/tools/android-apk`.
5. Never hide or stub an unsupported API silently: report every unsupported API you hit.
6. Report honestly what you checked (Swift build, `android-check`, APK contents). Never claim
   the app ran on a phone unless you actually ran it on one and saw the output.
```

To start an app of your own, with one screen for iOS, Android and Windows, use the command line tool:

```sh
git clone https://github.com/MikeChongCan/swift-flutter-host && cd swift-flutter-host
swift build --package-path cli -c release
export PATH="$(swift build --package-path cli -c release --show-bin-path):$PATH"
swf new Trails --directory ../Trails
```

It creates a project where both hosts use the same Swift packages, checks your tools, downloads the prebuilt framework, builds and runs:
[docs/cli.md](docs/cli.md).

Without an agent: follow [Get started on Android](docs/get-started-android.mdoc) or [Get started on Windows](docs/get-started-windows.md).

Already using Compose? [Open a SwiftUI activity and get a result back](docs/add-to-existing-android-app.md).
Porting an app? Read [An existing iOS app](docs/existing-ios-app.md), [System services](docs/system-services.md), and
[Pictures and symbols](docs/images-and-symbols.md). All pages: <https://mikechongcan.github.io/swift-flutter-host/>.

> **Early experiment, not ready for apps.** The test app proves the runtime foundation: Swift and Flutter in one process, threads, text input,
> timers, web requests, hot restart. On Android its checks pass on a real phone; on Windows release Gate 0 passed 28/28 on an awake visible desktop with one earlier intermittent 4a delay ([ROADMAP.md](ROADMAP.md), [docs/windows-limits.md](docs/windows-limits.md)). Unchanged SwiftUI view files of real apps compile now. The generated
> [API status](docs/API-STATUS.md) tracks declarations, Flutter sample reports and known gaps. Check the appearance and behavior of
> your app on its target platforms. Two examples share Swift packages across iOS, Android and Windows: [Todo](examples/todo/README.md) (71.2% shared) and [Field Notes](examples/fieldnotes/README.md) (91.1% shared). Interfaces change without notice, and nothing is on pub.dev.

<img src="https://github.com/MikeChongCan/swift-flutter-host/releases/download/media/compare-todo.webp" width="720" alt="The to-do example on an iPhone and on an Android phone, side by side: open a list, complete a task, edit another, swipe a row">

The [to-do example](examples/todo/README.md), the same steps at the same time (captured before the iOS 27 phone menu refresh). Left: iPhone 18 Pro simulator, Apple's SwiftUI. Right: Pixel 3 XL,
release build, the same Swift view files drawn by Flutter. [Video](https://github.com/MikeChongCan/swift-flutter-host/releases/download/media/compare-todo.mp4).
Try it: [install the APK](examples/todo/README.md#install-on-android).

| Light | Dark |
|---|---|
| <img src="https://github.com/MikeChongCan/swift-flutter-host/releases/download/media/compare-light.webp" alt="List and editor in light mode, iOS next to Android"> | <img src="https://github.com/MikeChongCan/swift-flutter-host/releases/download/media/compare-dark.webp" alt="List and editor in dark mode, iOS next to Android"> |

## How it works

```
your views (import SwiftUI) -> SwiftUI engine in Swift: state, layout -> C interface -> Flutter: pixels, text, input
```

Swift's main-actor code runs on the main thread of the system, inside direct calls from Dart. One exception: on Windows, timers of
Foundation's run loop fire from the message loop of that same thread. The aims and fixed rules are in
[VISION.md](VISION.md), the next steps in [ROADMAP.md](ROADMAP.md).

| Path | Content |
|---|---|
| [`bridge/`](bridge/README.md) | Call Swift from a Dart or TypeScript interface. A SwiftUI app [already runs its logic in Swift](docs/logic-in-swift.md). |
| `engine/` | SwiftUI engine, a fork of [v57/SwiftUI](https://github.com/v57/SwiftUI) |
| `Sources/` | Flutter backend and C interface |
| `flutter/` | Dart package `swift_host` |
| `addons/` | An example of a module for the SDK of another company: [PostHog](addons/PostHog/README.md). Your app [brings its own](docs/other-sdks.md) |
| `hostnet/` | `URLSession` for Windows, on Rust ([why](docs/http.md)) |
| [`data/`](docs/local-data.md) | LocalData: a local database on SQLite, the same Swift code on iOS, Android and Windows |
| `cli/` | The [command line tool](docs/cli.md): new project, check of the tools, build, run |
| `examples/` | [Todo](examples/todo/README.md) (71.2% shared) and [Field Notes](examples/fieldnotes/README.md) (91.1% shared): shared Swift packages for views and SQLite logic across Apple, Android and Windows |
| `docs/` | Documentation pages, published at <https://mikechongcan.github.io/swift-flutter-host/> by `website/` |
| `tests/` | Unit tests and the self-checking test apps |

How much of the SwiftUI API is there, and what does Flutter draw already? [docs/API-STATUS.md](docs/API-STATUS.md), measured against iOS 27.

More docs: [how unsupported API shows itself](docs/unsupported-api.md), [known limits on Windows](docs/windows-limits.md),
[web requests](docs/http.md), [troubleshooting](docs/troubleshooting.md).

## Use it without compiling it

[Releases](https://github.com/MikeChongCan/swift-flutter-host/releases) have ready binaries for Android arm64 and Windows x64: `canary` from
`main`, and stable versions. They need exactly Swift 6.4.4. How: [docs/prebuilt.md](docs/prebuilt.md).
You can also [install the Todo APK](examples/todo/README.md#install-on-android) on an arm64 phone with Android 9 or newer.

## Build

Needs Swift 6.4.4 and Flutter 3.50.1; for Android also Swift's Android SDK and the NDK in `cli/versions.env`; for Windows also Rust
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

Pictures and symbols: see [docs/images-and-symbols.md](docs/images-and-symbols.md).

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
