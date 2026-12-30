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
changed path or a new presentation invalidates the preview. A button or an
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

To check this on a test phone, open Gate 0 with the string extra `cold=restore`.
Tap **Prepare restoration**. Send the app to the background, let Android
end the background process, then open its task from Recents. Require
`GATE restore DONE 1/1`. Checking the process identifier prevents a rotation
or a return to a live process from passing the check.
