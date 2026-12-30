# String Catalogs and localized resources

On Android and Linux, the framework reads the `.strings` and `.stringsdict` tables that Xcode makes from a String Catalog. It can also read a version 1.0 `.xcstrings` file in the root of a bundle's resource directory. Use one file per table, such as `Localizable.xcstrings` or `Messages.xcstrings`. The framework uses the compiled entry first if the bundle contains both forms.

On Linux, a Swift package can declare `.copy("Localizable.xcstrings")` and pass `.module` as the bundle. The Android Swift build copies native libraries into the app. To use separate catalog files on Android, the app must ship the bundle, make it available on disk and pass its URL or `Bundle` to the localized string API.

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
