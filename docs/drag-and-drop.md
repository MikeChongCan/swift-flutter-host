# Drag and drop and incoming Android shares

## Swift views

Press and hold a draggable view, then move to a destination. A stationary hold
still opens its context menu. A custom preview replaces the source image only
during the drag. The preview receives no touches or accessibility focus.
On Android the lift uses the system Touch & hold delay. Moving past touch slop
before that delay lets the normal swipe and scroll recognizers handle the motion.

```swift
VStack {
    ForEach(inbox, id: \.self) { value in
        Text(value).draggable(containerItemID: value)
    }
    Text("Archive")
        .dropDestination(for: String.self) { values, session in
            if session.localSession != nil {
                inbox.removeAll { values.contains($0) }
            }
            archive.insert(contentsOf: values, at: 0)
        }
}
.dragContainer(for: String.self, itemID: \.self) { $0 }
.dragContainerSelection(selection)
.dragConfiguration(.init(allowMove: true, allowCopy: false))
```

Use distinct item IDs. The container receives the selected IDs in order if the
lifted item is among them. Otherwise it receives only the lifted ID. A namespace
separates nested containers. A move between sections belongs in the model
update of the receiving closure. The engine does not delete the originals.

`onDrag`, `onDrop`, `DropDelegate` and both typed `dropDestination` forms use the
same session. Coordinates are local to the destination. The innermost enabled
destination that takes an offered type gets the hover. The delegate validates
the offer and may propose a copy, a move, cancellation or refusal. Only an
allowed copy or move can finish. `onDropSessionUpdated` reports entry, updates,
exit, the end operation and completion of the data transfer. `onDragSessionUpdated`
reports the source and its item IDs. A canceled drag cannot commit later.
A source offers copy by default. For a move, opt in with `allowMove`.
A destination can use `dropConfiguration` to choose an allowed operation
and accept a prefix of the selection. The source receives the accepted IDs
on successful completion. Alias and delete requests report unsupported.
See [local controls](local-transfer-controls.md) for reordering, spring
loading and screen reader actions.

## Other apps on Android

When the drag moves beyond touch slop, the Android host can take over with a
native drag shadow and `ClipData`. The original providers stay available to a
local destination. A move-only drag stays local. Another app can receive text,
a link or read access to a file. Only representations with visibility `.all`
can be exported. Team, group and process-only representations stay in the app.
Android does not share Apple's team or app group identity. A provider can offer
several representations. Android receives one compatible representation per
exported item. A failed handoff is reported and the Flutter drag can continue.

Android supplies MIME types before a drop. At that time a different app's
bytes and item count are unavailable. The session describes one offer per MIME
type until the drop supplies the actual providers. The Android listener uses
the latest hover answer. After release it holds the read grant while copying
the files on an I/O thread. Swift checks the destination again before delivery.
A failed copy rejects the group. An Android sender can already have received
a drop acknowledgement when a later copy fails.

Use `NSItemProvider` with type identifiers or `UTType`. A file representation
loaded as a copy is temporary. Copy or move it before returning from the
completion handler. An in-place request receives the original only when both
the registration and the loader permit access. An imported Android grant
refers to a private copy. Changes to that copy do not edit the sender's file.

## Receive the Android share sheet

The app opts in on its launcher activity. Declare only the types the app reads.

```xml
<intent-filter>
    <action android:name="android.intent.action.SEND" />
    <action android:name="android.intent.action.SEND_MULTIPLE" />
    <category android:name="android.intent.category.DEFAULT" />
    <data android:mimeType="text/*" />
    <data android:mimeType="image/*" />
</intent-filter>
```

```swift
.onContinueUserActivity("dev.swift_host.share") { activity in
    let subject = activity.title
    let items = activity.userInfo?["items"] as? [NSItemProvider] ?? []
    let texts = activity.userInfo?["text"] as? [String] ?? []
    let urls = activity.userInfo?["urls"] as? [URL] ?? []
    // Copy any files the app needs to keep.
}
```

Delivery waits for the first view to appear. A matching activity handler gets
the complete share. Otherwise `onOpenURL` gets the private file URLs and single
HTTP or HTTPS links. Plain text requires the activity handler. This activity
type is local to the bridge. Other handoff activities still report the missing
host event. The launcher may start a new activity or deliver a new intent to
the current activity, according to the app's launch mode. Recreating the same
activity does not replay the launch share.

For outgoing shares, the document picker and file export, see
[System services](system-services.md).

## Checks

Run `tests/gate0/check-transfers.sh` with Swift and Flutter on Linux. It loads
the Gate 0 library into the Flutter tester on the OS main thread. It checks a
cold share, a selection transfer with Android hold timing, a canceled preview
and an incoming clip.
`tests/tools/android_transfers_test.sh` checks the Java clip parser, read
failure and stale hover replies with a test provider.

On Android open Gate 0 with `cold=transfers`. Drag One onto Four and check the
order One, Two, Four. Hold the preview and check for Lifted note. In split
screen drag the note into another app, then drag text or a file onto Drop here.
Share two test files to Gate 0 from the Android chooser. Each received operation
reports `GATE transfer DONE 1/1` on success. Debug builds also report the hold
delay and whether the source and destination accepted the drag. The Linux
tests do not exercise the system drag window, URI grants or the chooser.
