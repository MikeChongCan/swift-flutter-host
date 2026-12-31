# Foundation behavior on Android

## Localized arguments

A plural translation may omit a count in the singular form and keep a later
argument. SwiftUI text and localized strings pass numbered arguments to
Foundation in the order each form uses them. Repeated arguments, fixed
precision and escaped percent signs retain their meaning.

## File coordination and bookmarks

`NSFileCoordinator` serializes coordinated local reads and writes within the app process. A nested call on the same thread can proceed. A waiting accessor can be canceled with `cancel()`. An accessor already running finishes normally. Other processes and file operations outside the coordinator can still change the files. Keep accessors short because they hold the process's coordination lock.

`NSFileCoordinator.ReadingOptions.forUploading` gives the accessor a temporary copy of a file or a ZIP containing the named directory and its contents. ZIP entries include nested and empty directories and UTF-8 filenames. Each local header includes the CRC and byte counts so a sequential reader such as Java’s `ZipInputStream` can open the archive. The ZIP uses the Stored method and supports up to 65,534 entries and just under 4 GiB. Symlinks inside the directory, special files and unsupported reading options produce an error. Copy or move the snapshot inside the accessor to keep it beyond the callback.

Registered file presenters get local change and explicit move callbacks on their operation queues. A watcher compares metadata about once a second to catch other changes. Advance move notices and presenter preflight are unavailable. The file coordination comparison program measures waiting, cancellation and nested reads with the native Foundation and portable implementations.

`startAccessingSecurityScopedResource()` checks a local path's existing read permissions and returns `false` for a missing file. Android document providers manage access to their own URIs. Local bookmarks store an absolute path and require the item to exist at creation and resolution. A missing bookmarked item sets the stale flag and throws. Security-scoped, relative and resource-enriched bookmarks throw `CocoaError.featureUnsupported`.

## Backup exclusion

Use `URLResourceValues.isExcludedFromBackup` on an existing regular file or directory in the app's storage. Set it with `URL.setResourceValues` and read it back with `resourceValues(forKeys: [.isExcludedFromBackupKey])`. A marked directory protects future children. Setting false removes a direct mark. The contents can still be excluded by a parent, by system policy or by the app's XML. Replacing a file atomically creates a different file. Mark the directory to cover replacements.

`URL.androidNoBackupDirectory` remains permanently excluded, including paths that have yet to be created. Clearing that exclusion throws. For other paths the host checks the installed manifest and rules once. Android 12 and newer can transfer data despite `allowBackup=false`, so that flag alone is insufficient there. If the installed rules already keep this path and its entire subtree out of both cloud backup and device transfer, no agent or extra mark is needed. Readback stays true even after clearing a direct mark. Reapply the exclusion after moving such an item into an allowed directory.

The plugin merges `dev.swift_host.SwiftBackupAgent` and `android:fullBackupOnly="true"` into the application. The agent starts independently of Flutter. It applies the app's legacy or data extraction rules before writing files, skips marked subtrees and avoids links, cache, code cache and no-backup directories. Unsupported rules abort backup. Build a new APK to install the agent. Replacing just the Swift library cannot add it.

On internal storage a user extended attribute follows the file across a rename. If the OS or filesystem refuses it, a private index under the no-backup directory records the inode. Inode reuse can leave a replacement excluded until explicitly cleared. Emulated external files use a path-based fallback, so reapply the exclusion after moving them. Other apps' paths and missing items outside the no-backup directory are unsupported.

An app with a custom agent must resolve any manifest conflict in its own application element using `tools:replace="android:backupAgent,android:fullBackupOnly"` and explicit values for both attributes. To honor existing marks during full backup, call `dev.swift_host.SwiftBackupAgent.backupFiles(this, output)` from its `onFullBackup` instead of invoking the default traversal. For paths eligible under the rules, Swift refuses new marks with a custom agent because it cannot verify what that agent writes.

## Defaults and clocks

`UserDefaults.didChangeNotification` posts once after each `set(_:forKey:)` and `removeObject(forKey:)` call to standard or suite defaults, including repeated writes and removing a missing key. The notification uses the mutated instance as its object and is posted on the writer's thread. Replacing or removing a persistent domain sends one notification. `@AppStorage` also refreshes after writes through a different instance for the same suite. These notifications cover writes in the current process.

On Android the engine redirects Foundation's absolute preferences directory to `Library/Preferences` under the app's private home. Each `UserDefaults.set` writes and syncs the **whole domain on the calling thread**, even when only one key changes. Removals and named suites also sync before returning. Android can kill the process without a final lifecycle callback. The host logs a failure to save. A value lost before the fix cannot be recovered from disk.

