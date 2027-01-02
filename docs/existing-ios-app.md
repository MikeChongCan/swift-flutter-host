# An existing iOS app

The goal of this project is about 90% shared Swift code across Apple platforms, Android, and Windows ([VISION.md](../VISION.md)). Apple builds keep using Apple's SwiftUI; Android and Windows build the same Swift view code against this framework.

## What to share

Put your models, state, business logic, and SwiftUI views in one or more Swift packages.

- Your Xcode project imports those packages and compiles them with Apple's SwiftUI.
- Your Android and Windows build compiles the same packages into a dynamic library loaded by a Flutter host app.

## Android bridge package

Start with the [Android workspace](get-started-android.mdoc#build-a-small-app-with-the-prebuilt-archive).
Keep the iPhone app entry point, signing and Xcode project on the Apple side.
The example uses a shared Swift package with one target, `AppViews`, whose
`RootView` and initializer are public. Keep `import SwiftUI` in those views.

1. For a first build, copy the package's `Sources/AppViews` into
   `swift/Sources/AppViews`. Keep dependencies and Swift language mode consistent
   with the original package. Put the Android entry point in
   `swift/Sources/MobileBridge/Exports.swift`. The SDK owns the module name
   `Android`. Using it for the bridge can cause a circular dependency with
   `Foundation`.
2. Use this `swift/Package.swift` with the v0.4.1 archive. The Android build
   includes the package's string catalog automatically. If there are no
   resources, omit `resources` and `defaultLocalization`. If your app still
   passes catalog bytes from Dart, [remove the old workaround](string-catalogs.md#moving-a-catalog-from-v030).

```swift title="Package.swift"
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Mobile",
    defaultLocalization: "en",
    products: [.library(name: "myapp", type: .dynamic, targets: ["MobileBridge"])],
    targets: [
        .target(name: "AppViews", resources: [.copy("Resources/Localizable.xcstrings")]),
        .target(name: "MobileBridge", dependencies: ["AppViews"])
    ]
)
```

For a package you maintain in place, use a local package dependency instead
of copying sources. If the package at `../Shared` exposes the `AppViews`
library, add `dependencies: [.package(path: "../Shared")]` to `Package`,
remove the local `AppViews` target and give `MobileBridge` the dependency
`.product(name: "AppViews", package: "Shared")`. The resource declaration then
belongs to the shared package.

Use the following entry point in `Exports.swift`. The manifest's
`dev.swift_host.library` and Dart's `NativeLibrary.open` both use the product
name `myapp`. Dart looks up `myapp_setup`. The
[Flutter host example](for-ai-agents.md#flutter-host-app-app) also sets
`dev.swift_host.backgroundSetup` to this name so a scheduled task can
start the same code without a window.

```swift
import AppViews
import FlutterBackend
import SwiftUI

@_cdecl("myapp_setup")
public func myapp_setup() {
    MainActor.assumeIsolated {
        Session.makeScene = { _, backend in
            ViewGraph(rootView: RootView(), backend: backend)
        }
    }
}
```

### Images, translations and permissions

Run `framework/tools/image-assets Art app/assets/swift_images` from the
workspace parent if `Art/` contains your `.xcassets` directory. Add the
exported directory to `app/pubspec.yaml` and make Dart's entry point
`Future<void> main() async`. Pass `images: await ImageCatalog.load()`
to `SwiftHost.attach`. See [Pictures and symbols](images-and-symbols.md).

Use `Text("departure", bundle: .module)` for a key supplied by the package.
After a resource edit, rerun `android-swift` and `android-apk`. Check the
[Swift package resources](string-catalogs.md#swift-package-resources) in the APK.
If a second language works in the package alone but the iPhone app stays
in English, check that the app declares the supported languages. For an
app with translations entirely inside packages, check `CFBundleLocalizations`
and `CFBundleAllowMixedLocalizations` in the app's Info.plist.

For local reminders, put the permissions below directly under `<manifest>`
in `app/android/app/src/main/AndroidManifest.xml`. Include the second permission
when the app restores pending reminders after reboot.

```xml
<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
<uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />
```

Request authorization with `UNUserNotificationCenter` when the user enables
reminders. For network requests declare `android.permission.INTERNET` in this
same release manifest. See [Android version requirements](android-versions.md)
for permission prompts and delivery limits.

Run `framework/tools/android-swift swift app` followed by
`framework/tools/android-apk app release`. Check the release on a phone.
Open the list and detail form, edit a record, dismiss the sheet, search for
the edit and relaunch. Check the saved data, an image and a second language.
Test both granting and denying reminder permission separately.

## Keeping `import SwiftUI` unchanged

View files keep `import SwiftUI` as written for iOS. On Android and Windows, the framework's `SwiftUI` umbrella module re-exports:

- `Foundation`, `_SwiftUICore`, `Observation`
- `CoreTransferable`, `UniformTypeIdentifiers`
- `HostNet` on Android, which exposes FoundationNetworking and adapts async delegate policies. On Windows use HostNet for web requests.
- `UIKit` (our stand-in module, matching iOS where `import SwiftUI` makes `UIKit` types visible)

In addition to `SwiftUI`, the prebuilt archives include these modules: `FlutterBackend`, `HostNet`, `Combine`, `CryptoKit`, `SQLite3`, `LocalData`, `LocalDataUI`, `os`, `OSLog`, `Network`, `SwiftData`, `Charts`, `UIKit`, `Photos`, `PhotosUI`, `QuickLook`, and `SwiftUIPortability`.

For new local storage use [LocalData](local-data.md) on every platform. Off Apple platforms, the SwiftData compatibility module stays available for small JSON stores and will get no more features. Existing stores need an explicit export and import to move to SQLite.

Check [API status](API-STATUS.md) to see what compiles today and what Flutter draws without a report.

## Editing a collection

A binding to a mutable collection uses the collection's own indices.
For example, `$contacts[i].name` edits the name at index `i`. When rows can
move or disappear, pass the collection binding to `ForEach` or `List` and
give each row a stable identifier. The row binding then follows its item
across a reorder. A late edit to a removed row cannot overwrite its successor.

If you use `.sheet(item:)` to edit a record, **rebuild with v0.4.1**.
In v0.3.0 and v0.4.0, reopening the same ID could show an old `@State` draft.
Tapping Save could then overwrite a newer edit. With the fix in v0.4.1,
each new visit starts from the current item.

To check the fix, change the title of a test record, save, reopen the same
row and save again without typing. Relaunch and check that the new title
remains. While the sheet is open, rotating the phone or refreshing the parent
view should preserve unsaved typing.

On a phone, tapping a row in a list with a selection binding selects the row.
In edit mode a `Set` binding lets the user toggle several rows. Only selectable
rows with a matching tag get a selection circle. Entering or leaving edit
mode clears the selection. An automatic button that fills the cell selects
that row while editing. Use a borderless button for a separate action.
Screen readers announce selection on the row title or the full-cell button.
An embedded action keeps its own label and activation.

In a list without a selection binding, tapping a disclosure label or the
space beside it expands or collapses the branch. The trailing chevron
works with either kind of list.

## Editing a tree

`OutlineGroup` accepts a root or a collection. Use `nil` for a leaf and an
empty collection for a branch that can receive children. A hierarchical
`List` can edit those children through a binding.

```swift
struct Folder: Identifiable {
    let id: Int
    var name: String
    var children: [Folder]?
}

struct Folders: View {
    @State private var roots = [
        Folder(id: 1, name: "Books", children: [Folder(id: 2, name: "Poetry")])
    ]

    var body: some View {
        List($roots, children: \.children) { $folder in
            TextField("Name", text: $folder.name)
        }
    }
}
```

For a model without `Identifiable`, pass an explicit key such as
`OutlineGroup(roots, id: \.key, children: \.children) { Text($0.name) }`.
If you wrote the old three-argument generic type explicitly, let Swift
infer it or use `OutlineGroup<Data, ID, Row, Row, DisclosureGroup<Row, OutlineSubgroupChildren>>`.
The inferred initializer calls stay the same.

Inside a table's row builder, use `OutlineGroup(roots, children: \.children)`
to display the hierarchy through the table columns. Supply a `TableRow`
closure to give each item its own context menu. Child row builders run
when their parent expands.

## Receiving publisher values

Use `onReceive` or `SubscriptionView(content:publisher:action:)` with a Combine
publisher whose failure type is `Never`. The action runs on the main actor.
A group subscribes once while it has visible content. Switching publishers
disconnects the previous one and drops any of its queued values. Changing
just the action keeps the subscription, so a current value does not replay
on every view update.

## Navigation stacks

The Flutter host updates horizontal and vertical size classes from the logical window size at launch
and on resize. Widths under 600 are compact. Heights under 480 are compact. Opening the software
keyboard changes the safe area and leaves these classes alone.

Pushing a destination in a mobile navigation stack releases the previous page’s editor and its keyboard.
A field may keep editing across submission and ordinary changes to other views on the same page.

`ScrollViewReader` can locate a target in the outer list even when a row contains its own horizontal
scroll view. Each request uses the first registered scroll view that knows the identifier. If rows
arrive asynchronously, request the scroll after the matching rows enter the list.

In regular-width mobile windows, each visible column of a `NavigationSplitView` draws its own title
and top and bottom toolbar items. The sidebar uses its requested width up to an equal share of the
window. The other two columns split the remaining space evenly unless the content sets a preferred width.

A direct `NavigationLink(destination:label:)` pushes a view without writing a private identifier to the app’s
bound path. This also works above value destinations in a typed collection or a `NavigationPath`. Back pops
the top view first. Replacing the data path programmatically discards the direct views from the old path.

In a floating sheet, the navigation bar shows the sheet material at the top of the list. As rows
scroll behind the title, the bar gains an opaque backing so the heading and actions stay legible.

At the top of a full-page vertical `ScrollView`, a color applied with `.background(Color.blue)`
extends behind a large navigation title. Scrolling restores the bar backing. Use
`.background(Color.blue, ignoresSafeAreaEdges: [])` to keep the fill inside the content area.

On mobile, a sidebar list and its navigation title share the page background. Each section has an inset
card with separators between its rows. A standalone row after a section stays outside that card, even
when the section has no footer. A nil row background uses the card fill. An explicit
`.listRowBackground(Color.clear)` lets the page show through. A filled row next to a clear row
keeps its rounded corners on that edge. Automatic separators stay inside the card. The rows keep
their section margins and spacing, and an explicit visible separator is still drawn.
When a conditional section heading
disappears, the section keeps its ordinary spacing. With a large navigation title, the first
card starts immediately below the title area, even when its rows arrive after the page opens.
An explicit `.listSectionMargins` value replaces the default card margin on that edge.
The list uses section identities and mounted row backgrounds without loading neighbouring offscreen rows.
At the top of a list, measuring new rows above a retained row leaves the scroll offset at zero.
Farther down, measuring rows just above the viewport keeps the visible row in place.
Expandable sidebar sections use the primary label color. Other headings use the secondary label.
With `Section(isExpanded:)`, tapping the title, the space beside it or the chevron toggles the
section. The phone target is at least 44 points high. A button in a custom header keeps its own tap.
Screen readers expose the heading as a button and offer the inner button as a named action.
A visible bottom toolbar reserves ten points below its controls, inside the safe area.

## Form rows

On mobile, segmented pickers use the footnote text style and keep labels on one line. Segments share
the available width equally. Long labels can truncate, so prefer short names in narrow forms.

A menu picker refreshes its selected label when the parent supplies a new selection binding.
This includes a binding whose getter reads an immutable snapshot and whose setter requests an update.

Opening a submenu keeps its parent menu mounted, including in context menus. Back closes the top
submenu. Choosing a button inside the submenu runs its action and closes the menu chain.
Mobile menus show item titles even when the presenting toolbar shows only icons.
An item without an icon starts at the leading inset, even when another item has a leading icon. An explicit
`.labelStyle(.iconOnly)` on a menu item still hides its title.

In a grouped form, `LabeledContent` keeps the leading label and trailing value in separate columns.
A value built with `if let` can disappear without collapsing the label or the surrounding button.
Multiple views from either builder stay together in their own column.

## Platform checks (`#if`)

When a file needs different code on Apple platforms versus Android and Windows:

- Use `#if canImport(Darwin)` for Apple-only code.
- Do **not** use `#if canImport(UIKit)` to detect iOS. This framework provides a `UIKit` module on Android and Windows, so `canImport(UIKit)` is true there too.
- Do **not** use `#if os(iOS)` if the same package also builds on macOS.

## What to replace or add

| Part of an iOS app | On Android and Windows |
|---|---|
| Custom `ToggleStyle` | A style can read `@Environment` values such as Dynamic Type while building its body. Changes at the styled control update the layout. |
| `@main struct MyApp: App` | Flutter owns the process and window. In your Android/Windows bridge target, export a `@_cdecl` setup function that sets `Session.makeScene` to return `ViewGraph(rootView: YourRootView(), backend: backend)`. |
| `URLSession` | Add `-Xfrontend -import-module -Xfrontend HostNet` to your target's Swift settings. If a file imports `SwiftUI` and uses `URLSession`, add one file with `import HostNet; typealias URLSession = HostNet.URLSession`. See [Web requests on Windows](http.md). |
| Third-party SDKs (analytics, payments, crash reports, ads) | Not part of this framework. Create a target with the same module name in your Android/Windows package, implement what you need, and report anything not yet wired with `UnsupportedNotes.shared.add(...)`. See [SDKs of other companies](other-sdks.md) and [addons/PostHog](../addons/PostHog/README.md). |
| `.xcassets` pictures | Export them with `framework/tools/image-assets` from an archive or `tools/image-assets` from a checkout, list the output folder in `pubspec.yaml`, and pass `images: await ImageCatalog.load()` to `SwiftHost.attach`. See [Pictures and symbols](images-and-symbols.md). |
| `UIViewRepresentable` and `UIViewControllerRepresentable` | The [UIKit bridge](uikit-bridge.md) mounts supported controls, layers and subviews, including SwiftUI content in a hosting controller. It preserves coordinators, layout, updates and teardown. Check the bridge guide for unsupported UIKit features. Embedded Flutter widgets (`@FlutterView`) are designed in [Embedded Flutter views](flutter-views.md), not built yet. |
| `NWConnection` TLS and `SecureEnclave` on Android | Need the engine's Java backend, which is not in a Flutter app, so they return errors. Use `URLSession` for HTTPS (see [Prebuilt framework](prebuilt.md)). |
| System services (clipboard, links, haptics, photo picker, file preview) | Work through Flutter and native host hooks, with platform limits documented in [System services](system-services.md). |

## Licences

A published Android or Windows app must ship the licence texts from `LICENSE`, `licenses/`, and `PROVENANCE.md` (and the third-party texts included in the prebuilt archive). See [Prebuilt framework](prebuilt.md) and [PROVENANCE.md](../PROVENANCE.md).
