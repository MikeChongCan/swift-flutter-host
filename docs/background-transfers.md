# Background URLSession on Android

Design only. Keep `URLSessionConfiguration.background(withIdentifier:)` unavailable until the host can recover a transfer without Dart or Swift running. The proposed implementation uses an app-owned Kotlin worker and AndroidX WorkManager. A foreground URLSession cannot provide that recovery.

## Contract

| Apple-facing behavior | Android commitment |
|---|---|
| Named session, file upload or download, task enumeration and cancellation | Reopen the same app-private task ledger by session identifier. Assign a stable integer task ID before returning a suspended task. Enumerate from the ledger, including work waiting for constraints. |
| Transfer survives process death | Persist inputs before scheduling unique work. Reconcile unfinished tasks on worker startup and app launch, including after reboot and first unlock. Android can stop and retry an attempt. Force-stop blocks progress until the app can run again. Uninstall or clearing app data removes local recovery state. |
| Scheduling, progress and completion | Request network and power constraints. No deadline or continuous execution guarantee. Report durable byte counts on reattachment. No promise to launch a Flutter UI or run Swift delegates in a dead process. |
| Delegate decisions | Persist an explicit allowed policy before starting. Refuse a transfer requiring live challenges, custom server trust or an unavailable decision. Never assume approval while disconnected. |

## Execution and recovery

1. On resume, stage an immutable upload or reserve a download in private no-backup storage. Commit the session, account generation, task ID, request metadata, byte limit, validators, state and cancellation generation in SQLite. Protect sensitive metadata with Android Keystore. Pass only an opaque row ID to WorkManager. Reconcile a crash between commit and enqueue with unique work and an atomic claim.
2. Use platform HTTPS validation. Check redirects before following, cap hops and strip credentials across origins. Stream to a partial file, enforcing the byte limit even without Content-Length. Resume a download only after validating the range and representation validator. Otherwise restart it. Retry transient failures with bounded backoff. Retry an ambiguous upload only with a server-supported idempotency key or resumable protocol.
3. Cancel by persisting a tombstone before stopping the worker and closing its transport. On sign-out invalidate the account generation first. Recheck both generations before each attempt, file publication and callback. Atomically rename a completed file within its staging directory. Recover an interrupted rename by reconciling the file and ledger. Remove orphaned files after reconciliation.
4. Commit a single terminal result per task. On session reattachment, drain ordered events on the main thread inside a Dart call. Keep the download until its file delegate returns. Acknowledge the event, then release the file and finish the session event batch. Deduplicate by event ID. A crash between callback and acknowledgement can replay that callback, so recipients must handle duplicates.

Use [persistent work](https://developer.android.com/develop/background-work/background-tasks/persistent) for deferrable transfers. [Long-running workers](https://developer.android.com/develop/background-work/background-tasks/persistent/how-to/long-running) need a visible foreground notification and applicable service permissions. Android 16 job quotas can still stop them. Evaluate a user-initiated data transfer job for large, explicitly requested transfers.

## Release checks

On a phone, interrupt each durable transition, kill and restart the process, reboot, force-stop and reopen, switch networks, cancel during publication and sign out during retry. Verify task identity, byte limits, cross-origin refusal, no duplicate server writes, replay-safe completion and cleanup. Test quota exhaustion separately. No runtime support is claimed by this design.
