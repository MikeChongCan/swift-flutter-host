# Develop on an Android phone

For the Todo example and Gate 0, use a source checkout with Git, Python 3.9+, Bash, the
[Android toolchains](get-started-android.mdoc), and an arm64 phone with USB debugging.
Set `SWIFT_SDKS`, `ANDROID_NDK_HOME` and `ANDROID_HOME` as for `tools/android-swift` and
`tools/android-apk`. Select one device with `ANDROID_SERIAL` if needed.

```sh
tools/dev-android todo
# Edit Swift, then repeat the same command.
tools/dev-android gate0
```

The first run builds a debug APK and installs it with a separate application ID ending in
`.speed`. Later runs reuse the Swift build directory. The mirror includes tracked and
non-ignored new sources, removes deleted files and leaves identical files untouched.
The APK key covers the Flutter app, plugin, packaging scripts, version pins, Flutter
version and C++ runtime. A Swift edit alone keeps the installed host. A changed host
requires Gradle and an install. Use `--build-only` to stop before adb.

The phone tool checks the installed APK digest, stops the debug app, writes the new
library through `run-as`, checks its digest, makes it read-only and renames it into
place. The next launch must log the same absolute path from Java and Dart. A device
that denies loading the file fails the check. Only the debug plugin compiles the file
loader. Profile and release use the packaged library. For Dart hot reload in a CLI
project use [swf run android](cli.md).

Gate 0 first builds with an extra exported function, removes it and rebuilds. It
requires that export to disappear and compares the full dynamic export list against
a fresh build. On the phone it runs both libraries in the same debug host. Both runs
must finish with a nonempty, all-passing `GATE G0 DONE` and identical ordered check
names and results, including restarts. Timing values can differ.

## Separate builder

Run `tools/dev-android todo --prepare` at the checkout. Mirror only
`.build-dev/todo/src/` into a dedicated builder directory with checksum comparison
and deletion (for example, `rsync -rlpc --delete` to a dedicated mirror). Do not
preserve source timestamps. The Swift driver can reuse an old object after a
timestamp-preserving restore. Keep the parent directory between runs. From the mirrored source root run
`tools/dev-android-build todo swift` and then `tools/dev-android-build todo apk`. The
two commands can use different SDK environments. Copy the resulting `../out/` back
and run `tools/dev-android-phone todo PATH_TO_OUT` on the device host. Substitute
`gate0` throughout for the comparison. Serialize access to each build directory.
Use a fresh working directory after replacing a toolchain in place.
