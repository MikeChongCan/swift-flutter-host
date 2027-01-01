# Troubleshooting

Common errors from the tools and runtime, with their causes from the code.

## Swift compiler version mismatch

**Error:** `error: this archive was made with swift-6.4.4-RELEASE and works only with that compiler.`

Prebuilt `.swiftmodule` files can only be read by the exact Swift compiler that produced them.

- Install **Swift 6.4.4** from [swift.org](https://www.swift.org/install).
- On a Mac, Xcode's bundled Swift does **not** work. Set `TOOLCHAINS` to the swift.org toolchain's bundle identifier and put its `usr/bin` directory first in `PATH` (see [Get started on Android](get-started-android.mdoc)).

## Undefined accessibility symbols after a framework update

If the linker mentions an opaque return type for `accessibilityLabel`, `accessibilityHint` or `accessibilityAction`, a cached object may still reference the old return type. These modifiers now return a concrete accessibility attachment. Rebuild the app and its dependent targets with a fresh SwiftPM scratch directory. For a Swift package, `swift test --scratch-path .build-fresh` checks the clean build while preserving the previous cache.

## Linux: missing shared libraries or `Invalid manifest` with linker errors

**Errors:**

- `swift --version`: `error while loading shared libraries: libncurses.so.6` (or `libxml2.so.2`)
- `android-swift`: `error: 'swift': Invalid manifest` together with a linker error (`clang: error: unable to execute command: posix_spawn failed`, `ld.gold: error: cannot find -lc`, `cannot open crtbeginS.o`, or `cannot find -lgcc`)

`Invalid manifest` together with a linker error means the host computer's own C and C++ development packages are missing (SwiftPM compiles `Package.swift` for the host machine first).

- On Ubuntu 24.04, install the required packages listed in [Get started on Android](get-started-android.mdoc#set-up-the-tools) (`binutils`, `libc6-dev`, `libstdc++-13-dev`, `libncurses6`, `libxml2`, and the other listed packages).

## Flutter: `fatal: detected dubious ownership in repository`

When running Flutter as `root` or inside a container where the Flutter folder is owned by another UID, git refuses to read the Flutter repository.

- Mark the Flutter folder as safe: `git config --global --add safe.directory <flutter folder>`.

## `SHA256SUMS` check fails on `canary`

The `canary` release is replaced every time `main` passes CI. If it was replaced while you were downloading, the archive and `SHA256SUMS` come from two different commits.

- Download **both** the archive and `SHA256SUMS` again from the `canary` release and re-run `shasum -a 256 -c SHA256SUMS --ignore-missing`.

## Wrong Android NDK version

**Error:** `error: <path> is not NDK 30.0.16248370`

`tools/android-build.sh` checks `$ANDROID_NDK_HOME/source.properties` against `cli/versions.env` (`30.0.16248370`), because Swift's Android libraries link against that NDK's C++ runtime.

- Install NDK `30.0.16248370` with `sdkmanager "ndk;30.0.16248370"` and set `ANDROID_NDK_HOME` to `$ANDROID_HOME/ndk/30.0.16248370`.

## Missing `dev.swift_host.library` on Android

**Error at startup:** `The manifest has no meta-data dev.swift_host.library`

`SwiftHostPlugin` loads your Swift library on the main thread before Dart starts and reads its name from the manifest.

- Add this inside `<application>` in `android/app/src/main/AndroidManifest.xml`:

  ```xml
  <meta-data android:name="dev.swift_host.library" android:value="myapp" />
  ```

  Use the library name without the `lib` prefix or `.so` extension.

## Android graphics memory after a blank first screen

If you need time to load data, show a text label such as `Text("Loading…")` or the first available content. Avoid a blank screen made of a solid background and an inset rectangle, even when both have the same color.

On a Pixel 3 XL running Android 12, opening a list directly used 104.4 MB of graphics memory. Showing a blank view for two seconds before opening the same list used 169.0 MB. The extra memory remained for the rest of the process. A plain Flutter app reproduced the increase without the Swift host. Adding a visible word to the first screen avoided it in that test. Other devices and drivers may behave differently.

To compare your own startup paths, launch each in a fresh process and measure the Graphics line in `dumpsys meminfo` after the same content has settled. See the [Gate 0 memory probes](../tests/gate0/PHONE-PROBES.md#graphics-memory).

## Merged threads check fails

**Error:** `Swift needs the process's main thread and Flutter's UI thread to be the same (check <n>, not 3).`

Swift's main actor must run on the OS main thread inside direct calls from Dart.

- Use Flutter `3.50.1` (with merged threads enabled) and do not turn merged threads off.

## Binding initialized in the wrong order

**Error:** `call SwiftHostBinding.ensureInitialized() before runApp`

- Call `SwiftHostBinding.ensureInitialized()` at the top of `main()`, before `WidgetsFlutterBinding.ensureInitialized()` or `runApp()`.

## Library refuses to attach

**Error:** `The Swift library refused to attach: no scene, or another version of the interface`

`sf_attach` returns `nil` when `Session.makeScene` is `nil` or when the Dart package's `abiVersion` (currently `5`) does not match the compiled Swift library.

- Call your Swift `@_cdecl` setup function (which sets `Session.makeScene`) before `SwiftHost.attach(...)`.
- Make sure `pubspec.yaml` points `swift_host` to the `flutter` folder from the **same** archive or repository commit that built the Swift library.

## `URLSession` is ambiguous

When building with `-Xfrontend -import-module -Xfrontend HostNet`, a file that imports `SwiftUI` (or `FoundationNetworking`) sees both `FoundationNetworking.URLSession` and `HostNet.URLSession`.

- Add one Swift file to your target containing:

  ```swift
  import HostNet

  typealias URLSession = HostNet.URLSession
  ```

  See [Web requests on Windows](http.md) and `tests/prebuilt/URLSession.swift`.

## Windows: protocol cast fails with a prebuilt archive

Optional modules (`Network`, `CryptoKit`, `SwiftData`, `Charts`, and others) are linked in parts on Windows. If a runtime cast such as `value as? any SomeProtocol` fails only with the prebuilt archive, link that module as a whole with `-Xlinker /WHOLEARCHIVE:<archive>/lib/<module>.lib` (see [Prebuilt framework](prebuilt.md)).

## Windows: slow cold start or late timers

- Load your Swift DLL and call `sf_prepare` at the start of `wWinMain` (`tests/gate0/app/windows/runner/main.cpp`), so Windows wait-chain setup runs while Flutter starts.
- Do not call `DispatchQueue.global()` before the first attach, and avoid heavy use of global dispatch queues. See [Known limits on Windows](windows-limits.md).

## Windows: SwiftPM planning takes minutes

SwiftPM 6.4.4 stalls during build planning in roughly one of five Windows runs. With `SF_WATCH_PLANNING=1` and Python installed, `tools/windows-swift.cmd` runs `tools/windows_plan.py`, which restarts SwiftPM if planning produces no output for three minutes (up to three times). See [Prebuilt framework](prebuilt.md).

## Windows: hot restart says the Swift library is older

**Error:** `The loaded Swift library is older than this Dart code. A hot restart cannot replace it: end the app and start it again.`

Flutter hot restart replaces Dart code in the running process, not loaded native `.dll` or `.so` libraries. Stop the app and start it again after rebuilding the Swift library.

## `tools/image-assets` skips SVG files

**Error on stderr (exit code 2):** `<file> needs rsvg-convert`

- Install `librsvg2-bin` on Debian/Ubuntu or `librsvg` with Homebrew on macOS, then re-run `tools/image-assets`.
