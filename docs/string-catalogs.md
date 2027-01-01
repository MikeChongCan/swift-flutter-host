# String Catalogs and localized resources

On Android and Linux, the framework reads the `.strings` and `.stringsdict` tables that Xcode makes from a String Catalog. It can also read a version 1.0 `.xcstrings` file in the root of a bundle's resource directory. Use one file per table, such as `Localizable.xcstrings` or `Messages.xcstrings`. The framework uses the compiled entry first if the bundle contains both forms.

## Swift package resources

For a raw table at `Sources/Library/Resources/Localizable.xcstrings`, put
`resources: [.copy("Resources/Localizable.xcstrings")]` on the `Library` target.
Copy the file itself so it lands at the root of the resource bundle. Xcode can
keep processing the original catalog for the iPhone target. Use the package
bundle at the call site, for example `Text("departure", bundle: .module)`.

Linux uses the resource directory next to the built product. On Android,
v0.4.0 packages SwiftPM resources automatically. Run `android-swift` after
each resource edit. It reads the Swift build plan and puts the bundles of
linked targets under `app/android/app/src/main/assets/swift-host-bundles/`.
Keep that generated directory out of version control. A separate Gradle
builder needs both this directory and `jniLibs/`. The `android-apk` tool
compares the staged resource archive with the copy in the finished APK.

Swift Build 6.4.4 can warn that there is no rule to process an `.xcstrings`
file even when you use `.copy`. Look for `Swift package assets:` in the
build output. Inspect the ZIP under `assets/swift-host-bundles/` in the
APK and check that the table is at the root of the expected `.bundle`.
Verify a translation in a second language on the device.

At first launch the plugin expands the archive in private storage excluded
from backups. Later launches reuse the installed version. When present, this
directory is the main bundle's resource directory so the generated
`Bundle.module` accessor finds its own bundle. The app's bundle URL and
identity stay the same. This path serves ordinary Swift package files. For
`.xcassets` images follow [Pictures and symbols](images-and-symbols.md).

### Moving a catalog from v0.3.0

The v0.3.0 Android tools left SwiftPM bundles on the build machine. If you
copied a catalog through Flutter to work around this, [upgrade the framework](prebuilt.md#upgrading-android-apps-to-v040)
and make these changes together.

1. In the Android package, replace `exclude: ["Resources"]` with the
   `resources` declaration above. Remove `AndroidResources.swift` if it defines
   the old `AppResources` helper and a second `Bundle.module`.
2. Remove the extra `app/assets/Localizable.xcstrings` copy, its entry under
   `flutter.assets` in `app/pubspec.yaml` and the Dart code that loads its bytes.
   Keep the original file in the Swift package.
3. Restore the zero-argument setup function in [Swift](existing-ios-app.md#android-bridge-package)
   and its matching [Dart call](for-ai-agents.md#flutter-host-app-app).
   Rebuild both parts and check the package bundle in the APK.

## Choosing a translation

The portable reader accepts strings, cardinal plurals, plural substitutions and the `other` device variant. An unrecognized catalog version or a variation with no supported default writes a diagnostic. Android and Linux use the Foundation ICU data for decimal plural forms. Plural selection keeps the full precision of whole numbers. An explicit `zero` form applies to an integer zero.

`String(localized:…, locale:)` selects the app's language and uses the supplied locale for numbers and plural forms. `String(localized: resource)` also uses the resource's locale to select a translation. A region can fall back to its language and an unavailable language can fall back to the bundle's development language. When the selected localization lacks the key, the resource uses its default value. `Text(resource)` takes its locale from the view environment.

The Android host supplies the app configuration locale before Swift attaches its first view and refreshes it when Flutter reports a locale change. An explicit app language still takes precedence.

## Compare with iOS

With a booted iOS simulator, run the recorder from the repository root.

```sh
super-build slot -- tests/foundation/localization/record-ios "$SIMULATOR_ID" > "$TMPDIR/LocalizationReference.swift"
diff -u tests/gate0/swift/Sources/Gate0/LocalizationReference.swift "$TMPDIR/LocalizationReference.swift"
```

The Android Foundation scene runs the same 24 inputs using the portable reader. Check for `GATE foundation-localization DONE 24/24`. Each line shows the value from Android and the value recorded on iOS 27.3.

On Linux, `tests/foundation/localization/check-linux` runs the same comparison against the embedded raw catalog. For compiled tables, supply a new bundle path as the recorder's second argument. Copy the bundle to Linux and pass its path to the check.
