# Background URLSession on Android

Use `URLSessionConfiguration.background(withIdentifier:)` with a stable, nonempty identifier. Use a download task or a file upload task, then call `resume()`. The Flutter Android host registers the WorkManager bridge when it loads the Swift library. WorkManager runs transfers with the application context and can run before Flutter or Swift starts.

Projects created by `swf new` start with foreground sessions only. To use
background transfers, set `swiftHostBackgroundTransfers=true` in
`flutter/app/android/gradle.properties` and rebuild the app. Keep it enabled
while transfers are pending. Existing projects that omit this property keep
the bridge when they update the framework.

Setting `swiftHostBackgroundTransfers=false` omits the transfer bridge.
The [task scheduler](system-services.md) follows the same setting unless
you set `swiftHostBackgroundTasks` separately. With both disabled, the
host omits AndroidX WorkManager and Room, including the startup provider,
boot receiver and background service permissions they add. Other plugins
can still include them. Without the bridge, a background session logs a
diagnostic and fails with `URLError.unsupportedURL`. Foreground sessions
continue to use the regular transport.

With the bridge enabled the plugin supplies an R8 consumer rule for the
no-argument constructor of generated Room databases. AndroidX Startup
opens WorkManager's database before Flutter starts. Keeping only the
class name can leave a release build unable to launch. Apps do not need
to copy this rule or turn off shrinking.

```swift
let settings = URLSessionConfiguration.background(withIdentifier: "media-transfer")
let session = URLSession(configuration: settings, delegate: delegate, delegateQueue: nil)
session.downloadTask(with: request).resume()
```

Keep the session and its delegate while the app is running. Recreate the session with the same identifier to recover pending tasks and callbacks after the process restarts. Use only one live session for an identifier. `getAllTasks` returns the original task IDs and includes tasks waiting for WorkManager constraints. IDs are unique within the app's transfer ledger.

The ledger assigns positive IDs. A task rejected before insertion gets a negative ID unique within
the live session. Its delegate can match the failure or cancellation to the original task. These
local failures have no WorkManager job to recover after a restart.

## Transfer policy

- Downloads use GET or HEAD. Uploads use a staged file and POST, PUT, DELETE or OPTIONS. The worker uses the TLS and cleartext policy of the Android app, with any Authorization or Cookie fields explicitly set in the request. A transfer that requires a live authentication decision fails. Custom protocol handlers, live challenges, cookie-jar updates and app-supplied server trust are available only through their foreground APIs.
- A download can follow up to five same-origin redirects. An upload fails on a redirect, since the first destination may have already accepted the body. Cross-origin redirects fail before a request can reach the new origin.
- The worker stages at most 256 MiB per upload or download. An upload response body can be up to 8 MiB. It checks byte limits while streaming, including responses without Content-Length. An upload has an immutable private copy before the work is queued.
- WorkManager waits for network and battery constraints. Discretionary transfers also require charging and an unmetered network. With cellular access disabled, the worker checks the selected transport and refuses cellular or an opaque VPN route.
- A worker attempt is limited to nine minutes and can end earlier when Android stops it. A download can retry up to four attempts. The worker resumes at a durable offset only when the server returns the matching strong ETag and a complete validated range; otherwise it restarts the GET. An upload with an ambiguous outcome completes with a connection error. Reconcile any server-side result before asking the app to issue a new upload.
- Call `cancel()` to retire a task. Call `invalidateAndCancel()` when signing out of the account that owns a session identifier. The ledger retires that session generation before stopping its work. A new session with the same name gets a new generation. Suspension of an active upload ends it with a connection error for the same reason as an interrupted upload.

## Results and recovery

Progress checkpoints and encrypted request and response metadata live in app-private, no-backup storage. WorkManager receives an opaque job identifier. A worker checks the ledger before claiming an attempt and before publishing a result. Publication uses a prepared record and an atomic rename. The next worker can finish publishing across an interruption without sending another HTTP request.

When the app reopens the named session, pending delegate events run on its delegate queue. Each delivery gets a private copy. Android can deny hard links even inside app storage. Allow enough free space for the result and its copy until acknowledgement. In `didFinishDownloadingTo`, copy or move the file before returning. An async download returns a temporary copy that the caller owns. The host acknowledges the result after its callback. Process death between callback and acknowledgement can replay the callback; use the session identifier and task ID to make handling idempotent. Completion-handler closures are process-local. Use a session delegate to receive results across a process restart.

Background data tasks, in-memory uploads and raw stream or WebSocket tasks fail with an unsupported-URL error. Reopen the app and attach the named session to receive Swift callbacks. A force-stop prevents work until Android allows the app to run again. Clearing app data or uninstalling removes its ledger.

## Checks

`tests/foundation/check-no-link` checks ID assignment on Linux. On Android, Gate 0 creates two
rejected tasks before resuming one and cancelling the other. The download check verifies both
delegate errors by task ID before starting a real transfer.

Gate 0's `cold=background` checks a download and an upload. Each must reach the local server once. Expect `GATE background DONE 2/2`. The full `http-policy` case uses loopback to check durable task enumeration, pre-start cancellation, download and file upload with progress. On a phone, separately interrupt the worker during transfer and result publication. Reopen the session, reboot, force-stop and switch networks. Check stable IDs, cancellation, safe range restart, playback of a pending completion and the absence of repeated uploads. Keep the app's normal loopback and network security policy in production.

[Persistent work](https://developer.android.com/develop/background-work/background-tasks/persistent) describes Android's scheduling and force-stop behavior.
