# Prebuilt framework

With an archive from [GitHub Releases](https://github.com/MikeChongCan/swift-flutter-host/releases) an app does not compile the framework.
Swift compiles only your files.

| Release | Content |
|---|---|
| `v0.4.1` | The current stable release. Its files never change. |
| `canary` | The newest state of `main` that passed all checks. It is replaced again and again. |

| File | For apps on | Your computer |
|---|---|---|
| `swift-flutter-host-<version>-android-arm64-swift6.4.4.tar.gz` | Android `arm64-v8a`, from Android 9 | Linux x64, Mac with Apple chip |
| `swift-flutter-host-<version>-android-x86_64-swift6.4.4.tar.gz` | Android `x86_64`, from Android 9 | Linux x64, Mac with Apple chip |
| `swift-flutter-host-<version>-android-armv7-swift6.4.4.tar.gz` | Android `armeabi-v7a`, from Android 9 | Linux x64, Mac with Apple chip |
| `swift-flutter-host-<version>-windows-x64-swift6.4.4.zip` | Windows x64 | Windows x64 |
| `todo-example-<version>-android-arm64.apk` | [Todo](../examples/todo/README.md#install-on-android) for Android arm64, from Android 9 | Install directly on the phone |
| `SHA256SUMS` | Checksums for the archives and the APK | Any |

**The Swift version must match exactly.** Swift modules can be read only by the compiler that made them. Take Swift 6.4.4 from
[swift.org](https://www.swift.org/install); on a Mac, Xcode's own Swift does not work. With another version the tools stop with a clear error.
`manifest.json` in the archive has all versions (Swift, Flutter, NDK, Rust) and the commit.

## Upgrading Android apps to v0.4.1

**Rebuild your APK with v0.4.1.** In v0.3.0 and v0.4.0, reopening `.sheet(item:)` for the same record could show an old draft. Saving it could overwrite a newer edit. In v0.4.1 each new visit starts from the current item.

The framework is linked into your app. Update the Swift libraries, Flutter plugin and build tools together. If you are coming from v0.2.2 or earlier, also check the [old linker setting](#upgrading-android-apps-to-v030).

### Replace the framework

In a project created by `swf new`, run this from the folder containing `project.json`. The command replaces `flutter/framework`. For a different ABI, keep your `--abi` option.

```sh
swf framework android --release v0.4.1 --force
```

Without `--force`, the CLI stops with `flutter/framework exists.` For a manual project, [download and verify the archive](get-started-android.mdoc#build-a-small-app-with-the-prebuilt-archive) in an empty directory. Replace the whole `framework/` directory.

After the changes below, run `swf build android`. For a manual build, run `android-swift` before `android-apk`. If you build Swift and Gradle separately, copy `jniLibs/` and any generated `assets/swift-host-bundles/` directory together. Both are under `android/app/src/main/` in the Flutter app. The second directory contains [Swift package resources](string-catalogs.md#swift-package-resources).

| Build message | What to check |
| --- | --- |
| `lacks the Swift package resource hook`, `lacks the FoundationNetworking hook` or `lacks the UserDefaults hook` | Check `jniLibs/` for an old native library. Rebuild with the tools from the same archive. |
| `needs the symbol` followed by a name containing `accessibilityLabel`, `accessibilityHint` or `accessibilityAction` | An old object can refer to the previous return type. Rebuild the app and its dependencies in a [fresh SwiftPM scratch directory](troubleshooting.md#undefined-accessibility-symbols-after-a-framework-update). |
| `APK lacks the current Swift package assets. Run android-swift and rebuild the APK.` | Check the generated bundle directory on the Gradle machine. A missing bundle can crash the app on first use of `Bundle.module`. |

### Check the Flutter host

The paths below start in `flutter/app/` for a CLI project or `app/` for a manual build.

- In `android/app/src/main/AndroidManifest.xml`, set `android:launchMode="singleTop"` on the launcher activity. With `standard`, tapping the app icon can open a fresh screen instead of restoring the previous one. If you override `onNewIntent`, call `super.onNewIntent(intent)` so the running app receives links and shares. Neither omission produces a build error.
- In `pubspec.yaml`, set `uses-material-design: true` under `flutter`. If Flutter reports `` the primary pubspec contains `uses-material-design: false` `` or `Expected to find fonts for {MaterialIcons}, but found ().`, the selection toolbar can lose its More and Back icons.

### Check scheduled tasks

If you use [scheduled tasks](system-services.md#scheduled-work-on-android), a job can start without a window. Register each identifier at launch. A view's `onAppear` can be too late.

| Error code or log message | What to check |
| --- | --- |
| `submit` throws `BGTaskScheduler.Error` with code `.notPermitted`, or the worker logs `BGTaskScheduler has no matching launch registration` | Check that the launch handler registers the same identifier that you submit, including on a background launch. |
| `.unavailable` or `missing DEX class dev.swift_host.BackgroundTaskWorker` from `android-dex --tasks` | If `swiftHostBackgroundTransfers=false`, set `swiftHostBackgroundTasks=true` in the Flutter app's `android/gradle.properties` and rebuild. |
| `Dart worker did not attach` | Check the exported setup name. The worker looks for `app_setup` by default. For a custom name such as `myapp_setup`, set `dev.swift_host.backgroundSetup` under `<application>` as in the [manual host](for-ai-agents.md#flutter-host-app-app). |

### Check Swift code

| Compiler message | Change |
| --- | --- |
| `switch must be exhaustive` on `BGTaskScheduler.Error.Code` | Handle the new case `.immediateRunIneligible`. |
| `generic type 'OutlineGroup' specialized with too few type parameters (got 3, but expected 5)` | Let Swift infer the type or return `some View` from the helper. See [Editing a tree](existing-ios-app.md#editing-a-tree). |
| `cannot convert return expression of type 'TupleContent<AccessibilityRotorEntry<Int>, AccessibilityRotorEntry<Int>>' to return type '[String]'` | Change the return type of a custom `@AccessibilityRotorContentBuilder` helper from `[String]` to `some AccessibilityRotorContent`. The type in the error depends on your entries. |

On Android and Linux, a foreground `URLSession` download lends its temporary file to the completion handler or delegate. Read or move the file before returning. If you save only the URL, `FileManager.default.fileExists(atPath:)` will return `false` after cleanup. With [`await session.download`](http.md#android-and-linux), you own the file and remove it yourself.

## Upgrading Android apps to v0.3.0

If you copied the linker settings from Todo in v0.2.2 or earlier, remove this pair from the app's `Package.swift`. The old alias makes the `UserDefaults` wrapper call itself at launch.

```swift
"-Xlinker", "--defsym=__real_CFURLCreateWithFileSystemPathRelativeToBase=CFURLCreateWithFileSystemPathRelativeToBase",
```

The linker error ends with `The framework already wraps this function.` If `android-check` still reports `has no verified UserDefaults link`, rebuild the Swift library and check `jniLibs/` for an older copy. The separate `CFURLSession_multi_setopt_sf` setting can stay.

## Use it

Take the archive and `SHA256SUMS` from the same release. For example, the [v0.4.1 release](https://github.com/MikeChongCan/swift-flutter-host/releases/tag/v0.4.1) contains `swift-flutter-host-0.4.1-android-arm64-swift6.4.4.tar.gz`. See [the complete download and verification commands](get-started-android.mdoc#build-a-small-app-with-the-prebuilt-archive). They work with `sha256sum` or `shasum` and verify the selected file before extraction.

The first line of `SHA256SUMS` names the commit. Check it against `manifest.json` in the extracted directory. A canary can change during a download. In that case get both files again. Start with an empty directory to avoid mixing an older plugin or tools with a new native library.

1. Your `Package.swift` has a dynamic library with your code. It does **not** name the framework; the tools add it.
2. Your Flutter app takes the Dart package from the archive: `swift_host: { path: <archive>/flutter }` in `pubspec.yaml`.
3. Build. `SWIFT_SDKS` and the other variables are explained at the top of each tool.

```sh
# Android
<archive>/tools/android-swift <swift package> <flutter app>
<archive>/tools/android-apk <flutter app> release

# Windows, in a developer command prompt of Visual Studio
<archive>\tools\windows-swift.cmd <swift package> <flutter app> <name of the library>
flutter build windows
```

Check the release APK after R8 with `<archive>/tools/android-dex --transfers --tasks <release.apk>`.
A manual build includes both WorkManager bridges by default. Use `--transfers` for background transfers
and `--tasks` for scheduled tasks. Include only the flags for the bridges you enable.
For a foreground-only project such as the CLI starter, use `--foreground-only` instead.
Add `--ocr` if you enable OCR. The tool uses `apkanalyzer` and `dexdump` from the Android SDK
to check the manifest, startup classes, constructors and bridge methods. It does not launch the app.

On ARMv7, Swift checks protocol conformances directly. The faster conformance index reads 64-bit metadata and is used only on arm64 and x86_64 on Android.

The Android build tools select the ABI from the archive manifest. For a source build, set `SWF_ANDROID_ABI=x86_64` or
`SWF_ANDROID_ABI=armeabi-v7a` for both commands. Source builds default to `arm64-v8a`. Each command builds one ABI.
For a CLI project, add `--abi x86_64` or `--abi armeabi-v7a` to the [framework command](#replace-the-framework), then run `swf build android`.

For Xcode images use `framework/tools/image-assets` from the workspace parent. See [Pictures and symbols](images-and-symbols.md) for the Flutter asset list and startup code.

On Android, `android-swift` stages [Swift package resources](string-catalogs.md#swift-package-resources) and `android-apk` checks them in the finished APK. Run both commands again after changing a resource.

For a native Android host, see [Add one SwiftUI activity to a Compose app](https://mikechongcan.github.io/swift-flutter-host/add-to-existing-android-app/).
The v0.4.1 Android archive includes `tools/android-screen` and `flutter/module/`. Get the [example app](https://github.com/MikeChongCan/swift-flutter-host/tree/v0.4.1/examples/add-to-app) from the v0.4.1 source checkout.

On Windows the app's `CMakeLists.txt` must install the folder `windows/swift-libraries`. See `tests/gate0/app` for a complete app, and
[http.md](https://github.com/MikeChongCan/swift-flutter-host/blob/main/docs/http.md) for the flag that gives your files `URLSession`. If a file
imports `SwiftUI` and uses `URLSession`, the app also needs the `typealias` from that page.

The Android and Windows archives include `LocalData` and `LocalDataUI`. Import them directly in your Swift files without adding a package dependency.

On Apple platforms, views use Apple's SwiftUI. To use [LocalData](https://github.com/MikeChongCan/swift-flutter-host/blob/main/docs/local-data.md),
add the checkout's `data` directory as a local Swift package in Xcode, or use `.package(path: "../swift-flutter-host/data")` in your package manifest.
Add the `LocalData` and `LocalDataUI` products from package `data` to the targets that import them. You can also vendor a copy of `data` and the
repository's `LICENSE`. SwiftPM's Git URL dependency reads the manifest at the repository root, so it cannot select the `data` subdirectory by URL.

## Good to know
- On Windows, a module that not every app needs (`Network`, `CryptoKit`, `SwiftData`, `Charts`, …) is linked in parts: only what your code names. If
  a cast such as `value as? any SomeProtocol` fails there but not in a build from the source, link the module as a whole: add
  `-Xlinker /WHOLEARCHIVE:<archive>/lib/<module>.lib` to the command.
- On Android, use the Flutter plugin from the same archive. It registers the Keychain, media and URLSession bridges when loading the library.
  Their C objects are linked directly so the SDK's static-library visibility rules preserve the exports of a source build.
  See [Network](https://github.com/MikeChongCan/swift-flutter-host/blob/main/docs/network-android.md) for TLS and local network permissions.
  `SecureEnclave` still needs the engine's own Java backend.
- The licences of everything inside are in `LICENSE`, `licenses/` and `PROVENANCE.md`. A published app must ship these texts.

## Android release size

The default includes every language in the Swift SDK. To limit the languages of a release, install
`icupkg` (Debian or Ubuntu package `icu-devtools`, or the ICU tools from Homebrew) and set the list on the Swift build.

```sh
SWF_ANDROID_LANGUAGES=en,fr,zh <archive>/tools/android-swift <swift package> <flutter app>
<archive>/tools/android-apk <flutter app> release
```

Use lowercase ICU language codes, without regions. The list includes regional and script variants, shared Unicode data,
time zones, dictionaries and required fallback resources. The build checks dependencies and stops for unknown languages.
It does not change the SDK or Flutter. Swift Foundation can still accept a locale outside the list. Its output may
fall back to a different language. The Android log warns once per missing language under `SwiftHost`.
Leave the list unset if users can choose arbitrary locales or the app must format in any device language.
Dart localization, app translations and OCR model selection are independent.

The app library keeps its C and JNI exports. Swift implementation symbols are local.
The linker discards unused sections and folds identical code where addresses are safe to share.
Use `-Xswiftc -Osize` with a prebuilt archive to optimize just the app for size. Measure frame times before using it on a large scene.

The sample apps use Gradle's `swiftHostAbi` property for their native dependencies. The APK tool sets it to the same ABI as the Swift library.
Use the same filter in existing projects. See `defaultConfig.ndk` in Gate 0.
Append `--split-per-abi` to request an ABI-specific APK name. Flutter changes the version code and writes `app-<abi>-release.apk`.
The usual single APK keeps the original version code and name.
Keep R8 enabled for release builds. Uncompressed, aligned native libraries load directly from the APK on Android 9 and later.

## Android launch trace

Run `adb shell setprop log.tag.SwiftHostStartup DEBUG` before starting the app process.
Force-stop the app, start `adb logcat -T 1 -v monotonic -s ActivityTaskManager:I SwiftHostStartup:D`, then tap the icon.
For an activity creation mark, call `dev.swift_host.StartupTrace.activityCreated()` before `super.onCreate`.
The engine attachment, library load, Swift initialization, attach, graph creation, first update,
first batch and first Flutter display marks use Android uptime in milliseconds. Graph creation is inside attach.
The first displayed Flutter frame can precede Swift content in apps that display a placeholder.
Use system tracing for the actual touch and screen presentation times.
Restore `adb shell setprop log.tag.SwiftHostStartup INFO` and stop the process after measuring.

## How a release is made

`tools/prebuilt` makes an archive, in CI and by hand. CI then builds small apps on clean computers that have only the archive, and checks that no
part of the framework is compiled there. It also builds Todo with the Android archive.

On pushes, CI signs the APK with the examples key and checks its certificate. The CI run number is the Android version code.
Pull requests use a debug key and never publish.

CI checks the version and commit in the archives. The APK has no `manifest.json`, so CI takes it from the same run and includes its checksum in `SHA256SUMS`.
Once all checks pass, `tools/publish-release` uploads everything to one hidden draft and checks the uploaded files against the local checksums.

- A push to `main` replaces `canary` with the draft. For a moment there is no
  canary, but never one with files of two commits. An older commit never replaces a newer one.
- A pushed tag such as `v0.4.1` publishes a normal release with this version. If it exists already, the job fails and changes nothing.

On Windows SwiftPM 6.4.4 plans the build of the archive in about 5 seconds, but in about one of five runs in minutes, once in 53. The cause is in
SwiftPM. During planning only, the Windows source build in CI and `tools/prebuilt` stop Swift after three minutes
without output and restart it up to three times. A reported error, a normal exit or the start of compilation prevents a restart.

`tools/publish-release --dry-run` checks the files and prints what it would change. A new Swift version needs a new archive.
