# UIKit views in SwiftUI on Flutter

The UIKit compatibility module on Android and Windows mounts supported UIKit views in the enclosing SwiftUI graph. Flutter draws the resulting shapes, text, images, controls, and scroll content. On Apple platforms, apps continue to use Apple's SwiftUI and UIKit.

`UIViewRepresentable` and `UIViewControllerRepresentable` retain their coordinator for the life of the SwiftUI identity. A representable receives its SwiftUI environment and transaction when it updates. Mutations to the UIKit view tree, including edits made between updates, invalidate drawing and measurement. A representable's `sizeThatFits` takes precedence over default measurement. UIKit window attachment, layout, and teardown follow the mounted view's lifetime.

The bridge supports these surfaces:

- `UIView` subviews use frame placement, common autoresizing masks, and anchor constraints. Constraints support priorities, dimensional multipliers, inequalities, intrinsic sizes, layout margins, and safe-area guides. Unsatisfiable required constraints are reported.
- `CALayer` supports solid backgrounds, sublayers, circular corners, borders, clipping, opacity, and shadows cast by solid backgrounds. Registered Flutter textures are retained through the existing texture path.
- `UILabel` and `UIImageView` draw through SwiftUI's text and image renderer. `UIButton` uses the SwiftUI button action and menu presentation. `UITextField` and `UITextView` use the Flutter text input, and their delegate and control callbacks receive accepted changes and editing events.
- `UIScrollView` uses the same scroll surface as SwiftUI. `UIStackView` measures and positions its arranged subviews. `UIGestureRecognizerRepresentable` and view-attached recognizers receive Flutter's pointer events. The bridge supports single-pointer taps, pans and long presses, and the two-pointer pinch on hosts that supply it.
- `UIHostingController` and `UIHostingConfiguration` mount their SwiftUI content in the same graph, including state, environment, measurement, and interactions. An attached controller can present another UIKit or hosting controller through the graph's sheet or full-screen presentation. A hosting configuration supplies a reusable content view with margins, a minimum size, and a background.

This is a compatibility layer for application-owned view trees. It reports unsupported storyboard and nib loading, custom Core Animation rendering, attributed UILabel styles, gesture failure dependencies, and UIKit-specific scrolling physics when those APIs are used. UIKit collection and table controllers, native navigation bars, UIKit-specific modal styles, and full UIKit text-input traits are outside the supported surface. UIKit hosting uses an active SwiftUI window for rendering and text measurement. Apple-only services remain on their existing platform paths.
