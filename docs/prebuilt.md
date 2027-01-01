# Prebuilt framework

With an archive from [GitHub Releases](https://github.com/MikeChongCan/swift-flutter-host/releases) an app does not compile the framework.
Swift compiles only your files.

| Release | Content |
|---|---|
| `v0.3.0` | Stable. Its files never change. |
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

## Upgrading Android apps to v0.3.0

If you copied the Android linker settings from Todo in v0.2.2 or earlier,
remove this pair of arguments from the app's `Package.swift` before rebuilding.

```swift
"-Xlinker", "--defsym=__real_CFURLCreateWithFileSystemPathRelativeToBase=CFURLCreateWithFileSystemPathRelativeToBase",
```

The framework now wraps that function to save `UserDefaults` in the app's
private directory. The old alias redirects the wrapper to itself and can
overflow the stack at launch. The Android linker now rejects that combination
in debug and release builds. The separate `CFURLSession_multi_setopt_sf`
setting is no longer needed. Older projects can keep it because the
networking hook calls libcurl directly.

Use the Android tools from the same archive or source revision as the
framework. Rebuild the Swift library before packaging the APK. If
`android-check` reports an unverified UserDefaults link after you remove the
line, check for an older copy of the library in `jniLibs`.

## Use it

Take the archive and `SHA256SUMS` from the same release. For example, the [v0.3.0 release](https://github.com/MikeChongCan/swift-flutter-host/releases/tag/v0.3.0) contains `swift-flutter-host-0.3.0-android-arm64-swift6.4.4.tar.gz`. See [the complete download and verification commands](get-started-android.mdoc#build-a-small-app-with-the-prebuilt-archive). They work with `sha256sum` or `shasum` and verify the selected file before extraction.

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

Run `<archive>/tools/android-dex --transfers <release.apk>` to check the packaged
manifest, AndroidX initializers, Room database, workers, input merger and
the background transfer bridge after R8. Add `--ocr` for an app that
enables OCR. Omit `--transfers` if the app opts out of the bridge. The
tool uses `apkanalyzer` and `dexdump` from the Android SDK command-line
and build tools. It reads class definitions and method signatures from
every DEX file. It does not launch the app.

On ARMv7, Swift checks protocol conformances directly. The faster conformance index reads 64-bit metadata and is used only on arm64 and x86_64 on Android.

The Android build tools select the ABI from the archive manifest. For a source build, set `SWF_ANDROID_ABI=x86_64` or
`SWF_ANDROID_ABI=armeabi-v7a` for both commands. Source builds default to `arm64-v8a`. Each command builds one ABI.
For a CLI project, select the archive with `swf framework android --abi x86_64` or `swf framework android --abi armeabi-v7a`, then run `swf build android`.

For Xcode images use `framework/tools/image-assets` from the workspace parent. See [Pictures and symbols](images-and-symbols.md) for the Flutter asset list and startup code.

If the archive contains `tools/android-bundles.py`, the Android build also stages SwiftPM resource bundles and checks the packaged copy. The published v0.3.0 tools leave these resources on the build host. See [Swift package resources](string-catalogs.md#swift-package-resources) for the release-specific steps.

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
- A pushed tag such as `v0.3.0` publishes a normal release with this version. If it exists already, the job fails and changes nothing.

On Windows SwiftPM 6.4.4 plans the build of the archive in about 5 seconds, but in about one of five runs in minutes, once in 53. The cause is in
SwiftPM. During planning only, the Windows source build in CI and `tools/prebuilt` stop Swift after three minutes
without output and restart it up to three times. A reported error, a normal exit or the start of compilation prevents a restart.

`tools/publish-release --dry-run` checks the files and prints what it would change. A new Swift version needs a new archive.
