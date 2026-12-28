# Rules for work in this repository

Read `VISION.md` first. Its three rules are fixed.

- **No fakes.** Do not stub a feature and call it done. If something is impossible, prove it with a minimal case.
- **Never silent.** An API that is not supported, or only partly, must say so: compiler message, debug banner, release log.
- **Own bridges.** Where Swift lacks something on a platform (a time zone, `URLSession`), close the gap with our own bridge in Java or Kotlin, C++ or Rust.
- **No SDKs of other companies.** Do not plan, build or count stand-ins for them (analytics, crash reports, ads, payments and the like). The app that needs one writes that part natively for each platform: `docs/other-sdks.md`. `addons/PostHog` is the only exception and gets no more features.
- **Real numbers.** A check that did not run is "not run", never PASS.
- **Threads.** Swift main-actor code runs only on the OS main thread, inside a direct call from Dart. One exception: on Windows, timers of Foundation's run loop fire from the message loop of that thread, without a layout. If Dart's UI thread is another thread, refuse to start.
- **The engine is our fork** (`engine/`). Take upstream fixes one by one. Keep `PROVENANCE.md` up to date with every outside file.
- **Off limits:** no code, names, strings or screenshots of private apps; no Apple source and no text from `.swiftinterface` files.
- **Clean text:** no machine names, private paths, e-mail addresses or keys in files or commit messages.
- **Screenshots are `.webp`** and live in the GitHub release `media`, not in the repository.
- **API status.** After a change to what the engine declares or the backend draws, run `tools/api-status.sh` and commit `docs/API-STATUS.md`. Never edit it by hand.
- Small commits. Fix the cause, not the symptom. Put a regression test next to each engine fix.

| Path | Content |
|---|---|
| `bridge/` | swift-bridgegen for Dart or TypeScript interfaces. SwiftUI apps need no extra bridge. |
| `data/` | LocalData on SQLite, for apps |
| `engine/` | SwiftUI engine: state, graph, layout (fork) |
| `Sources/` | Flutter backend and C interface |
| `addons/` | PostHog, an optional package. Nothing else depends on it |
| `flutter/` | Dart package: host widget, bindings |
| `tests/` | Self-checking apps, one per gate |
| `tools/` | Build and check scripts |

Self-checking apps log with the tag `GATE`: `GATE <gate> <check> PASS|FAIL <value>`, then `GATE <gate> DONE <passed>/<total>`. No DONE line means fail.
