# SDKs of other companies

An iOS app often imports the SDK of another company: analytics, payments, crash reports. Most of them have no version for Swift on
Android and Windows, so `import TheirSDK` does not compile there. **The app brings that module itself; it is not a part of this framework.** You know which of its
functions you need, and which SDK or web service of that company is right on each system.

In the Swift package that you build for Android and Windows, make a target with the same name as the SDK's module:

```swift
// Package.swift
targets: [
    .target(name: "TheirSDK"),
    .target(name: "App", dependencies: ["TheirSDK"]),
]
```

```swift
// Sources/TheirSDK/TheirSDK.swift
import SwiftUI

public final class TheirSDK: Sendable {
    public static let shared = TheirSDK()

    public func track(_ event: String) {
        // Your code: a request with URLSession, or a call of the company's SDK for this system through C.
        // As long as there is none, say so. The Flutter backend shows each name once.
        UnsupportedNotes.shared.add("TheirSDK.track")
    }
}
```

- Give the names that your app uses the same signatures as in the SDK. Then the app's files stay unchanged.
- Do not leave a function empty without a report: a payment or an event that silently does nothing is hard to find.
- This works with the sources and with the [prebuilt archive](prebuilt.md), because the module is a target of your own package.
- The app for Apple's systems keeps the company's SDK. Do not name both in one package: SwiftPM takes only one module of a name.

[addons/PostHog](../addons/PostHog/README.md) is a complete example. It will stay the only one here.
