# Logic in Swift

**SwiftUI interface.** Write your logic in Swift and call it directly from your views.
With [swift-flutter-host](../README.md), the views and logic run in one Swift program.
Flutter draws the interface on Android and Windows. You need no extra package.

**Dart or TypeScript interface.** Use [swift-bridgegen in `bridge/`](../bridge/README.md#quick-start).
Mark the Swift functions and types you want to share with `@BridgeExport`.
The generator writes bindings for [Flutter, Bun, Node.js and Electrobun](../bridge/docs/hosts.md).
