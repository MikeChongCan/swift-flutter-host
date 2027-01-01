# Get started on Windows

Build a Windows x64 app that runs SwiftUI views inside a Flutter host.

> Gate 0 runs on Windows, but not all release checks pass yet. See [ROADMAP.md](../ROADMAP.md) and [Known limits on Windows](windows-limits.md).

## Requirements

- Windows x64 with Visual Studio (C++ desktop workload and Windows SDK), run from a **Developer Command Prompt for Visual Studio**
- **Swift 6.4.4** from [swift.org](https://www.swift.org/install) in `PATH`
- `SWIFT_RUNTIME` set to the folder that contains `swiftCore.dll`
- **Flutter 3.50.1** in `PATH`
- **Rust 1.99.1** — only when building the framework from source (not needed with a prebuilt archive)

## Option A: Prebuilt archive

With a prebuilt archive, Swift compiles only your app's code. See [Prebuilt framework](prebuilt.md) for how releases work and how to verify `SHA256SUMS`.

1. Download `swift-flutter-host-<version>-windows-x64-swift6.4.4.zip` and `SHA256SUMS` from [GitHub Releases](https://github.com/MikeChongCan/swift-flutter-host/releases).
2. Verify the checksum and unpack the archive (for example into `framework\`):

   ```cmd
   certutil -hashfile swift-flutter-host-canary-windows-x64-swift6.4.4.zip SHA256
   ```

   Compare the hash with `SHA256SUMS`. If the check of `canary` fails, `canary` was replaced during your download; download both files again.

3. Create a Swift package whose `Package.swift` produces a `.dynamic` library and does **not** list `swift-flutter-host` as a dependency:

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

   If any file in the target imports `SwiftUI` and uses `URLSession`, add one file with `import HostNet` and `typealias URLSession = HostNet.URLSession` (see [Web requests on Windows](http.md)).

4. Export a setup function that registers your root SwiftUI view:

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

5. Set up the Flutter host app (see `tests/gate0/app` for a complete working example):
   - In `pubspec.yaml`, point `swift_host` at the archive's `flutter` folder:

     ```yaml
     dependencies:
       flutter:
         sdk: flutter
       swift_host:
         path: ../framework/flutter
     ```

   - In `windows/CMakeLists.txt`, install `windows/swift-libraries/` next to the executable:

     ```cmake
     set(SWIFT_LIBRARIES "${CMAKE_CURRENT_SOURCE_DIR}/swift-libraries")
     install(DIRECTORY "${SWIFT_LIBRARIES}/" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
       COMPONENT Runtime)
     ```

   - In `windows/runner/main.cpp`, load your DLL and call `sf_prepare` at the start of `wWinMain` so Windows wait-chain setup overlaps Flutter startup (see [Known limits on Windows](windows-limits.md)).
   - If your app hides and shows a window, forward `WM_SHOWWINDOW` for its Flutter child too. See [the runner template](../cli/Templates/Project/flutter/app/windows/runner/flutter_window.cpp) and [window visibility](windows-limits.md#window-visibility).
   - In `lib/main.dart`, initialize the binding, load the library, call your setup function, and attach the host:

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

6. In a Developer Command Prompt for Visual Studio, build the Swift DLL and the Windows app:

   ```cmd
   framework\tools\windows-swift.cmd swift app myapp
   cd app
   flutter build windows --release
   ```

   `windows-swift.cmd` copies `myapp.dll` and the Swift runtime DLLs from `SWIFT_RUNTIME` into `app\windows\swift-libraries\`.

## Option B: From source

Building the test app from a clone of this repository also needs Rust 1.99.1 (for `hostnet/rust`):

```cmd
tools\gate0-windows.cmd release
```

## Notes for Windows

- Optional modules (`Network`, `CryptoKit`, `SwiftData`, `Charts`, and others) are linked in parts in the prebuilt archive. If a runtime protocol cast fails, see the `/WHOLEARCHIVE` note in [Prebuilt framework](prebuilt.md).
- On Windows, SwiftPM 6.4.4 sometimes stalls during build planning. See [Prebuilt framework](prebuilt.md) and [Troubleshooting](troubleshooting.md).
- For timers and cold-start timing, see [Known limits on Windows](windows-limits.md).
