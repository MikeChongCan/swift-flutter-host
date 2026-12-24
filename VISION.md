# Vision

One SwiftUI code base for Apple platforms, Android and Windows.

1. **SwiftUI to Flutter, nothing else.** On Android and Windows, Flutter draws the app. There is no Compose, WinUI, GTK or other native UI backend.
   Reason: Flutter runs more stably and more predictably on both platforms, and one renderer is one set of bugs.
2. **About 90% shared code** for real apps. View files keep `import SwiftUI` and stay unchanged where possible. Apple builds keep using Apple's SwiftUI.
   Reason: an app that must be rewritten per platform gains nothing from this project.
3. **Never silent.** If something does not work at runtime, a debug build shows it in the UI: which API, which view, which file and line if possible.
   A release build logs it and shows no banner. Reason: an API that is accepted and does nothing looks like a bug in the app, and nobody can find it.