Keep large values out of defaults. For a continuous control such as a slider, update local `@State` while the user drags. Save the final value to `@AppStorage` or `UserDefaults` once at the end of the gesture.

An activity and a background process share a file lock while Foundation merges changed keys and saves the result. The engine checks the length of the new file and syncs it before renaming it over the previous file. An interrupted or short write leaves the old file readable. Each setter is separate. Use a database when several updates must commit together. A process with cached defaults can call `synchronize()` to refresh them.

Standard defaults use the app identifier. The standalone host supplies a bundle identifier. The Flutter host supplies Android's application ID for Foundation's missing-bundle fallback. For example, `dev.gate.example` uses `files/Library/Preferences/dev.gate.example.plist`. A worker, a new version or a different ABI of the same installed app uses the same domain. A debug suffix changes the application ID and therefore the sandbox. Explicit suite names stay unchanged.

The engine leaves files named `app_process64.plist`, `app_process32.plist` and `app_process.plist` alone. Each can be a deliberately named suite. If you used a development build that wrote standard defaults there, read the known suite with `UserDefaults(suiteName:)` and import only the keys that belong to your app, once, without overwriting newer values.

Android Flutter builds and the standalone engine's static builds wrap the Swift SDK's setters. A nil URL removes the key. These builds create native property-list containers for nested arrays and dictionaries. They replace a persistent domain in one operation, including the removal of old keys. The standalone host with dynamic Foundation uses the SDK's own Swift setters. There, replacing a whole domain may involve several saves. Run `tests/foundation/check-linux` when upgrading the SDK. It checks concurrent writers, interrupted writes, short writes and a fresh reader in both debug and optimized builds.

For an Android check, launch Gate 0 with the string extra `cold=defaults-write-1234`. Wait for `GATE defaults DONE 2/2`, then kill the process without clearing app data. Launch with `cold=defaults-read-1234`. Expect `GATE defaults DONE 6/6` in a new process. Use a new marker of one to eight digits starting with 1–9 for each pair. Repeat with the other build configuration.

For latency, run a release build of Gate 0 with `cold=defaults-cost`. It prepares separate 5-key and 200-key suites and times 200 changed values in each on the main thread. It then writes through `AppStorage` in the larger suite once per frame for 60 frames. It prints the median, nearest-rank 95th percentile and maximum setter time in milliseconds. Preparation and verification are outside the timer. After each run it reads the file directly and checks every key, including the last change. Expect `GATE defaults-cost DONE 3/3`.

These measurements come from one Pixel 3 XL. The two release builds alternated for three cold starts each. Times are milliseconds per set. Slower storage can take longer.

| Main-thread write | Previous median | Median with locking and replacement | Highest p95 with locking and replacement |
|---|---:|---:|---:|
| `UserDefaults`, 5 keys | 0.36 | 0.56 | 0.8 |
| `UserDefaults`, 200 keys | 2.14 | 2.31 | 3.0 |
| `AppStorage`, 200 keys, one change per frame | 3.35 | 3.82 | 4.2 |

One write in the 200-key test took 28.6 ms. Both builds rewrote the whole domain. The added median time was 0.17 to 0.47 ms.

The slider count measures missed display intervals across the 60 writes. The test compares consecutive frame timestamps with the display refresh period and includes the interval after the final update. The count includes work elsewhere in those frames. Compare repeated launches on the same device at the same refresh rate.

Android clock, time zone and day changes reach Swift through the Flutter host's main-queue drain. `UIApplication.significantTimeChangeNotification` uses `UIApplication.shared` as its object. A local date change also posts `.NSCalendarDayChanged`. The host checks the current date when an activity returns to the foreground, covering an app that was asleep at midnight.

Objective-C key-value observing requires the Objective-C runtime. The AppKit host uses it to follow the window's first responder and title. SwiftUI model observation uses `@Observable` and `ObservableObject`, and `@AppStorage` uses the process's defaults notifications. Android's Foundation has no `NSObject.observe` or `NSKeyValueObservation`. The small `tests/foundation/kvo.swift` example checks this compiler boundary.

## Item providers and text selection

`NSItemProvider` looks for the exact registered item type and then checks `UTType` conformance. The async and callback versions of `loadItem` return a URL, text or data and propagate loading errors. Nonempty decoding options return an unsupported error. When loading a file representation, copy or move the temporary file within the callback to retain it. For a file-backed provider, the filename extension determines the file type.

