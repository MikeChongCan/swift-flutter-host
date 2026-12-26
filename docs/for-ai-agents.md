# For AI agents

Instructions for an AI coding agent building a small Android arm64 release APK from a SwiftUI view using the **prebuilt canary archive**, on a clean **Linux x64** computer or a **Mac with an Apple chip**.

## Rules

1. **Check before installing.** Inspect what is already installed (`swift --version`, `flutter --version`, `java -version`, `$ANDROID_HOME`, `$ANDROID_NDK_HOME`, `$SWIFT_SDKS`). **Ask the user before installing anything system-wide.**
2. **Exact versions only.** Prebuilt Swift modules work only with the exact compiler release that built them. On a Mac, Xcode's Swift does not work.
3. **Never hide unsupported APIs.** If a SwiftUI view, modifier, or third-party SDK is missing or reported, tell the user plainly. If you write a temporary stand-in function, call `UnsupportedNotes.shared.add("<name>")` (see [SDKs of other companies](other-sdks.md)).
4. **Be honest about what you checked.** Never claim the app ran on a phone unless you actually installed and ran it on a device and observed the output. State clearly what passed (for example: Swift built, `android-check` passed, release APK built, not run on a phone).
5. **Do not compile the framework.** When using a prebuilt archive, do not add `swift-flutter-host` to `Package.swift` or clone the engine to compile it.

## Exact versions and downloads

These match `.github/workflows/ci.yml` and `tools/android-ndk-version`:

| Tool | Exact version | Notes |
|---|---|---|
| Swift | `6.4.4` (`swift-6.4.4-RELEASE`) | From swift.org, not Xcode |
| Swift Android SDK | `6.4.4` | `swift-6.4.4-RELEASE_android.artifactbundle.tar.gz` |
| Android NDK | `30.0.16248370` | From `tools/android-ndk-version` |
| Flutter | `3.50.1` | Needs merged threads enabled |
| Java | `17` | Used by Gradle (`build.gradle.kts`) |

Download URLs and SHA-256 checksums used by CI:

- **Swift 6.4.4 (Ubuntu 24.04 x64):**
  - `https://download.swift.org/swift-6.4.4-release/ubuntu2404/swift-6.4.4-RELEASE/swift-6.4.4-RELEASE-ubuntu24.04.tar.gz`
  - SHA-256: `d43c5cd756284117b617ffc7a2bfa262073c2777eb13c26ef5f2fc68b6e28ef6`
- **Swift 6.4.4 (macOS Apple chip):**
  - `https://download.swift.org/swift-6.4.4-release/xcode/swift-6.4.4-RELEASE/swift-6.4.4-RELEASE-osx.pkg`
  - SHA-256: `8ecb914aee986ea04776d845a1c9409293ff125e212945763bb6890756c005e1`
  - Install to `CurrentUserHomeDirectory` (or with user approval), then set:
    ```sh
    toolchain=$HOME/Library/Developer/Toolchains/swift-6.4.4-RELEASE.xctoolchain
    export TOOLCHAINS=$(plutil -extract CFBundleIdentifier raw "$toolchain/Info.plist")
    export PATH="$toolchain/usr/bin:$PATH"
    ```
- **Swift Android SDK 6.4.4:**
  - `https://download.swift.org/swift-6.4.4-release/android-sdk/swift-6.4.4-RELEASE/swift-6.4.4-RELEASE_android.artifactbundle.tar.gz`
  - SHA-256: `02cbb6152920de71709c135d21e4b6797ee136825f834ed68396246f4a20f770`
  - Unpack into a directory and set `export SWIFT_SDKS=<that directory>`.
- **Android NDK:**
  - Install with `"$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" "ndk;30.0.16248370"`
  - Set `export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/30.0.16248370"`

## 1. Download and verify the canary archive

Download both the archive and `SHA256SUMS` from the `canary` release:

```sh
base=https://github.com/MikeChongCan/swift-flutter-host/releases/download/canary
archive=swift-flutter-host-canary-android-arm64-swift6.4.4.tar.gz
curl -fsSL -O "$base/$archive"
curl -fsSL -O "$base/SHA256SUMS"
shasum -a 256 -c SHA256SUMS --ignore-missing
```

(On Linux without `shasum`, use `sha256sum -c --ignore-missing SHA256SUMS`.)

**If the checksum fails:** `canary` is replaced whenever `main` passes CI and may have changed while you were downloading. Download **both** `$archive` and `SHA256SUMS` again and re-verify before unpacking.

Unpack into `framework/`:

```sh
mkdir -p framework
tar xzf "$archive" --strip-components 1 -C framework
cat framework/manifest.json
```

## 2. Reference model in the repository

CI builds a consumer app from `tests/prebuilt/` (`tests/prebuilt/make-consumer`, `tests/prebuilt/gate0-Package.swift`, `tests/prebuilt/Umbrella.swift`, `tests/prebuilt/URLSession.swift`) combined with `tests/gate0/app/`. You can inspect those files in the repository as the exact reference.

## 3. Minimal app layout

For a new small app with library name `myapp`:

### `swift/Package.swift`

Do **not** declare a dependency on `swift-flutter-host`; `framework/tools/android-swift` adds the prebuilt modules via `--toolset`.

```swift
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

Create a Flutter Android project (`flutter create --platforms=android app`), then make these four changes:

1. **`app/pubspec.yaml`**: add `swift_host`:
   ```yaml
   dependencies:
     flutter:
       sdk: flutter
     swift_host:
       path: ../framework/flutter
   ```
2. **`app/android/app/build.gradle.kts`**: set `minSdk = 28` and `ndkVersion = "30.0.16248370"` (Java 17 for `compileOptions` and `jvmTarget`).
3. **`app/android/app/src/main/AndroidManifest.xml`**: inside `<application>`, add:
   ```xml
   <meta-data android:name="dev.swift_host.library" android:value="myapp" />
   ```
4. **`app/lib/main.dart`**:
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

```sh
framework/tools/android-swift swift app
framework/tools/android-apk app release
unzip -l app/build/app/outputs/flutter-apk/app-release.apk | grep lib/arm64-v8a/libmyapp.so
```

- `android-swift` builds `libmyapp.so`, copies it and `libc++_shared.so` into `app/android/app/src/main/jniLibs/arm64-v8a/`, strips them, and runs `android-check`.
- `android-apk` runs `flutter pub get`, builds `app-release.apk` for `android-arm64`, and runs `android-check` on the APK to verify every needed symbol exists in packed libraries or Android 9 system libraries.

## More pages

- [Prebuilt framework](prebuilt.md)
- [API status](API-STATUS.md)
- [How unsupported API shows itself](unsupported-api.md)
- [Troubleshooting](troubleshooting.md)
