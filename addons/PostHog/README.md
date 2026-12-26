# PostHog, as an add-on

`import PostHog` on Android and Windows, so that files of an iOS app that use PostHog's SDK compile there unchanged. **It records nothing and
sends nothing.** It is not made by PostHog and has nothing of its code.

It is not part of the framework: no other package here depends on it, and it is not in the prebuilt archives.

| | |
|---|---|
| `PostHogSDK.shared`: `capture`, `identify` | Reported once each, as `PostHogSDK.capture` and `PostHogSDK.identify`. Not before `setup`, not without a token and not after `optOut`: the SDK sends no events then either |
| `setup`, `optIn` | Report what the configuration turns on, for example `PostHogConfig.sessionReplay`. These are on unless the app turns them off, as in the SDK: `captureApplicationLifecycleEvents`, `captureScreenViews`, `preloadFeatureFlags` (also after `optOut`), `surveys` |
| `optOut` | Works until the app ends. The SDK stores it. Here an app that does not set `PostHogConfig.optOut` at its next start gets the reports again; nothing is ever sent |
| `register`, `reset` | No effect and no report: they send no event in the SDK, and there is no user and no property here to forget |
| `PostHogConfig.sessionReplayConfig` | Keeps its values |
| `.postHogMask()` | Gives the view back unchanged, without a report: there is no recording that could show it |

Only these names are there. Code that uses others does not compile.

## Use it

In the `Package.swift` of the app's library for Android and Windows, with the path to this repository:

```swift
dependencies: [.package(path: "<swift-flutter-host>/addons/PostHog")],
targets: [.target(name: "App", dependencies: [.product(name: "PostHog", package: "PostHog")])]
```

**With a prebuilt archive** ([docs/prebuilt.md](../../docs/prebuilt.md)) do not name this package: it would compile the engine a second time. Copy
the folder `Sources/PostHog` into your package's `Sources` and make it a target of its own:

```swift
targets: [.target(name: "PostHog"), .target(name: "App", dependencies: ["PostHog"])]
```

Tried by hand for Android; not yet for Windows.

On Apple's systems use PostHog's own SDK. SwiftPM does not take both in one package, because the modules have the same name.
