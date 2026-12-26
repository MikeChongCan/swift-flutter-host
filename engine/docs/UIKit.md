# UIKit

`import UIKit` off Apple platforms: the parts of UIKit that apps written in SwiftUI for iOS use beside it. `import SwiftUI` gives them too, as
on iOS. It is not a way to run a UIKit app: views and view controllers are not drawn.

The code is in `SwiftUIUIKit`, which also builds on a Mac and is tested there (`SwiftUIUIKitTests`). `UIKit` is the same module under
Apple's name. **`canImport(UIKit)` is true on Android, Linux and Windows for every package in the build.**

What compiles and has no effect says so: `RenderBackend.reportUnsupported`, or `UnsupportedNotes` for what is no view.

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

They go to the backend of the newest window, which carries them out or reports them. Before the first window they are reported.

- `UIPasteboard.general.string`, `UIApplication.open`, and the three feedback generators (they play what `sensoryFeedback` plays).
- `UIAccessibility.post(notification: .announcement, …)`. `isVoiceOverRunning` is always false and reported.
- `UIDevice`: the name and version of the real system. A pad is a window of at least 600 by 600 points.
- `openSettingsURLString` cannot be opened and is reported.

## Views and view controllers

They are not drawn, but they live as on iOS: `UIViewRepresentable` and `UIViewControllerRepresentable` make them, update them, put them in a
window, give them their size and take them away, and the views hear about it. So a view that only watches its window or its size works. A view that
would show something (a background, a control of UIKit) is reported.

- `UIApplication.connectedScenes` has a `UIWindowScene` with one `UIWindow` for each SwiftUI window. `persistentIdentifier` is new at each start.
- Nothing can be presented: `UIWindow.rootViewController` is nil, `present` does nothing. Both are reported. Use `.sheet`.
- `UIDocumentPickerViewController` opens the system's file dialog when it appears, as `.fileImporter` does. Cancelled if the backend has none.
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
