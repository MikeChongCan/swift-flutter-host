# For AI agents

Instructions for an AI coding agent building a small Android arm64 release APK from a SwiftUI view using the **prebuilt Android archive**, on a clean **Linux x64** computer or a **Mac with an Apple chip**.

## Rules

1. **Check before installing.** Inspect what is already installed (`swift --version`, `flutter --version`, `java -version`, `$ANDROID_HOME`, `$ANDROID_NDK_HOME`, `$SWIFT_SDKS`). **Ask the user before installing anything system-wide** (including Ubuntu `apt-get` packages).
2. **Ask before accepting licences and extra downloads.** `sdkmanager` requires accepting Google's Android SDK licence terms. The setup command downloads Android Build-Tools 36, Platform 36, Platform-Tools and the NDK. Get the user's approval for those terms and downloads before running them.
3. **Exact versions only.** Prebuilt Swift modules work only with the exact compiler release that built them. On a Mac, Xcode's Swift does not work.
4. **Never hide unsupported APIs.** If a SwiftUI view, modifier, or third-party SDK is missing or reported, tell the user plainly. Keep vendor integrations in the app and report any missing behavior. See [SDKs of other companies](other-sdks.md).
5. **Be honest about what you checked.** Never claim the app ran on a phone unless you actually installed and ran it on a device and observed the output. State clearly what passed (for example: Swift built, `android-check` passed, release APK built, not run on a phone).
6. **Do not compile the framework.** When using a prebuilt archive, do not add `swift-flutter-host` to `Package.swift` or clone the engine to compile it.

## Tool setup

