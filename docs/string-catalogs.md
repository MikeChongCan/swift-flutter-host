# String Catalogs and localized resources

On Android and Linux, the framework reads the `.strings` and `.stringsdict` tables that Xcode makes from a String Catalog. It can also read a version 1.0 `.xcstrings` file in the root of a bundle's resource directory. Use one file per table, such as `Localizable.xcstrings` or `Messages.xcstrings`. The framework uses the compiled entry first if the bundle contains both forms.

## Swift package resources

For a raw table at `Sources/Library/Resources/Localizable.xcstrings`, put
`resources: [.copy("Resources/Localizable.xcstrings")]` on the `Library` target.
Copy the file itself so it lands at the root of the resource bundle. Xcode can
keep processing the original catalog for the iPhone target. Use the package
bundle at the call site, for example `Text("departure", bundle: .module)`.

Linux uses the resource directory next to the built product. With Android
tools that include `tools/android-bundles.py`, run `android-swift` after each
resource edit. It reads the Swift Build plan and packages the bundles of the
linked targets under `app/android/app/src/main/assets/swift-host-bundles/`.
Keep that generated directory out of version control. A separate Gradle
builder needs both this directory and `jniLibs/`. The `android-apk` tool
compares the staged resource archive with the copy in the finished APK.

At first launch the plugin expands the archive in private storage excluded
from backups. Later launches reuse the installed version. When present, this
directory is the main bundle's resource directory so the generated
`Bundle.module` accessor finds its own bundle. The app's bundle URL and
identity stay the same. This path serves ordinary Swift package files. For
`.xcassets` images follow [Pictures and symbols](images-and-symbols.md).

**The published v0.3.0 Android archive only copies native libraries.** A
successful link with that version can leave the package bundle on the build
host. The generated `Bundle.module` accessor can then terminate the app on
first use. Upgrade the tools, Flutter plugin and native framework together
for automatic delivery. If the app already installs a bundle itself, pass
its on-device URL or `Bundle` explicitly.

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
