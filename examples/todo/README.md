# Todo

Open **Home** in demo mode to see completed and upcoming tasks. Tap a title to edit it or its circle to change completion. In manual order, clear the search field and drag to reorder. Settings controls sorting, completed tasks and notification permission.

Both hosts import [TodoCore](Packages/TodoCore) and [TodoUI](Packages/TodoUI). The regular app uses [LocalData](../../docs/local-data.md) to store lists, tasks, manual positions and settings in `todo.sqlite` in Application Support. The UI shows edits immediately. One writer saves pending changes together in a transaction. If saving fails, the app shows an error and restores the last saved state. Reminders follow committed changes.

If there is no database, the app imports `todo.json` in one transaction, then renames the original to `todo.json.migrated`. It moves malformed JSON to a uniquely named backup and shows the filename. If it cannot read or preserve the file, or if the import fails, it disables saving and leaves the original in place. An existing database takes precedence over JSON.

Demo mode uses a fixed clock, sample data and in-memory storage and reminders. Restarting resets the demo.

## Install on Android

On an arm64 phone with Android 9 or newer, download `todo-example-canary-android-arm64.apk` from [canary](https://github.com/MikeChongCan/swift-flutter-host/releases/tag/canary).
Open the file and allow your browser to install apps when prompted.
From a computer, run `adb install -r todo-example-canary-android-arm64.apk`.
This is the regular app. It keeps your tasks on the phone across updates.

## iOS 18 or later

From this folder, run `cd apple && tuist generate`. In Xcode choose **Todo** and an iPhone simulator, then Run. For demo mode add `TODO_DEMO=1` as a launch argument or set the environment variable `TODO_DEMO` to `1`. The Apple project uses the system SwiftUI and UserNotifications. It needs no archive.

## Android and Windows

Use [the canary release](https://github.com/MikeChongCan/swift-flutter-host/releases/tag/canary) with the LocalData, LocalDataUI and UserNotifications modules. Download the archive for your target and its matching `SHA256SUMS`. Follow the [prebuilt instructions](../../docs/prebuilt.md) to verify the checksum. Unpack the archive so that `flutter/framework/manifest.json` exists. Keep separate unpacked copies for different targets. The archive tools supply the framework when compiling the Swift packages.

### Android arm64

Install the [Android prerequisites](../../docs/get-started-android.mdoc) including Swift 6.4.4 and Flutter 3.50.1. From this example's `flutter` folder run

```sh
framework/tools/android-swift swift app
framework/tools/android-apk app release
cp app/build/app/outputs/flutter-apk/app-release.apk todo-release.apk
cd app
flutter build apk --release --target-platform android-arm64 --dart-define=TODO_DEMO=1
cp build/app/outputs/flutter-apk/app-release.apk ../todo-demo.apk
```

The two builds use `dev.swifthost.examples.todo` and `dev.swifthost.examples.todo.demo`. They can coexist. Both use the debug signing key for local testing. The regular app saves in Application Support under Android's private files directory. Allow notifications to receive due-date reminders. The SQLite version has not yet been verified on a phone.

### Windows x64

Follow the [Windows prerequisites](../../docs/get-started-windows.md). In a Visual Studio Developer Command Prompt, from this example's `flutter` folder run

```cmd
framework\tools\windows-swift.cmd swift app todo
cd app
flutter build windows
```

Set `TODO_DEMO=1` in the environment before starting the executable for demo mode. The Windows demo built, displayed Lists and Home, and exited with code 0. Persistent SQLite storage on Windows and the prebuilt archive remain unverified pending the Wave 2 run.

## Shared code

From the repository root run `tools/share examples/todo --markdown`. The count excludes blank lines and comments. [Generated files](generated.txt) are listed separately. A hand-edited template counts in full for its platform. This example was written for the framework and provides no evidence for the 90% goal for existing apps.

| Folder | Shared | Apple only | Flutter only | Generated | Tests |
|---|---|---|---|---|---|
| Packages/TodoCore | 443 | — | — | — | — |
| Packages/TodoCore/Tests | — | — | — | — | 287 |
| Packages/TodoUI | 431 | — | — | — | — |
| apple | — | 45 | — | — | — |
| flutter | — | — | 309 | — | — |
| generated.txt files | — | — | — | 710 | — |
| Total | 874 | 45 | 309 | 710 | 287 |

Shared code: 71.2% of app source lines (excluding generated files and tests).
