# Foundation behavior on Android

## File coordination and bookmarks

`NSFileCoordinator.ReadingOptions.forUploading` gives the accessor a temporary copy of a file or a ZIP containing a directory's contents. ZIP entries include nested and empty directories and UTF-8 filenames. The ZIP uses the Stored method and supports up to 65,534 entries and just under 4 GiB. Symlinks inside the directory, special files and unsupported reading options produce an error. Copy or move the snapshot inside the accessor to keep it beyond the callback. File coordination still runs in the current process, with the same concurrency limits as ordinary filesystem reads.

`startAccessingSecurityScopedResource()` checks a local path's existing read permissions and returns `false` for a missing file. Android document providers manage access to their own URIs. Local bookmarks store an absolute path and require the item to exist at creation and resolution. A missing bookmarked item sets the stale flag and throws. Security-scoped, relative and resource-enriched bookmarks throw `CocoaError.featureUnsupported`.

## Backup exclusion

Place files that must stay out of Android system backup in `URL.androidNoBackupDirectory` (available through `import FlutterBackend`). Setting `URLResourceValues.isExcludedFromBackup` to `true` for an item there succeeds and a fresh resource read returns `true`. The platform's directory policy protects the contents and applies to files written after setting the value. Requests for any other path or for clearing the exclusion throw `CocoaError.featureUnsupported`. Apps that choose other directories can define their own Android backup rules.

## Defaults and clocks

`UserDefaults.didChangeNotification` posts for changes made by `set(_:forKey:)` and `removeObject(forKey:)` to standard or suite defaults. The notification uses the mutated instance as its object and is posted on the thread that performed the change. It covers writes in the running process. The host's Android link tools wrap the four Foundation entry points used for this and backup exclusion in the pinned Swift SDK. Run the Foundation gate when upgrading the SDK.

Android clock, time zone and day changes reach Swift through the Flutter host's main-queue drain. `UIApplication.significantTimeChangeNotification` uses `UIApplication.shared` as its object. A local date change also posts `.NSCalendarDayChanged`. The host checks the current date when an activity returns to the foreground, covering an app that was asleep at midnight.

## Item providers and text selection

`NSItemProvider` looks for the exact registered item type and then checks `UTType` conformance. The async and callback versions of `loadItem` return a URL, text or data and propagate loading errors. Nonempty decoding options return an unsupported error. When loading a file representation, copy or move the temporary file within the callback to retain it. For a file-backed provider, the filename extension determines the file type.

`textSelection(.enabled)` reports `textSelection` through the unsupported API banner and log.

## Android gate

With the Gate 0 APK installed on a phone, launch the Foundation scene.

```sh
adb shell am start -S -n dev.gate.gate0/.MainActivity --es cold foundation
```

Look for `GATE foundation DONE 15/15` and the `textSelection` report. While the scene is open, change the system clock and move across midnight, then return to the app. Look for `GATE foundation-clock DONE 2/2`. The device gate exercises Foundation calls from the app module. Verify a real system backup and restore separately to confirm the platform excludes the no-backup directory.
