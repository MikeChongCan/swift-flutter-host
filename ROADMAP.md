# Roadmap

The goal is in [VISION.md](VISION.md): about 90% shared code for real apps, and never a silent failure. The work goes in gates. Each gate has
checks that a program decides, on a real phone (Pixel 3 XL) and a Windows PC. A gate that fails gets one remedy and one more run; then we
stop and decide again. There are no dates.

How much of the SwiftUI API is done: [docs/API-STATUS.md](docs/API-STATUS.md).

| Gate | Question | State |
|---|---|---|
| 0. Runtime | Do Swift and Flutter live in one process: threads, timers, web requests, text input, hot restart? | Android passed, Windows not yet |
| 1. Compile | Do real SwiftUI apps compile unchanged, at least 90% of the lines? | next |
| 2. First real screen | List, sheet, navigation, menu, text field: drawn and touched correctly, 60 frames a second? | the to-do example works on a phone with Android; frame rate and existing apps are open |
| 3. Long list | 10,000 uneven rows, jumps, `scrollTo`, swipe, reorder: no blank frame, no drift? | planned |
| 4. Text input | Pinyin while the app changes state: nothing lost, doubled or ended early? | planned |
| 5. iOS layout | Do 30 screens match Apple's layout within 2 pt? | planned |
| 6. Whole flows | Do two real apps work from start to end, with at least 90% shared code? | planned |

## Now: gate 0 on Windows
- Done: a crash at the start, when two threads opened Windows' first wait chain session at the same time.
- Open: in some release runs an animation got fewer than 60 frames a second, results came late, or the window had no focus. The cause is not known.
- Known limit: timers can be late on a busy PC ([docs/windows-limits.md](docs/windows-limits.md)).

## Gate 1
- Close the gaps in the API that real apps use. What is missing is reported: compiler message, banner in debug builds, log in release builds.
- **Flutter widgets inside SwiftUI views,** typed on both sides and checked by the compilers ([docs/flutter-views.md](docs/flutter-views.md)).

## Logic and data
- **Logic is Swift.** Views and logic are one Swift program on iOS, Android and Windows, with nothing in between.
- **Libraries below it:** a mature C library first, because Swift calls C directly. Then C++, which Swift calls directly too; a small test of it
  passed on the phone, Windows is not tested. Rust only where its library is clearly better, as for [web requests on Windows](docs/http.md).
- **LocalData,** our own data layer on SQLite: plain Swift values, SQL with bound values, migrations, and views that follow the data. The same code
  and file format on all systems. The [first version](docs/local-data.md) is there. Next: run it on a phone, and use it in the to-do example. Encryption and sync come later. The stand-in for SwiftData gets no more features.
- **Interfaces in Dart or TypeScript** call Swift through [`bridge/`](bridge/README.md). Dart views that read LocalData come after its first version.

## Fast builds
A change must be on the screen quickly, on a developer's computer and in CI. We measure each step, then cache or remove the slowest one.

## Prebuilt framework
- Archives in GitHub Releases, so that an app compiles only its own files ([docs/prebuilt.md](docs/prebuilt.md)): Android arm64 and Windows x64.
- Open: Android on other processors, and a check of an app with the archive on a real phone.

## After that
- **Examples.** The [to-do list](examples/todo/README.md) is there: a Tuist project for iOS and a Flutter host that use the same Swift packages,
  with the measured share of common code. It runs on Android. On Windows it has not been built yet.
- **Command line tool,** in the style of `rails` and `artisan`: `new`, `init`, `doctor`, `run`, `generate`, `check`, `share`. Its template is the
  to-do example, once that runs on all three systems.
- **Packages** on pub.dev: only when the interfaces are stable.

## Not planned
Other UI frameworks than Flutter on Android and Windows. A changed Swift runtime: we use the official one.
