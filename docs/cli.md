# Create a shared Swift app

Build the CLI from the repository root. Keep the checkout and the resource bundle beside the built executable. The CLI uses this checkout’s API inventory, iOS script and line counter.

```sh
swift build --package-path cli -c release
export PATH="$(swift build --package-path cli -c release --show-bin-path):$PATH"
swf new Trails --id org.example.trails --directory Trails
cd Trails
swift test --package-path Packages/TrailsCore
```

Start the name with a letter and use ASCII letters and digits. The default directory is the name. The default ID is `com.example.` followed by the lowercase name. Preview files with `--dry-run`. Use `--force` only to replace matching files.

The starter sorts trails by length. Select a trail to see its distance and description. Edit the models and tests in `Packages/TrailsCore` and the views in `Packages/TrailsUI`.

## Build and run

Run commands from the project root. `doctor` checks the [toolchain pins](../cli/versions.env) and prints install instructions. It installs nothing.

### iOS

Install Xcode with an iOS simulator runtime and Tuist (`brew install tuist`). Run `swf doctor ios`, then `swf build ios` or `swf run ios`. The app uses Apple’s SwiftUI.

Both commands print the selected builder. If [super-build](https://github.com/MikeChongCan/super-build) is on PATH, it handles the build or run. It is optional. Otherwise `xcodebuild` writes to `apple/.build/DerivedData`, which Git ignores. For `run`, `xcrun simctl` boots an available iOS simulator if needed, installs the app and launches it. The fallback prefers a booted simulator. Use `swf run ios --device "simulator name"` or pass a UDID from `xcrun simctl list devices available`.

### Android and Windows

- On Linux x64 or Apple silicon, follow [Android setup](get-started-android.mdoc). Run `swf doctor android`, `swf framework android`, then `swf build android` for a release APK. The locally signed APK is in `flutter/app/build/app/outputs/flutter-apk/`. The default ABI is `arm64-v8a`. Use `swf framework android --abi x86_64` or `swf framework android --abi armeabi-v7a` to install the archive for another ABI. Use `swf run android [--device DEVICE_ID]` to build and launch in debug mode with Dart hot reload; add `--release` to build and launch a release APK.
- Windows x64 is **untested**. In a [Developer Command Prompt](get-started-windows.md) with the CLI on PATH, run `swf doctor windows`, `swf framework windows`, then `swf build windows` or `swf run windows`.

`swf framework` downloads [canary](prebuilt.md) by default. Use `--release v0.4.1` to pin the stable release. Add `--from DIR` to use a local archive and its `SHA256SUMS`. The CLI verifies the checksum and manifest, retries a moving canary and records the commit in `project.json`.

One target occupies `flutter/framework` at a time. Preview with `--dry-run` and replace the entire installation with `--force`. For an existing Android app, follow the [v0.4.1 upgrade steps](prebuilt.md#upgrading-android-apps-to-v041).

## Inspect the app

- `swf check` prints file and line for known missing API names and exits unsuccessfully if it finds any. `--strict` also fails on APIs reported by the backend. This source scan uses the checkout’s [API inventory](API-STATUS.md) and [Flutter sample](flutter-status.tsv). It cannot resolve types and overloads, inspect runtime values or prove that a view renders correctly.
- `swf share --markdown` runs [tools/share](../tools/share) with Python 3. Keep `generated.txt` current when editing runner files.
