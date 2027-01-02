# Add one SwiftUI activity to a Compose app

[Trail Club](https://github.com/MikeChongCan/swift-flutter-host/tree/v0.4.1/examples/add-to-app) keeps two pages in Compose. Choose **View outing → Edit group**. The first edit starts a Flutter engine and loads Swift. Later visits reuse the engine with a new Swift view graph. One screen owns the engine at a time.

Build the example from `examples/add-to-app/` in the v0.4.1 source checkout. The [Android archive](prebuilt.md) includes `tools/android-screen` and `flutter/module/` for use in your own app.

## Build the example

Set up the [Android toolchain](get-started-android.mdoc) from this checkout, including Swift and its Android SDK 6.4.4, NDK 30.0.16248370 and Flutter 3.50.1. Keep `JAVA_HOME` on Java 17 for the Flutter AAR. Set `SWIFT_SDKS` to the directory containing the Android artifact bundle and `ANDROID_NDK_HOME` to the NDK.

For the Compose host, install Gradle 9.8.0 on your `PATH` and set `JAVA_HOME_21` to a JDK 21 directory. The language subset uses `icupkg` from `icu-devtools` on Debian or Ubuntu, or the ICU tools from Homebrew. Run from the checkout root.

```sh
"$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" "platforms;android-37.2" "build-tools;37.0.0"
tools/android-screen
app=examples/add-to-app
SWF_ANDROID_LANGUAGES=en,zh tools/android-swift "$app/swift" "$app"
JAVA_HOME="$JAVA_HOME_21" gradle -p "$app/android" \
  :app:assembleNativeOnlyTrial :app:assembleEmbeddedTrial \
  :app:testNativeOnlyDebugUnitTest :app:testEmbeddedDebugUnitTest
apk="$app/android/app/build/outputs/apk/embedded/trial/app-embedded-trial.apk"
tools/android-check "$apk"
tools/android-dex --foreground-only "$apk"
tools/android-dex --foreground-only "$app/android/app/build/outputs/apk/nativeOnly/trial/app-nativeOnly-trial.apk"
```

Both offline arm64 trials use the same ID and local debug certificate on Android 10+. The control disables Edit group. The JVM tests cover the outing data, caller recreation and engine detach. On macOS 14 or later, run `swift test --package-path examples/add-to-app/swift` to check the Swift editor through ten visits.

## Connect an existing host

1. Build the module with `tools/android-screen`. Add `flutter/module/build/host/outputs/repo` and `https://storage.googleapis.com/download.flutter.io` to the host's Maven repositories. Depend on `dev.swift_host.screen:flutter_release:1.0` only in the desired variant. The foreground module requests network state and vibration. The host owns startup, backup and background work.
2. Export `swift_screen_attach` from a dynamic product named `swift_screen` as in [Editor.swift](../examples/add-to-app/swift/Sources/Trail/Editor.swift). Call `attachSwiftScreen` with the arguments and register `channel.onUpdate` while creating the root. Kotlin serializable and Swift Codable types share a JSON schema. Swift sends draft changes, Kotlin sends quotes and Swift returns one decision.
3. Package matching JNI libraries and assets. Copy the [embedded manifest entries](../examples/add-to-app/android/app/src/embedded/AndroidManifest.xml). Launch a [non-exported activity](../examples/add-to-app/android/app/src/embedded/java/dev/swift_host/trails/EditorActivity.kt) that extends `SwiftScreenActivity` via an `ActivityResultContract`. Send updates after `onScreenReady`, cancel work on exit and save the small draft in the activity bundle. Re-query large data. Back cancels. Late messages from another visit are ignored.

## Cost and recommendation

**Keep a single editor native if size matters.** Adding SwiftUI and Flutter increases this example’s estimated download by 30.5 MiB. A group of screens can share that cost. These are R8-shrunk trials with English and Chinese ICU data and release Flutter AOT. Download is an `apkanalyzer apk download-size` estimate.

| Trial | APK bytes | Estimated download bytes |
| --- | ---: | ---: |
| Compose | 1,514,902 | 740,606 |
| Compose + SwiftUI | 76,868,766 | 32,772,464 |
| Added | 75,353,864 | 32,031,858 |

On a Pixel 3 XL running Android 12, four alternating cold starts per build averaged 173.25 ms native and 173.00 ms embedded. No detectable slowdown before opening the editor. First opens in three processes took 404, 209 and 230 ms. Later opens took 86–100 ms.

Host PSS started near 68 MiB. With the editor open on its first visit, process PSS reached 156–163 MiB. Back on the host, PSS was 108.6, 122.2, 125.9, 124.8 and 123.9 MiB after visits 2, 12, 22, 32 and 42. The warm engine stays resident. In a separate Dart test, Flutter kept the most recent text client until another field took focus. These phone measurements preceded the fix to release Flutter’s handwriting and keyboard handlers on detach. `closed ffiBytes=0` covers only the visit’s bridge buffers.

Save, Cancel, system Back, keyboard dismissal, interrupted quotes, rotation, dark mode and draft restoration after background process death worked on that phone. Predictive Back and live language changes remain unverified on a device.
