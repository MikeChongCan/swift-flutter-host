# Back navigation and restoration on Android

A standalone SwiftView advertises whether it can handle Back. The deepest
visible navigation stack in the front presentation gets the first chance.
A sheet, menu or custom back handler cannot pop a page covered by it. At the
root, Android owns Back. A SwiftView inside a Flutter route uses that route's
PopScope.

On Android 14 or newer, enable the back callback on the main activity with
`android:enableOnBackInvokedCallback="true"`. With gesture navigation, the top
page follows a swipe from either physical edge. The previous page comes into
view. Cancelling restores the position. Only a commit changes the path. A
changed path, a new presentation or leaving the active scene cancels the preview. A button or an
action without a page preview still uses the ordinary Back callback. Reduce
Motion keeps the pages in place until the commit.

With no system gesture inset, swipe inward from the leading 24 points to pop
one level. A navigation controller's gesture delegate can veto the swipe.
Row swipe actions leave the leading strip free.

## Process death

Keep the small values that identify a scene, such as the navigation path
and an unfinished field, in `@SceneStorage`. A graph has its own store.
The Android activity saves the latest encoded snapshot with its instance
state and supplies it to a new graph for the same scene. Ordinary `@State`
does not survive process death. Use a file or database for large data or
anything needed after a force stop, task removal, or clearing the app's data.

For a typed path, store the array of Codable values. For a mixed
`NavigationPath`, save its optional `codable` representation and reopen it
with `NavigationPath(saved)`. A non-Codable element makes the representation
nil. Register a `navigationDestination(for:)` for each stored type. Use
module-level types with stable names and encodings. Local and private types
can have different runtime names in another process. When a type or its
encoding changes, migrate the saved representation or start a new path.

Set `android:launchMode="singleTop"` on the Flutter launcher activity. When
that activity is at the top of its retained task, Android opens the same activity
record even if the original launch came from a link or a test intent. After the
process dies Android can recreate that record with its saved state. If the
activity overrides `onNewIntent`, call `super.onNewIntent(intent)` so links and
shares reach the running host. The callback has the new intent. `getIntent()`
still gives the original launch intent unless an override replaces it. [Android tasks and launch modes](https://developer.android.com/guide/components/activities/tasks-and-back-stack)

To check this on a test phone, start a fresh Gate 0 with the string extra `cold=restore`.
Tap **Prepare restoration**. Send the app to the background, let Android
end the background process, then tap the app's launcher icon. The first page
must show **Item 42** and **Saved draft**. Require `GATE restore DONE 1/1`
before any Back or Recents action. Repeat from a fresh setup and reopen from
Recents to check both paths. The gate compares process identifiers so a rotation
or a return to a live process cannot pass the check.

Run Gate 0 with `cold=session2` to check deliberate engine replacement. The
replacement must still log `attach` for its new engine before `end` for the old
one. Also check a warm link and a launcher shortcut. [Gate 0 links and shortcuts](system-services.md#large-content-and-launcher-actions)