On the Flutter backend, `textSelection(.enabled)` enables selection on each read-only `Text` it reaches. A nested `.disabled` selection setting opts out. A noneditable `UITextView` uses its `isSelectable` value. Long-press a word and drag the handles on touch screens. Use the mouse or keyboard on desktop. Copy puts plain text on the clipboard while the text keeps its on-screen styling. Button labels and redacted placeholders are excluded. Backends without a selection surface report `textSelection` through the unsupported API banner and log.

Flutter's Android selection toolbar uses Material icons for its More and Back buttons. The app template sets `uses-material-design: true`. Flutter reports a missing flag when it builds an existing host. Add the flag under `flutter` in the app's `pubspec.yaml` and rebuild the APK.

## Android gate

With the Gate 0 APK installed on a phone, launch the Foundation scene.

```sh
adb shell am start -S -n dev.gate.gate0/.MainActivity --es cold foundation
```

Look for `GATE foundation DONE 18/18`. Long-press `L73` and the bold `R42`, then copy and paste each value. `Reference Q18` is the nested selection-disabled case. While the scene is open, change the system clock and move across midnight, then return to the app. Look for `GATE foundation-clock DONE 2/2`. The device gate exercises Foundation calls from the app module. Verify a real system backup and restore separately to confirm the platform excludes the no-backup directory.

### Backup and restore check

Run `bash tests/backup/check.sh` with JDK 17 for the XML policy tests. The following check needs a disposable debug Gate 0 install on a test phone. A restore can replace all data for that package. Use the local test transport only. Record the original transport (marked with an asterisk) and enabled state, and restore both afterward. If no local transport is listed, report the test as unavailable.

```sh
pkg=dev.gate.gate0.speed
adb shell bmgr enabled
adb shell bmgr list transports
# Use the exact local component printed by list transports.
adb shell bmgr transport com.android.localtransport/.LocalTransport
adb shell bmgr enable true
adb shell am start -S -W -n "$pkg/dev.gate.gate0.MainActivity" --es cold foundation
```

Wait for `GATE foundation backup-private-folder PASS` and `GATE foundation DONE 18/18`. Repeat the launch and verify both lines again. The second run reads the renamed directory's mark before writing. The sibling receives and then clears its mark.

```sh
adb shell run-as "$pkg" ls -l files/backup-check/included files/backup-check/excluded/child
adb shell input keyevent KEYCODE_HOME
adb shell bmgr backupnow --non-incremental "$pkg"
adb shell bmgr list sets
```

Require success for the package and a restore set from the local transport. Set `token` to the hexadecimal restore-set ID printed above. Remove just the test pair so a preexisting file cannot pass as restored.

```sh
adb shell run-as "$pkg" rm files/backup-check/included files/backup-check/excluded/child
adb shell run-as "$pkg" rmdir files/backup-check/excluded
adb shell bmgr restore "$token" "$pkg"
# After a successful restore, before launching the app again
adb shell run-as "$pkg" cat files/backup-check/included
adb shell run-as "$pkg" ls -la files/backup-check
```

The sibling must contain `upload snapshot bytes` and the listing must omit the entire `excluded` directory. A missing sibling fails the check. Restore the original transport with `adb shell bmgr transport "$original"` and, if backup was previously off, `adb shell bmgr enable false`. A local transport round trip does not exercise a manufacturer's device-to-device transfer.

### Comparing Foundation with iOS

For localized string lookups and plural forms, see [String Catalogs](string-catalogs.md).

The Foundation scene also runs the same 20 probes as the reference program in
`tests/foundation`. They cover winter and summer offsets in four zones, date and number
formatting in six locales, binary and decimal kilobytes, distance and temperature. The
tests use fixed instants and a Gregorian calendar. The byte check reads the number in
the device locale so that its units can be compared independently of the label.

The Android link supplies the exact international mile of 1,609.344 metres for
`UnitLength.miles`. The pinned open source Foundation rounds it to 1,609.34 metres.
The distance probe compares millimetres so this difference stays visible.

With a booted iOS simulator, run the following from the repository root to check the reference.

```sh
tests/foundation/record-ios "$SIMULATOR_ID" > "$TMPDIR/FoundationReference.swift"
diff -u tests/gate0/swift/Sources/Gate0/FoundationReference.swift "$TMPDIR/FoundationReference.swift"
```

The checked-in values came from iOS 27.3. Check the Android log for
`GATE foundation-comparison DONE 20/20`. A mismatch prints the actual value and the iOS
value. Check locale data and zone rules before changing the reference.
