# Field Notes

An offline trail journal with three tabs. **Journal** lists outings by month with search, filters, swipe actions and undo. **Insights** shows charts, totals, activities and highlights for a period. **Settings** holds appearance, units, a reminder, tags and the export. The app speaks English and Simplified Chinese.

[FieldNotesCore](Packages/FieldNotesCore) has the logic and the SQLite file. It uses [LocalData](../../docs/local-data.md). [FieldNotesUI](Packages/FieldNotesUI) has the screens. They import Apple's SwiftUI on iPhone and the engine of this repository on Android and Windows. There is no second set of screens.

Demo mode has a fixed clock, 22 entries at invented places and a database in memory. It forgets all changes when the app closes.

## What to look at

| Topic | File |
|---|---|
| Migrations that open every older file | [Schema.swift](Packages/FieldNotesCore/Sources/FieldNotesCore/Schema.swift) |
| One SQL statement for search and all filters | [JournalFilter.swift](Packages/FieldNotesCore/Sources/FieldNotesCore/JournalFilter.swift) |
| Chart series with quiet weeks and clock changes | [Statistics.swift](Packages/FieldNotesCore/Sources/FieldNotesCore/Statistics.swift) |
| Links that wait until the editor closes | [Navigator.swift](Packages/FieldNotesCore/Sources/FieldNotesCore/Navigator.swift) |
| A page that follows the database by itself | [EntryDetailView.swift](Packages/FieldNotesUI/Sources/FieldNotesUI/EntryDetailView.swift) |
| The places where a Mac and a phone differ | [Platform.swift](Packages/FieldNotesUI/Sources/FieldNotesUI/Platform.swift) |

Links open the app at an entry or in a new one. `fieldnotes://entry/<id>` needs the id of an entry in this journal. `fieldnotes://new?title=Ridge%20walk&activity=hike` can omit both values. The activities are `hike`, `run`, `ride`, `paddle`, `ski`, `camp` and `wildlife`. The app shows a message for any other link.

## iOS 18 or later

From this folder run `cd apple && tuist generate`. Choose **FieldNotes** and an iPhone simulator in Xcode, then Run. For demo mode add the launch argument `FIELDNOTES_DEMO=1`, or set the environment variable `FIELDNOTES_DEMO` to `1`.

## Android and Windows

Follow the [prebuilt instructions](../../docs/prebuilt.md) to get an archive for your target. Unpack it so that `flutter/framework/manifest.json` exists. Then run from the `flutter` folder:

```sh
framework/tools/android-swift swift app
framework/tools/android-apk app release
# Demo mode is a second app beside the first one.
framework/tools/android-apk app release --dart-define=FIELDNOTES_DEMO=1
```

On Windows, in a Visual Studio Developer Command Prompt:

```cmd
framework\tools\windows-swift.cmd swift app fieldnotes
cd app
flutter build windows
```

Set `FIELDNOTES_DEMO=1` before you start the program for demo mode. The program does not register the `fieldnotes` scheme. An installer must do that. A second click on a link starts a second window.

### Where LocalData comes from

The archive has `LocalData` and `LocalDataUI`, so the two packages do not declare them in an archive build. All other builds compile them from [`data`](../../data) in this checkout. To copy this example out of the repository, point the `../../../../data` path in both `Package.swift` files and in `apple/Project.swift` to your copy of `data`.

To build the framework from this checkout too, set `SWF_DEV_ANDROID=1` and run `tools/android-swift examples/fieldnotes/flutter/swift examples/fieldnotes/flutter/app` from the repository root.

## Tests

```sh
swift test --package-path Packages/FieldNotesCore
swift test --package-path Packages/FieldNotesUI
# Linux: mounts the screens in the engine and fails on each API that the backend reports as unsupported.
SWF_DEV_ANDROID=1 swift test --package-path flutter/swift
```

| Check | Result |
|---|---|
| FieldNotesCore tests on macOS | 65 of 65 passed |
| FieldNotesCore tests on Linux | 62 of 62 passed before the latest changes |
| FieldNotesUI tests on macOS | 8 of 8 passed |
| Screens in the engine on Linux | 9 of 9 passed before the latest changes |
| iOS Simulator, iOS 27.3 | journal, entry, editor, insights and links checked by hand, light and dark, English and Chinese |
| Android arm64 APK, from this checkout and from the `canary` archive | built |
| Android phone | not run |
| Windows build and app | not run |

## Shared code

From the repository root run `tools/share examples/fieldnotes --markdown`. The count excludes blank lines and comments.

| Folder | Shared | Apple only | Flutter only | Generated | Tests |
|---|---|---|---|---|---|
| Packages/FieldNotesCore | 1602 | — | — | — | — |
| Packages/FieldNotesCore/Tests | — | — | — | — | 939 |
| Packages/FieldNotesUI | 1918 | — | — | — | — |
| Packages/FieldNotesUI/Tests | — | — | — | — | 163 |
| apple | — | 47 | — | — | — |
| flutter | — | — | 298 | — | — |
| flutter/swift/Tests | — | — | — | — | 92 |
| generated.txt files | — | — | — | 711 | — |
| Total | 3520 | 47 | 298 | 711 | 1194 |

Shared code: 91.1% of app source lines (excluding generated files and tests).

[`generated.txt`](generated.txt) lists only files that `swf new` or `flutter create` wrote and nobody edited. Edited templates count in full for their platform: the Android manifest, the Gradle file, the `CMakeLists.txt` files, `main.cpp` and `main.dart`. The repository's own template for `flutter_window.cpp` and `flutter_window.h` differs from the one of Flutter. If you count these two files as platform code as well, the result is 88.6%.
