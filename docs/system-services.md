# System services

These system services work through Flutter and the native host code in `Sources/CHost/` and `flutter/android/`. Each service has clear limits; anything not supported is reported (see [How unsupported API shows itself](unsupported-api.md)).

## Summary

| Service | Swift API | Android | Windows |
|---|---|---|---|
| Clipboard | `UIPasteboard.general.string` | Plain text only; only while focused | Plain text only |
| Open links | `openURL`, `Link`, `UIApplication.shared.open` | Yes, including `openSettingsURLString` | Registered URL schemes; no `openSettingsURLString` |
| Receive links | `onOpenURL` | Flutter deep links | Forward a registered protocol launch to the host |
| Haptics | `sensoryFeedback`, `UIFeedbackGenerator` | Yes (notification haptics on Android 11+) | Not supported (reported) |
| Photo picker | `PhotosPicker`, `.photosPicker(...)` | System photo picker (document picker fallback) | Native file open dialog |
| File preview | `.quickLookPreview(_:)` | External app via read-only `ContentProvider` | External app via ShellExecute (programs blocked) |
| Screen reader announcements | `AccessibilityNotification.Announcement`, `UIAccessibility.post` | Via Flutter `SemanticsService` | Via Flutter `SemanticsService` |
| Scheduled work | `BGTaskScheduler` | WorkManager, including a cold process | Unavailable |
| Background transfers | Named `URLSession` | WorkManager downloads and file uploads | Unavailable |

## Keyboard frame on Android

Before laying out a changed bottom keyboard inset, the Flutter host posts
`UIResponder.keyboardWillChangeFrameNotification` on the main actor. The object
is the window’s `UIScreen`. The begin and end frame keys hold rectangles in the
same logical points as `screen.bounds`. A hidden keyboard has zero height at the
bottom edge. The frame excludes any extra toolbar added by the app. It describes
the bottom overlap that Flutter reports for this surface. Floating keyboard
geometry and the platform animation curve are unavailable from those insets.

## Time zone

