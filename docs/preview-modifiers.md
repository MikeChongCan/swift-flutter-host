# Preview modifiers

A `PreviewModifier` can prepare an asynchronous shared context and use it to wrap a preview view. Create a `PreviewContextStore` for a group of previews and call `preview(traits:content:)` with `.modifier(...)` traits. Mount the returned view through an ordinary SwiftUI window or test host. The store shares successful context creation by modifier type for its lifetime. Context creation errors propagate to the caller and can be retried.

Flutter has no Xcode preview canvas. The framework emits a compiler warning for `#Preview` declarations in the Flutter build. Apple targets that use Apple's SwiftUI continue to use Xcode's preview host.
