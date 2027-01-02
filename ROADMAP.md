# Roadmap

The [vision](VISION.md) calls for about 90% shared code for real apps. Every unsupported API must report its limits.
The checks below distinguish device runs, simulated input and layout comparisons. A passing compilation covers only the build.

How much of the SwiftUI API is done: [docs/API-STATUS.md](docs/API-STATUS.md).

| Gate | Question | State |
|---|---|---|
| 0. Runtime | Do Swift and Flutter live in one process: threads, timers, web requests, text input, hot restart? | Android passed (incl. `local-data` 6/6, `menu-navigation` 9/9, `row-actions` 8/8); Windows release passed 28/28 (one earlier 4a run hit 285.2 ms vs 250 ms) |
| 1. Compile | Can an existing SwiftUI app share at least 90% of its source? | [Field Notes](examples/fieldnotes/README.md) shares **91.1%** of app source lines; individual unchanged view files compile |
| 2. First real screen | Do lists, sheets, navigation, menus and fields respond within a frame at 60 Hz? | Native release form sheet dropped from 12.54 to 4.45 ms; phone menus match iOS 27.3 layout/material; Android 17 120 Hz `sheet`, `sheet-no-date` and `sheet-plain` each passed 3/3 (60 Hz `i=0` budget check still open) |
| 3. Long list | Can 10,000 uneven rows jump, scroll to an anchor, swipe and reorder without blanks or drift? | Pixel 3 XL passed 9/9 checks, including 160 jumps. |
| 4. Text input | Does composition survive an app update and commit once? | Automated composition and editing checks pass. Candidate choice on installed keyboards still needs device checks. |
| 5. iOS layout | Do 30 screens match iOS within 2 pt? | 300/300 screen and viewport pairs passed against the iOS reference. |
| 6. Whole flows | Do two real apps work from start to end with at least 90% shared code? | Two apps exist ([Todo](examples/todo/README.md) 71.2%, [Field Notes](examples/fieldnotes/README.md) 91.1%); full end-to-end device QA pending |

## Gate 0 on Windows
- Done: a crash at the start, when two threads opened Windows' first wait chain session at the same time.
- Done: the hidden-window resize bug (`WM_SIZE` after `WM_SHOWWINDOW(FALSE)`) is fixed in the template, Gate 0, Todo and Field Notes runners.
- Release Gate 0 passed 28/28 on an awake visible desktop and focused visibility passed 5/5. One earlier full run failed 4a at 285.2 ms against the 250 ms limit; see [Windows timing and visibility](docs/windows-limits.md).

## Gate 1
- Use `tools/share <app> --markdown` to count app source. [Todo](examples/todo/README.md#shared-code) shares 71.2% of app source lines (written for this framework). [Field Notes](examples/fieldnotes/README.md#shared-code) shares 91.1% excluding generated files and tests (88.5% if `flutter_window.cpp` and `flutter_window.h` count as platform code).
- Close the gaps in the API that real apps use. What is missing is reported: compiler message, banner in debug builds, log in release builds.
- **Flutter widgets inside SwiftUI views,** typed on both sides and checked by the compilers ([docs/flutter-views.md](docs/flutter-views.md)).

## Android interaction and layout checks

- **Gate 2.** The [sheet profile](docs/long-lists.md#gate-3) separates a form with a date picker, a form without one and a single label. Check the first mounted frame and later motion separately. At 60 Hz the frame budget is 16.7 ms.
- **Gate 3.** The [list check](tests/gate0/app/lib/long_list.dart) samples the viewport during scroll and after each jump. Resident memory on the tested phone ranged from 296 to 306 MB at the four checkpoints. This measurement covers the test workload.
- **Gate 4.** [Input connection checks](tests/gate0/app/lib/typing.dart) send Pinyin updates while the view changes. [Editing tests](docs/text-input.md) include Chinese, Japanese and Korean composition, UTF-16 selection, secure input, hardware keys and undo.
- **Gate 5.** [Record iOS frames](tests/gate5/ios/record.sh) and run [the comparison](tests/gate5/check.sh) on Linux with Swift and Flutter. The test checks 1,434 rectangles across ten viewports, including right-to-left layout, large text, tablet, split view and folded and open sizes. It checks layout geometry. Physical hinges and pixel appearance need separate device checks.

## Logic and data
- **Logic is Swift.** Views and logic are one Swift program on iOS, Android and Windows, with nothing in between.
- **Libraries below it:** a mature C library first, because Swift calls C directly. Then C++, which Swift calls directly too; verified on Android and Windows (`tests/tools/windows_cxx_test.py` passed). Rust only where its library is clearly better, as for [web requests on Windows](docs/http.md).
- **LocalData,** our own data layer on SQLite: plain Swift values, SQL with bound values, migrations, and views that follow the data. The same code
  and file format on all systems. Adopted by both [Todo](examples/todo/README.md) (with one-time `todo.json` migration) and [Field Notes](examples/fieldnotes/README.md). Windows passed 33/33 `LocalData` tests; Gate 0 `cold=local-data` passed 6/6 on a real Android 17 phone. Encryption and sync come later. The stand-in for SwiftData gets no more features.
- **Interfaces in Dart or TypeScript** call Swift through [`bridge/`](bridge/README.md). Dart views reading live `LocalData` SQLite streams through generated bindings are now implemented and tested in [`bridge/examples/localdata/`](bridge/docs/local-data.md).

## Fast builds
A change must be on the screen quickly, on a developer's computer and in CI. We measure each step, then cache or remove the slowest one.

## Prebuilt framework
- [Archive tools](docs/prebuilt.md) support Android arm64, x86_64 and ARMv7 and Windows x64. Android builds target API 28 or later. See [Android 9 to 17](docs/android-versions.md) for permissions and service differences.
- Android x86_64 and ARMv7 consumers have linked from archives. Device execution on those processors remains open.

## After that
- **Examples.** [Todo](examples/todo/README.md) (71.2% shared, LocalData SQLite, iOS + Android + Windows demo verified) and [Field Notes](examples/fieldnotes/README.md) (91.1% shared, multi-tab trail journal with LocalData SQLite, Charts, English/Chinese). Android device QA for the latest builds and Windows verification for Field Notes remain open.
- **Command line tool.** `swf` provides `new`, `doctor`, `framework`, `build`, `run`, `check` and `share`.
- **Packages** on pub.dev: only when the interfaces are stable.

## Not planned
Other UI frameworks than Flutter on Android and Windows. A changed Swift runtime: we use the official one.
