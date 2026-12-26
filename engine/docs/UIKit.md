# UIKit

`import UIKit` off Apple platforms: the parts of UIKit that apps written in SwiftUI for iOS use beside it. `import SwiftUI` gives them too, as
on iOS. It is not a way to run a UIKit app: views and view controllers are not drawn.

The code is in `SwiftUIUIKit`, which also builds on a Mac and is tested there (`SwiftUIUIKitTests`). `UIKit` is the same module under
Apple's name. **`canImport(UIKit)` is true on Android, Linux and Windows for every package in the build.**

What compiles and has no effect is reported: `RenderBackend.reportUnsupported`, or `UnsupportedNotes` for what is no view. **The Flutter backend shows
these reports. The GTK, WinUI and Android backends of the engine do not read them**, so there such a call has no effect without a word.

## Colours

`UIColor` with a light and a dark value, `Color(uiColor:)`, `Color(_:)`, `UITraitCollection.userInterfaceStyle`. The system colours are measured on
iOS 27.3. Different from Apple's:
- Only light and dark count. On iOS some backgrounds are lighter in a sheet in dark mode, and some colours are stronger with higher contrast.
- A `dynamicProvider` is asked once for each style when the colour is made, not each time it is shown.
- Values are clamped to sRGB.

## Images

`UIImage(data:)` reads the size from the file (PNG, JPEG with its orientation, GIF, WebP) and is nil for anything else. `Image(uiImage:)` lets the
backend decode it once; a backend that cannot reports it and keeps the place free. `UIImage(systemName:)` is a symbol with the size zero.

There is no encoder and no drawing: `jpegData` and `cgImage` are nil, `draw(in:)` does nothing, and `UIGraphicsImageRenderer` gives an image
without content in the size asked for. Each is reported. HEIC is not known.

## Services

They go to the backend of the newest window. Before the first window each use is reported. What the Flutter backend does:

| | Android | Windows |
|---|---|---|
| `UIPasteboard.general.string`, `PasteButton` | Works. Text only; Android gives it only to the app in front | Works, text only |
| `UIApplication.open`, `openURL`, `Link` | Works, and says whether an app took the link | The same |
| `openSettingsURLString` | The app's page in the settings | Reported |
| Feedback generators, `sensoryFeedback` | Flutter's effects. Soft plays as light, rigid as heavy; an intensity is reported. Before Android 11 success, warning and error play as an impact | Reported: Flutter has none |
| `UIAccessibility.post`, `AccessibilityNotification.Announcement`, `.PageScrolled` | The screen reader says it | The same |
| `AccessibilityNotification.LayoutChanged`, `.ScreenChanged` | Reported | Reported |

- The pasteboard is read and written directly, not through Flutter's `Clipboard`: that one answers later, and `string` must have its value at once.
- `onCopyCommand`, `copyable` and the like are still reported: Flutter sends no copy command to Swift.
- A link needs a scheme. `file:` is not opened (as on iOS) and reported.
- `increase`, `decrease`, `start`, `stop` and `levelChange` play nothing, as on iOS.

Of the engine's other backends, GTK has no haptics, and GTK and Android do not give the text of the pasteboard at once: `string` is nil.

- `UIAccessibility.isVoiceOverRunning` is always false and reported.
- `UIDevice`: the name and version of the real system. A pad is a window of at least 600 by 600 points.

## Views and view controllers

They are not drawn, but they live as on iOS: `UIViewRepresentable` and `UIViewControllerRepresentable` make them, update them, put them in a
window, give them their size and take them away, and the views hear about it. So a view that only watches its window or its size works. A view that
would show something (a background, a control of UIKit) is reported.

- `UIApplication.connectedScenes` has a `UIWindowScene` with one `UIWindow` for each SwiftUI window. `persistentIdentifier` is new at each start.
- Nothing can be presented: `UIWindow.rootViewController` is nil, `present` does nothing. Both are reported. Use `.sheet`; `dismiss` closes the one
  that shows the controller.
- `UIDocumentPickerViewController` opens the system's file dialog when it appears, as `.fileImporter` does. Cancelled if the backend has none. It closes its sheet
  after the answer.
- `UIImagePickerController`: no source is available. One that is shown all the same is reported and counts as cancelled.
- `UITextField`, `UITextView` are there for the names of their notifications, which are never posted (reported).

Left out, so code that uses it does not compile: gesture recognizers with a selector (Swift has no selectors off Apple platforms), Auto Layout, layers, bar
button items, `UILabel`, `UIImageView`, hinges.

## Application

`@UIApplicationDelegateAdaptor` makes the delegate; it hears of the launch after `App.init` and of each window (`configurationForConnecting`).
The classes of the delegate and of a scene's delegate must be `final` (or have a `required init()`), and only the methods of the protocols are on the main
actor: mark other members `@MainActor` where they need it. Reported,
because the system does not do its part here:
- `shortcutItems`: there are no quick actions, so `performActionFor` is never called.
- `registerForRemoteNotifications`: the delegate hears that it failed.
- `beginBackgroundTask`: gives a number, but no time in the background.
- `significantTimeChangeNotification`: never posted.
