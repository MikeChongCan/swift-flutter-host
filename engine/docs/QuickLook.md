# QuickLook

`import QuickLook` off Apple platforms: `.quickLookPreview(_:)` for one file. The code is in `SwiftUIQuickLook`, which also builds on a Mac and is
tested there. As on iOS, `import SwiftUI` does not give it. `canImport(QuickLook)` is true on Android, Linux and Windows for every package in the
build.

There is no preview of our own. The file opens in the app that the user has for it:

| | What happens |
|---|---|
| Flutter backend, Android | The viewer for this kind of file, or Android's question which one. It may read this one file, nothing else |
| Flutter backend, Windows | What a double click does. Not programs and scripts: no kind that Windows counts as dangerous, and none that is registered to run with arguments (as `.jar`), nor Python. Another app from the store that runs its files would not be noticed |
| Elsewhere | Nothing; reported as `quickLookPreview` |

**The binding turns nil when the user is back in the app** (its scene is active again), where iOS does it when the preview is closed. Apps often
delete the file then, so it must not happen earlier. If nothing opens the file, it turns nil at once and the log says so. A file
that comes while the scene is not active opens when it is.

**Different from Apple's:** the file is shown outside of the app, and setting the binding to nil does not close it. On Windows an app that is not
covered or left when the other one opens keeps its binding until it was left once.

Not there, so code that uses it does not compile: `quickLookPreview(_:in:)` for several files, `QLPreviewController`, thumbnails.
