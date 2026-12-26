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