Android and [Windows](windows-limits.md#time-zones) ship Unicode time zone rules from the same [pin](../flutter/android/src/main/assets/swift-host-tz/pin.properties), currently 2026f. Android uses the phone’s zone name and takes the phone’s rules only if all four files are readable and their version is newer. A missing or damaged set falls back to the packaged rules. The host logs differences between the phone and Swift.

When the system zone changes, the host updates the SwiftUI environment and posts `NSSystemTimeZoneDidChange`. Create a fresh `Calendar` or `DateFormatter` to pick up the change. An explicit `NSTimeZone.default` wins unless it equals the previous system default. When CoreFoundation cannot load a name, the host logs the limitation and uses today’s offset for default calendars and formatters. This loses seasonal and historical changes.

To update the minimum, run `tools/time-zones --update VERSION ICU_DATA_COMMIT` with a release and full Unicode icu-data revision, then rebuild the framework and apps. Rule changes take effect in a new process.

## Clipboard

- **API:** `UIPasteboard.general.string` (get and set).
- **Android:** uses `ClipboardManager`. Reads plain text (or a non-`content:` URI as text). Setting `nil` calls `clearPrimaryClip()`. Android returns no clipboard text while the app does not have focus.
- **Windows:** uses Win32 `CF_UNICODETEXT` through a hidden message-only window, retrying up to 5 times if another program holds the clipboard. Setting `nil` empties the clipboard.
- **Limits:** only text (`String`, `URL`, `AttributedString`, `NSAttributedString`) goes to other apps. Writing any other type reports `pasteboard, write anything but text`.

## Opening links

- **API:** SwiftUI `openURL` environment action, `Link`, `UIApplication.shared.open(_:options:completionHandler:)`, and `UIApplication.openSettingsURLString`.
- **Android:** launches `Intent.ACTION_VIEW` with a normalized scheme. `UIApplication.openSettingsURLString` (`app-settings:`) opens the app's settings screen (`ACTION_APPLICATION_DETAILS_SETTINGS`).
- **Windows:** checks `HKEY_CLASSES_ROOT\<scheme>\URL Protocol` first, then calls `ShellExecuteExW` (`open`) on a background thread and invokes the completion handler on the main queue. `app-settings:` is **not** supported on Windows and reports `UIApplication.openSettingsURLString`.
- **Limits:**
  - The URL must have a scheme longer than one character (single-letter schemes are rejected so Windows drive paths cannot be run).
  - `file:` URLs are refused and reported (`openURL of a file`); use `.quickLookPreview(_:)` for local files.
  - If no app handles the scheme, the completion handler receives `false` and an error is logged (without printing the URL).

## Receiving links

Attach `onOpenURL` to a view that is present when the link arrives. The host passes the full URL, including the query and fragment, to the live handlers. At launch it waits for the first graph update. Validate the scheme, host and path before acting on a link.

On Android, enable Flutter's built-in deep linking on the app's activity and add a filter for the links it owns. For example, this filter accepts `demo://items/42`.

```xml
<meta-data android:name="flutter_deeplinking_enabled" android:value="true" />
<intent-filter>
    <action android:name="android.intent.action.VIEW" />
    <category android:name="android.intent.category.DEFAULT" />
    <category android:name="android.intent.category.BROWSABLE" />
    <data android:scheme="demo" android:host="items" />
</intent-filter>
```

For HTTPS links, use a verified Android App Link and publish the matching Digital Asset Links file. A standalone `SwiftView` takes the initial route and subsequent Flutter route updates that contain a scheme. An embedding with its own router should forward incoming URLs to `host.openURL(uri.toString())` once.

On Android, call `SwiftHostBinding.ensureInitialized()` before asynchronous
startup work. The binding keeps incoming routes until a standalone view mounts.
When Android recreates a saved task, Flutter can supply the original launch
route again. The host ignores that route and delivers new pushes in order after
restoring the scene. Opening the same URL twice gives two calls. Leave Flutter
deep linking enabled and let Flutter handle `onNewIntent` for links.

Incoming shares, shortcut taps and notification responses wait for the first
window update. A headless worker cannot drain them.

On Android, tapping a notification or any of its action buttons brings the
app to the foreground. An action without `.foreground` reports this limitation
when you register its category. The notification activity stores the answer
before it brings the existing task forward or starts the app's launcher
activity. Install the notification center delegate during launch. It receives
the original action identifier after the window is ready. If the app has no
launcher activity and no active task, the host logs the launch failure and
keeps the answer until a window opens.

Android can recreate the separate browser callback activity too. A callback belongs only to a live web
authentication session. If the process died, the app must start a new session.

On Windows, register the application's protocol in the package manifest or installer. Pass the activation URI to Dart on launch and forward later activations to the running instance. Call `host.openURL(uri.toString())` on the UI isolate after `SwiftHost.attach`. The host does not register a protocol or start a second instance on its own.

## Navigation bars on phones

Inside a navigation stack, apply `.toolbar(.hidden, for: .navigationBar)` or
`.toolbarVisibility(.hidden, for: .navigationBar)` to the page that draws its
own header. This removes the title, Back button, other top items and their
reserved height for that page. The bottom bar and system Back still work.
Use `.navigationBarBackButtonHidden()` to hide just the Back button.

## Appearance and keyboard

`preferredColorScheme` and `PreferredColorSchemeKey` set the scheme for the same phone presentation. An outer choice overrides the subtree. Among siblings, the first explicit choice wins. A parent page keeps its preference during a push. Only the selected tab contributes a preference, and a sheet can pick its own scheme. The window follows the system when the preference clears. The status bar uses the color behind it. Fields use the scheme of their own presentation for keyboard appearance and placeholder colors.

`submitLabel` selects the IME action for a single-line field. Flutter maps Done, Go, Send, Search, Return and Next. The IME decides the displayed text. Join, Route, Continue and multiline labels are reported. The existing `onSubmit` action still handles submission.

Hardware keys go to the focused view's `onKeyPress` handlers first. An unhandled key down can activate a button's `keyboardShortcut` in the front presentation. Flutter then checks enabled buttons and toggles in scene `commands`, including nested menus. These commands read the focused view's current values. A sheet permits scene shortcuts with Command, Control or Option. Alerts, menus and full-screen presentations block them. Plain typing stays with the focused editor. Shortcut localization and focus rings are reported where requested.

On Android and Windows, Control maps to Command and Meta maps to Control. Holding and releasing modifiers also drives `onModifierKeysChanged` without a focused control. The host clears held modifiers when the scene becomes inactive. On the wire, key interest on node zero covers the window. A hardware key event with scalar −1 carries only the modifier flags.

Focus events from SwiftUI text fields and editors drive the UIKit begin/end editing notifications. During editing, the window contains a `UITextField` (including secure fields) or `UITextView` (editors) with `isFirstResponder` set. The ending notification still identifies that input and its window. The host retains responsibility for rendering, editing and focus requests. The notifications carry no text.

## Accessibility details

Flutter receives `accessibilityInputLabels` as spoken hints. It has no separate voice-command alias list. High-priority `accessibilityCustomContent` joins the label and other entries join the hint. The host reports the missing voice aliases and custom-content rotor.

## Haptics

- **API:** SwiftUI `.sensoryFeedback(...)`, `UIImpactFeedbackGenerator`, `UINotificationFeedbackGenerator`, `UISelectionFeedbackGenerator`.
- **Android:** sent to Dart and played with Flutter's `HapticFeedback`. Notification haptics (`success`, `warning`, `error`) require Android 11 (API 30) or newer; on Android 9 and 10 they fall back to impact haptics (`medium` for success/warning, `heavy` for error).
- **Windows:** Flutter provides no haptics on Windows. Calling haptics reports `sensoryFeedback`.
- **Limits:**
  - `soft` maps to `light`; `rigid` maps to `heavy`.
  - Android uses a short vibration for fractional impact intensity when the motor has amplitude control and haptics are enabled. Otherwise the backend reports the unsupported intensity and uses the standard impact. Zero requests no vibration. Android has no preparation call and reports `prepare()`.
  - `increase`, `decrease`, `start`, `stop`, and `levelChange` play nothing (as on iOS).

## Photo picker

Use `PhotosPicker` or `.photosPicker(...)` with a `PhotosPickerItem?` for one item, or bind an array and set `maxSelectionCount` for several. `nil` uses the picker limit. Cancel leaves the selected items in the binding. See [PhotosUI and Photos](../engine/docs/PhotosUI.md) for filters and file formats.

Android uses the system photo picker on Android 13+ and on Android 11–12 with SDK extension R 2 or newer. It falls back to the system document picker where needed. The photo picker applies the requested maximum up to its system limit. The document picker can allow several selections but has no count setting. The host reports and rejects a selection above the requested count. Ordered selection requires Android 15 or SDK extension R 12. Where the system cannot number the picks, the host reports it and returns the picker order. Windows opens a native file dialog for one image or video and reports multiple selection requests.

Android grants temporary read access to the selected files. The picker requires no camera or shared library permission, including on Android 13+. Load the item with `loadTransferable(type:)` while the app can access it. It copies the content URI to a temporary file on a worker and deletes the copy when the transfer finishes. Store a copy in app-owned storage if you need it after restart. This choice does not change `PHPhotoLibrary.authorizationStatus(for:)`.

On Android 13+ open `cold=services`, tap **Pick two photos**, and confirm two different small PNG or JPEG images. Confirm the picker does not let you select a third. Tap **Open and cancel** and press Back. The log ends with `GATE photos DONE 2/2`. Run with camera permission denied to verify the two operations are independent. The test app declares no library permissions.

## File preview

- **API:** `.quickLookPreview(_:)`.
- **Android:** registers the file in `dev.swift_host.OpenedFiles`, a non-exported `ContentProvider` (`${applicationId}.swift_host.files`), under a random UUID valid for the current process, and launches `Intent.ACTION_VIEW` with `FLAG_GRANT_READ_URI_PERMISSION`.
- **Windows:** opens the file with `ShellExecuteExW` (default verb) on a background thread. Directories, NTFS alternate data streams, executables, dangerous extensions (`AssocIsDangerous`), Python scripts (`.py`, `.pyw`, `.pyc`, `.pyz`, `.pyzw`), and associations whose command passes `%*` are blocked.
- **Limits:**
  - There is no in-app preview sheet; the file opens in the user's external app.
  - The binding resets to `nil` when the user returns to the app (`scenePhase` becomes `.active`), or immediately if opening fails.
  - Only `file:` URLs are accepted. If `item` is set while the app is not `.active`, opening waits until the app becomes `.active`.

## Screen reader announcements

- **API:** `AccessibilityNotification.Announcement`, `AccessibilityNotification.PageScrolled`, and `UIAccessibility.post(notification: .announcement, argument:)`.
- **Android and Windows:** sent to Dart and spoken through Flutter's `SemanticsService.sendAnnouncement` (`TextDirection.ltr`). If no screen reader is active, nothing happens.
- **Limits:**
  - Android posts `AccessibilityNotification.ScreenChanged` as a window state change on the active activity. Other platforms report this notification as unsupported. `LayoutChanged` still reports on all platforms.
  - `UIAccessibility.isVoiceOverRunning` always returns `false` and reports `UIAccessibility.isVoiceOverRunning`.

## Services not implemented yet

These compile and report themselves when used:

- `revealFile`
- `UIApplication.beginBackgroundTask` (returns an identifier, grants no background time, never calls the expiration handler)
- Calling a `UIKit` service before the first window is attached reports `<API> before the first window`.

## Remote notification registration

An app supplies its native transport through `UIApplication.shared.remoteNotificationRegistration`. Its registration callback returns the provider's opaque token as `Data` or a registration error. UIKit forwards the result to the application's registration delegate. Unregistering invalidates outstanding replies and tells the native transport to unregister.

For a received payload, the app enters Swift on the main thread and calls `UIApplication.receiveRemoteNotification(_:completionHandler:)`. It forwards the existing fetch completion result to the transport. The app supplies its own sender, delivery service, and native background entry point. Without a registration provider, `registerForRemoteNotifications` reports the missing provider and calls the failure delegate.

## HTTP request policies

On Android use the delegate protocols from HostNet, also exported by SwiftUI. Both async and completion-handler implementations can veto a redirect. Gate 0 checks the destination request count and Authorization header count with a loopback server. Custom server trust and certificate fingerprint checks are unavailable at compile time. See [Web requests](http.md) for import rules and byte-stream limits.

## Foundation on Android

Use the Android build tools in this checkout or in the matching prebuilt archive. They link the backup and defaults hooks against the pinned Swift runtime. A file under `URL.androidNoBackupDirectory` is excluded by Android. Setting exclusion on an arbitrary file throws. Folder uploads produce temporary ZIP archives. Consume or copy them inside the coordinator callback.

See [Foundation behavior](foundation-behavior.md) for item loading, bookmarks, notification delivery and limits. With Gate 0 installed, run `adb shell am start -S -n dev.gate.gate0/.MainActivity --es cold foundation`. Check the gate log, then change the device time and cross local midnight to exercise the live broadcasts. Backup restore needs a separate device test.

## Security on Android

Import `Security` for generic passwords, secure random bytes and public-key verification. Android Keystore protects the encryption key. The encrypted store lives in the app's no-backup directory. Access groups are reported and ignored, so account and service pairs must be unique across the app. See [Security](security.md) for lock policies and limits.

Start the Gate 0 services scene twice with `adb shell am start -S -n dev.gate.gate0/.MainActivity --es cold services`. Check for `GATE keychain DONE 19/19` and a reopened marker on the second launch. Device lock and backup restore need separate checks.

## Android imports, directories and logging

SwiftUI re-exports SwiftUIPortability. Targets with only Foundation can add SwiftUIPortability to their implicit imports. It exposes Bionic POSIX calls and the two CoreFoundation functions `CFGetTypeID` and `CFBooleanGetTypeID`. Compare these IDs to distinguish a JSON Boolean from the number 1.

Android's directory handle is an `OpaquePointer`. Use `withDirectoryStream(at:)` for scoped iteration with `readdir`. It closes the stream on return or throw, refuses a symbolic link in the final component and exposes a byte count as `dirent.d_namlen`. Earlier components must already be trusted. Code that explicitly names Darwin's `UnsafeMutablePointer<DIR>` needs an Android handle spelling. `import Darwin` remains Apple-only.

Either `import OSLog` or `import os` exposes the same `Logger`. On Android, output goes to logcat under the tag `Swift`. Release builds omit debug messages and redact private interpolations. Use synthetic inputs for debug runs. For `URLSession.bytes(for:)`, import HostNet or SwiftUI and see [stream behavior](http.md).

Run `adb shell am start -S -n dev.gate.gate0/.MainActivity --es cold services` with Gate 0 installed. Check `GATE portability DONE 3/3` and the separate `Swift` logcat entry for the portability category. The phone checks Bionic's entry layout, symlink refusal, JSON type identity and log routing.

## Scheduled work on Android

In a project created by `swf new`, set `swiftHostBackgroundTasks=true` in `flutter/app/android/gradle.properties` and rebuild the app. This enables WorkManager for scheduled tasks even when background transfers are disabled. Without an explicit setting, tasks follow `swiftHostBackgroundTransfers`. Projects that set neither property include both bridges. If the task bridge is omitted, submission throws `BGTaskScheduler.Error.unavailable`.

Import `BackgroundTasks`. Register each identifier once during app launch, for example in the application delegate's `didFinishLaunchingWithOptions`. Registration must happen before the first view appears. Android can start the app for a job with no activity or window. A handler registered only in `onAppear` would be missing on that launch.

```swift
let scheduler = BGTaskScheduler.shared
scheduler.register(forTaskWithIdentifier: "refresh", using: .main) { task in
    let work = Task {
        do {
            try await refresh()
            task.setTaskCompleted(success: true)
        } catch {
            task.setTaskCompleted(success: false)
        }
    }
    task.expirationHandler = { work.cancel() }
}
let request = BGAppRefreshTaskRequest(identifier: "refresh")
request.earliestBeginDate = Date(timeIntervalSinceNow: 900)
try await scheduler.submitTaskRequest(request)
```

Use `submit(_:)` for synchronous submission, which can wait for WorkManager's database. The asynchronous form above takes a snapshot before submitting. A second pending request with the same identifier replaces the first. A running job may enqueue its successor. The scheduler accepts one pending app refresh request and up to ten pending processing requests. Use `pendingTaskRequests()`, `cancel(taskRequestWithIdentifier:)` and `cancelAllTaskRequests()` for the pending requests.

`earliestBeginDate` is a lower bound. WorkManager chooses the actual start time. A `BGProcessingTaskRequest` can require connectivity or external power. The latter maps to Android's charging constraint. The host allows up to 30 seconds for refresh and nine minutes for processing. Android can stop work sooner. Finish each task once and release its resources on expiration. A system process kill can prevent an expiration callback and cause a new attempt. Save progress before irreversible steps and make repeated execution safe. A force-stop prevents work until Android allows the app to run again.

The worker reuses an attached Swift session. If there is none, it starts a Dart isolate that loads the app and runs its launch registration without a window. Main queue work runs through the same Dart calls as a visible session. The worker closes only the engine it started. Standard projects use the library in `dev.swift_host.library`, setup function `app_setup` and scene zero. A custom host can set the application metadata `dev.swift_host.backgroundSetup` and `dev.swift_host.backgroundScene` for a different setup function or scene number.

To check delivery, run Gate 0 with `cold=background-task`. Wait for the replacement, cancellation and refresh results, then `GATE B7 info queued`. Send the activity to the background and end its process without force-stopping the app. Leave the app closed. After a minimum delay of 45 seconds a processing request should start in a different process with zero windows. Check for `GATE B7 DONE 4/4`.

## Background transfers

Use a named `URLSessionConfiguration.background(withIdentifier:)` for downloads and uploads from files on Android. Recreate the session with the same identifier to recover callbacks. See [background URLSession](background-transfers.md) for supported requests, recovery, cancellation and WorkManager limits.

## Android sharing

See [drag and drop and incoming Android shares](drag-and-drop.md) for receiving files, text and links.

`ShareLink` and `UIActivityViewController` open the system chooser. Present the controller directly or in a representable. Strings, links and the message form newline-separated text. The subject goes to EXTRA_SUBJECT. Receiving apps decide which fields to show. File URLs and encoded images go through the same read-only provider as preview. Keep the source files until the chooser completes. Android streams a snapshot in the app cache, so the recipient can start reading after the completion handler removes a temporary file. Each snapshot has its own read grant and original filename. It expires after 24 hours, may be evicted earlier under storage pressure and is cleaned up on the next share. The callback identifies the selected Android component. It cannot prove delivery. Back returns false without an error. Chooser actions without a component (such as Copy on some versions) are indistinguishable from cancellation. Custom activities, preview customization and exclusions are reported.

On an installed gate0 build run `adb shell am start -S -n dev.gate.gate0/.MainActivity --es cold activities`. Follow the button labels and check `GATE activities` in logcat. Inspect subject, text and both attachments in the receiver without sending anything.

## Android documents

`fileImporter` and `UIDocumentPickerViewController(forOpeningContentTypes:asCopy:)` open the system document picker. Choose several files or one folder. When the panel closes, the host clears the presentation binding or dismisses the controller. Cancel invokes the cancellation handler or delegate. After a selection, the host copies the files to private cache on a worker thread. A second picker can open while the first selection is still copying. Each selection keeps its own order. Separate requests can finish in either order.

Android imports include the contents of a selected folder. Choose small folders. Android can evict cached copies. A later import removes finished batches older than a day. Move data you need to keep. Android reports open-in-place requests because edits do not sync back. There is no persistent grant. Unknown MIME filters and panel options are reported.

Document imports, incoming shares, drops and photo loads share four active copy slots. The photo picker has two separate slots for metadata so it can return a selection while large files are copying. Each queue admits waiting requests in arrival order. Cancelling a waiting request removes it before it opens a file.

The idle clock starts when a worker begins the request. Time in the queue does not count. A provider has 60 seconds for a query or open and 60 seconds between reads that return bytes. A transfer can continue for any length of time while it makes progress. A stalled read fails the whole batch. The host requests cancellation, closes the input and discards the partial files. A close error on the input after the last byte does not invalidate a complete copy. Output errors still fail the operation.

A timed-out request gives up its slot even if the provider ignores cancellation. The host discards late results. Each queue has enough spare threads to replace one full group of stalled workers. Only when all eight copy threads or all four metadata threads are stuck after cancellation does that queue log an error and fail waiting and new requests. It can accept work again when a thread returns.

`fileExporter` writes a local file first, then streams it to the provider. The completion URL is a content URI. Several documents use a selected directory. A provider failure can leave an empty or partial destination. The host removes staging files on return. The activities page checks the picker responses. Open the exported note separately and verify “Gate note”.

## Browser sign-in on Android

Add the engine product `AuthenticationServices` for non-Apple builds. `ASWebAuthenticationSession` starts one HTTP or HTTPS address in a browser that supports Custom Tabs. Back and `cancel()` give `canceledLogin`. Returning through the launcher also cancels once if the existing activity clears the tab with `singleTask` or `CLEAR_TOP`. A matching callback already in progress keeps its result. Configuration changes preserve a pending request. A second session, invalid start address or missing browser returns false. The system picks the window. The host reports requests for an ephemeral session because the browser may keep its cookies. Sign in with Apple itself stays with the app.

Put the following activity inside the app manifest's application element. Replace the scheme with the app's own scheme. Do not duplicate the filter on the Flutter activity.

```xml
<activity android:name="dev.swift_host.WebCallback" android:exported="true">
    <intent-filter>
        <action android:name="android.intent.action.VIEW" />
        <category android:name="android.intent.category.DEFAULT" />
        <category android:name="android.intent.category.BROWSABLE" />
        <data android:scheme="demo" />
    </intent-filter>
</activity>
```

For `.https(host:path:)`, put `android:autoVerify="true"` on the filter and specify `android:scheme="https"`, `android:host` and `android:path` on data. Publish Digital Asset Links. Only the exact path and host on the default HTTPS port match. Always check the returned state in the app. The activities page serves a local test link on loopback port 39177. Try Return and Back separately.

## Android camera

`UIImagePickerController` with `.camera` uses the system camera app. If the app declares CAMERA, the host requests it when necessary. Denial reports the reason and calls the cancel delegate. Without that declaration, Android delegates capture without giving the host camera access. The camera receives a temporary writable URI. The host revokes it on return and deletes the file after reading it. The full image retains JPEG orientation. Editing and other media types are reported.

`AVCaptureDevice` uses the camera directly. Declare `android.permission.CAMERA` in the app manifest. Without it, authorization is `.restricted` and a request returns false with a diagnostic. A user denial gives `.denied`. The photo picker uses its own URI grants.

On the activities page try denial, grant and Back. Take both portrait and landscape pictures. Check the preview, dimensions and orientation, then inspect the share preview.

## Large content and launcher actions

At accessibility text sizes, hold a control with `accessibilityShowsLargeContentViewer()` to see its content in a larger overlay. Use the trailing closure for a custom preview. Release to hide it. The overlay belongs to the control, so an ancestor can clip it. There is no sliding between adjacent controls.

On Android, setting `UIApplication.shared.shortcutItems` publishes dynamic shortcuts. Clearing it removes this bridge's actions. Titles and subtitles go to Android. System image icons are reported. Launcher limits and rate limits can reject an update. A tap goes to the window scene delegate or, without one, the application delegate. A cold launch also delivers through `performActionFor` after the window opens. It does not populate connection options.

On the activities page hold the label, compare the two taps and add Sample. Go Home, hold the app icon and tap Sample. Check the shortcut result and remove Sample. Visual checks and vibration still need a person.

Check incoming links both at cold start and with the activities page open. Use the first command for cold start and the second while the page is open and in front. Each delivery logs `GATE activities incoming-link PASS`. After completing the other steps on the same page, the log ends with `GATE activities DONE 13/13`.

```bash
adb shell am start -S -a android.intent.action.VIEW -d "'gate-view://resume?step=17#next'" -p dev.gate.gate0 --es cold activities
adb shell am start --activity-single-top -a android.intent.action.VIEW -d "'gate-view://resume?step=17#next'" -p dev.gate.gate0
```

## Restoring a scene

Use `@SceneStorage` for a short draft, a selected tab, or a navigation path made
of Codable values. Keys are shared within one view graph. On Android the host
copies changed values to the activity at the end of each call from Dart. Android
saves the snapshot with the task. Reopening that task from Recents after process
death restores it before the first frame. A retained engine keeps its more recent
state across rotation. A fresh task starts with the declared defaults.

The activity snapshot is limited to 128 KiB, including keys and encoding overhead.
A larger snapshot clears the previous one and reports the size limit. Unsupported
values and unreadable snapshots are reported. Store large documents separately.
Do not put passwords or credentials in activity state. Ordinary `@State` is
transient. Removing the task, clearing storage or force-stopping the app can
discard saved state.

For the Android `restore` scene, tap Prepare restoration and check Item 42. Go
Home, let Android kill the background process, and reopen the task from Recents.
Check for Item 42, Saved draft and `GATE restore DONE 1/1`. Rotation in the
same process cannot pass this check.

To check new entries on a phone, start Gate 0 with a fresh MAIN launcher
intent and `--es cold restore-entries`. Wait for `GATE entries-prepare DONE 2/2`.
After each step go Home, wait for the activity to stop, end only the background
process and verify that it has exited. Leave the task in Recents.

1. Open `gate-view://a` with VIEW on the main activity. Expect
   `GATE entries-link-a DONE 2/2` and Page a.
2. Open `gate-view://b` the same way. The gate checks Page b, rotates the phone
   window and recreates the activity. Wait for both `GATE entries-link-b DONE 4/4`
   and `GATE entries-recreate DONE 2/2` before going Home.
3. Start from the launcher icon. Expect Page b with zero deliveries and
   `GATE entries-launcher DONE 2/2`.

Each restored start checks its previous page and process ID. The recreation
step requires the same process. The other restored starts require a new one.

## Android app and scene lifecycle

A root view can use `@UIApplicationDelegateAdaptor` even when the host creates the view directly. The delegate receives the launch calls once, before the first window connects. A new activity that keeps the same Flutter engine keeps that window. Another Swift session disconnects the old window.

Each hosted window is the key window of its own connected scene. A disconnected scene leaves `UIApplication.connectedScenes` immediately and has no key window, even if the app still holds its window object.

When a session ends, its window can no longer open a link, present a picker, change the clipboard or move accessibility focus. The host discards late choices and treats a late browser reply as cancellation. A file write already in progress still receives its result so a move can finish or roll back.

The host maps resumed to `active`, inactive to `inactive`, and hidden, paused or detached to `background`. The SwiftUI environment uses these phases. Configure a `UISceneDelegate` or `UIWindowSceneDelegate` in `application(_:configurationForConnecting:options:)` to receive connection, foreground, active, resignation, background and disconnect callbacks. Without a scene delegate the application delegate receives the app transitions. Observers can use the corresponding `UIApplication` and `UIScene` notifications in either case.

Android can kill a process in the background without a final callback. Save changes when the scene enters the background or earlier. A disconnected window has an unattached scene. An activity configuration change can happen without disconnecting the scene.