All install commands, download URLs, SHA-256 checksums, `PATH` exports, Ubuntu 24.04 system packages, Java 17, Flutter 3.50.1, `ANDROID_HOME` command-line tools, Swift 6.4.4, Swift Android SDK 6.4.4, and Android NDK `30.0.16248370` are in [Get started on Android](get-started-android.mdoc#set-up-the-tools). Follow that section instead of guessing tool versions or paths.

## 1. Workspace layout and archive

Keep `framework/`, `swift/`, and `app/` side by side in one workspace directory, and run all commands below from that parent directory:

```text
workspace/
├── framework/   # unpacked Android archive
├── swift/       # Swift package with your SwiftUI view
└── app/         # Flutter Android host app
```

Use the release the user requested. For v0.4.0, run this in a fresh workspace. Keep the leading `v` in the tag. The file name uses only the version number. For the latest passing build, use `tag=canary`.

```sh
(
  set -eu
  tag=v0.4.0
  version=${tag#v}
  base=https://github.com/MikeChongCan/swift-flutter-host/releases/download/$tag
  archive=swift-flutter-host-$version-android-arm64-swift6.4.4.tar.gz
  curl -fLsS -O "$base/$archive"
  curl -fLsS -O "$base/SHA256SUMS"
  awk -v file="$archive" '$2 == file { print; n++ } END { exit n != 1 }' SHA256SUMS > android.sha256
  if command -v sha256sum >/dev/null; then
    sha256sum -c android.sha256
  else
    shasum -a 256 -c android.sha256
  fi
  mkdir framework
  tar xzf "$archive" --strip-components 1 -C framework
  head -n 1 SHA256SUMS
  cat framework/manifest.json
)
```

Stop on a checksum failure or if the version and commit on the first line of `SHA256SUMS` disagree with the manifest. If canary changed during the download, fetch both files again. Record the version and commit for the handoff. Use the Flutter plugin, native framework and tools from one archive. For an existing app, follow the [v0.4.0 upgrade steps](prebuilt.md#upgrading-android-apps-to-v040).

## 2. Reference model in the repository

CI builds a consumer app from `tests/prebuilt/` (`tests/prebuilt/make-consumer`, `tests/prebuilt/gate0-Package.swift`, `tests/prebuilt/Umbrella.swift`, `tests/prebuilt/URLSession.swift`) combined with `tests/gate0/app/`. You can inspect those files in the repository as the exact reference.

## 3. Minimal app layout

Use `myapp` for the library product and manifest value, `MyApp` for the Swift target and `myapp_setup` for the C entry point in both Swift and Dart. Avoid calling any module `Android` because the SDK uses that name.

For a port, follow [An existing iOS app](existing-ios-app.md#android-bridge-package) for a separate bridge target, localized resources, asset loading and notification permissions. The v0.4.0 tools include [Swift package resources](string-catalogs.md#swift-package-resources) in the APK. Keep the package's resource declarations for `Bundle.module`.

### `swift/Package.swift`

Do **not** declare a dependency on `swift-flutter-host`; `framework/tools/android-swift` adds the prebuilt modules via `--toolset`.

```swift title="Package.swift"
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "myapp",
    products: [.library(name: "myapp", type: .dynamic, targets: ["MyApp"])],
    targets: [
        .target(
            name: "MyApp",
            swiftSettings: [
                .unsafeFlags(["-Xfrontend", "-import-module", "-Xfrontend", "HostNet"], .when(platforms: [.windows, .android]))
            ]
        )
    ]
)
```

If any file imports `SwiftUI` and uses `URLSession`, also add `swift/Sources/MyApp/URLSession.swift`:

```swift
import HostNet

typealias URLSession = HostNet.URLSession
```

### `swift/Sources/MyApp/ContentView.swift`

Write a normal SwiftUI view using `import SwiftUI`:

```swift
import SwiftUI

struct ContentView: View {
    @State private var count = 0

    var body: some View {
        VStack(spacing: 16) {
            Text("Count: \(count)")
            Button("Add") { count += 1 }
        }
        .padding()
    }
}
```

### `swift/Sources/MyApp/Exports.swift`

Register the root scene with `Session.makeScene`:

```swift
import FlutterBackend
import SwiftUI

@_cdecl("myapp_setup")
public func myapp_setup() {
    MainActor.assumeIsolated {
        Session.makeScene = { _, backend in
            ViewGraph(rootView: ContentView(), backend: backend)
        }
    }
}
```

### Flutter host app (`app/`)

Create a Flutter Android project (`flutter create --platforms=android app`), then make these changes:

1. **Delete `app/test/widget_test.dart`** (generated by `flutter create`; it references the template `MyApp` and will not compile once `main.dart` is replaced).
2. Add `swift_host` under `dependencies` in `app/pubspec.yaml`. Keep the other dependencies and the existing `flutter` section with `uses-material-design: true`.
   ```yaml
   dependencies:
     flutter:
       sdk: flutter
     swift_host:
       path: ../framework/flutter
   ```
3. **`app/android/app/build.gradle.kts`**: set `minSdk = 28` and `ndkVersion = "30.0.16248370"` with the generated Java 17 compile options. Flutter 3.50.1 can generate a file without a separate Kotlin `jvmTarget` setting. The default release uses the debug key and `com.example.app`. Change both before publishing.
4. In `app/android/app/src/main/AndroidManifest.xml`, keep `android:launchMode="singleTop"` on the launcher activity. Add both entries inside `<application>`. The second gives [scheduled tasks](system-services.md#scheduled-work-on-android) the same setup function as the foreground app.
   ```xml
   <meta-data android:name="dev.swift_host.library" android:value="myapp" />
   <meta-data android:name="dev.swift_host.backgroundSetup" android:value="myapp_setup" />
   ```
5. **`app/lib/main.dart`**:
   ```dart
   import 'dart:ffi';
   import 'package:flutter/widgets.dart';
   import 'package:swift_host/swift_host.dart';

   void main() {
     SwiftHostBinding.ensureInitialized();
     final native = NativeLibrary.open('myapp');
     native.library.lookupFunction<Void Function(), void Function()>('myapp_setup')();
     final host = SwiftHost.attach(native);
     runApp(SwiftView(host));
   }
   ```

## 4. Build and verify

Run from the parent folder above `framework/`, `swift/`, and `app/`:

```sh
framework/tools/android-swift swift app
framework/tools/android-apk app release
apk=app/build/app/outputs/flutter-apk/app-release.apk
unzip -l "$apk" | grep lib/arm64-v8a/libmyapp.so
framework/tools/android-dex --transfers --tasks "$apk"
(cd app && flutter analyze --no-pub)
```

- `android-swift` builds `libmyapp.so`, copies it and `libc++_shared.so` into `app/android/app/src/main/jniLibs/arm64-v8a/`, strips them, and runs `android-check`.
- `android-apk` runs `flutter pub get`, builds `app-release.apk` for `android-arm64`, and runs `android-check` on the APK to verify every needed symbol exists in packed libraries or Android 9 system libraries.
- For SwiftPM resources, `android-swift` stages the bundles and `android-apk` checks the packaged copy. Repeat both commands after each resource edit.
- `android-dex` checks the final manifest and DEX after shrinking. A manual app includes both bridges by default. Use `--transfers` for background transfers and `--tasks` for scheduled tasks. If neither is enabled, as in the CLI starter, use `--foreground-only`. Inspect the release manifest for permissions needed by the app, including `POST_NOTIFICATIONS` for local reminders and `INTERNET` for network requests.
- Record the APK path, ABI and checksum separately from any device evidence. On a phone, cold launch, check the first interactive view, edit data, restart and check persistence. For a translated app check a second language.

## More pages

- [Get started on Android](get-started-android.mdoc)
- [Prebuilt framework](prebuilt.md)
- [API status](API-STATUS.md)
- [How unsupported API shows itself](unsupported-api.md)
- [Troubleshooting](troubleshooting.md)
