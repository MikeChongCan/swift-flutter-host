# Todo

Open **Home** in demo mode to see completed and upcoming tasks. Tap a title to edit it or its circle to change completion. In manual order, clear the search field and drag to reorder. Settings controls sorting, completed tasks and notification permission.

Both hosts import [TodoCore](Packages/TodoCore) and [TodoUI](Packages/TodoUI). The store writes each change atomically to `todo.json`. If reading fails, the app shows the backup filename. If it cannot preserve the original, it disables saving. Demo mode uses a fixed clock, sample data and in-memory storage and reminders. Restarting resets the demo.

## Install on Android

On an arm64 phone with Android 9 or newer, download `todo-example-canary-android-arm64.apk` from [canary](https://github.com/MikeChongCan/swift-flutter-host/releases/tag/canary).
Open the file and allow your browser to install apps when prompted.
From a computer, run `adb install -r todo-example-canary-android-arm64.apk`.
This is the regular app. It keeps your tasks on the phone across updates.

## iOS 18 or later

From this folder, run `cd apple && tuist generate`. In Xcode choose **Todo** and an iPhone simulator, then Run. For demo mode add `TODO_DEMO=1` as a launch argument or set the environment variable `TODO_DEMO` to `1`. The Apple project uses the system SwiftUI and UserNotifications. It needs no archive.

## Android and Windows

Use [the canary release](https://github.com/MikeChongCan/swift-flutter-host/releases/tag/canary) with the UserNotifications module. Download the archive for your target and its matching `SHA256SUMS`. Follow the [prebuilt instructions](../../docs/prebuilt.md) to verify the checksum. Unpack the archive so that `flutter/framework/manifest.json` exists. Keep separate unpacked copies for different targets. The archive tools supply the framework when compiling the Swift packages.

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

The two builds use `dev.swifthost.examples.todo` and `dev.swifthost.examples.todo.demo`. They can coexist. Both use the debug signing key for local testing. The regular app saves in Application Support under Android's private files directory. Allow notifications to receive due-date reminders.

### Windows x64

Follow the [Windows prerequisites](../../docs/get-started-windows.md). In a Visual Studio Developer Command Prompt, from this example's `flutter` folder run

```cmd
framework\tools\windows-swift.cmd swift app todo
cd app
flutter build windows
```

Set `TODO_DEMO=1` in the environment before starting the executable for demo mode. Windows compilation and execution have not been verified for this example.

## Shared code

From the repository root run `tools/share examples/todo --markdown`. The count excludes blank lines and comments. [Generated files](generated.txt) are listed separately. A hand-edited template counts in full for its platform. This example was written for the framework and provides no evidence for the 90% goal for existing apps.

| Folder | Shared | Apple only | Flutter only | Generated | Tests |
|---|---|---|---|---|---|
| Packages/TodoCore | 300 | — | — | — | — |
| Packages/TodoCore/Tests | — | — | — | — | 160 |
| Packages/TodoUI | 404 | — | — | — | — |
| apple | — | 42 | — | — | — |
| flutter | — | — | 300 | — | — |
| generated.txt files | — | — | — | 670 | — |
| Total | 704 | 42 | 300 | 670 | 160 |

Shared code: 67.3% of app source lines (excluding generated files and tests).
