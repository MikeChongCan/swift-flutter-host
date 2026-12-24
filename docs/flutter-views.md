# Embedded Flutter views

Status: design, not built, not reviewed. Generator and compile checks come with gate 1, drawing with gate 2, widgets with text with gate 4.

An app can show a widget written in Dart inside its SwiftUI tree. Swift declares it, Dart implements it, and both sides are checked by their compilers.

```swift
struct NoteEditor: FlutterViewRepresentable {
    @Binding var text: String          // both ways
    var isReadOnly: Bool               // Swift to Dart
    var onSubmit: (String) -> Void     // Dart to Swift
}
```

## Generator

One generator reads the Swift declarations with SwiftSyntax and writes **both** sides, so they cannot differ:

- Swift: an extension that lists the properties, encodes each one, sets a binding and calls a closure.
- Dart: `NoteEditorProps` with typed fields. A binding becomes an object with `value` (a `ValueListenable`) and `set(value)`. A closure becomes a typed function. And `abstract interface class FlutterViews { Widget noteEditor(BuildContext context, NoteEditorProps props); }`. The app passes one implementation when it starts.
- A contract hash (names, types, order) in both.

Types that cross: `Bool`, `Int`, `Double`, `String`, `Data`, arrays, dictionaries with `String` keys, optionals, and structs and enums made of these, declared in the same module. The generator reads syntax, not types: a type that it cannot find is an error with file and line.
Encoding is our wire format, by our C interface. No live `@Observable` object crosses: pass a binding to a value in it.

## What must fail to compile

| Mistake | Caught by |
|---|---|
| View declared in Swift, not implemented in Dart | Dart: missing interface method |
| Property renamed, removed or of another type, and used in Dart | Dart: unknown name or wrong type |
| Property type that cannot cross | Generator: error with file and line |
| Old generated files | The build generates again and fails on a difference. At start the hashes are compared too. Debug: red box and banner. Release: log, and that view is refused |

Not caught by a compiler: a property that was **added** and that the Dart widget ignores. Dart has no way to demand that a field is read. The props object records which properties were read; a debug build reports those that never were.

## In the app

- `#if os(iOS)` Apple view `#else` `NoteEditor(text: $text)` `#endif` where the Apple view does not compile elsewhere. **Not** `#if canImport(UIKit)`: our stand-in module named `UIKit` makes that true on Android and Windows.
- `SomeView().flutterView { NoteEditor(text: $text) }` where it does. Apple builds link a small package in which the modifier returns the view itself. The closure is still compiled there, so that package also declares `FlutterViewRepresentable`. Elsewhere the original view is made but never put in the tree.
- A UIKit view without a replacement keeps the red box and the banner.

## Data

1. Swift owns each value.
2. The host reads every property **inside its graph rule, with dependencies**. The engine's `_makePlatformViewHost` does not fit as it is: it calls `update` without dependencies. A test shows that a view that got `$text` is told "a" and never "b" after the app sets it. We add a host function that tracks, with a regression test, and repair the shared one if the test also fails for the other representables.
3. Each property is encoded and compared with the bytes that were sent last. Only properties that differ go into the batch. No `Equatable` is needed.
4. `set` in Dart is a direct call to Swift, like a text edit. Swift notes the bytes that it got as "sent last" before it writes the binding, then reads the binding back. If the binding holds the same, nothing returns: no echo. If the app's setter changed the value, the changed one returns in the same call.
5. `set` during a build, a layout or while a batch is applied is a programming error: an assertion in debug, in release it waits and runs after the batch.
6. Closures go by property number and node id. They are looked up when called, so the newest closure runs. After the view is gone, a call does nothing and is counted.

## Size

A widget cannot be measured by the callback for texts. That callback runs in the middle of Swift's layout; it lays out one paragraph, builds no widget and never calls Swift. A widget would have to be built first, and its code may call Swift. So:

- Default: the view takes the size that Swift proposes, as `UIViewRepresentable` does without an intrinsic size. Where the proposal is open (in a scroll view), it needs one of the next two.
- `sizeThatFits(_:)` in Swift, for sizes that Swift can compute.
- `.measured`: Flutter lays the widget out with Swift's width and an open height and reports its height. Swift uses it in the **next** frame. Before the first report the widget is laid out but not painted, so nothing jumps on screen. A change of height later is one frame late. A widget that reports a new height more than 10 frames in a row is a loop: logged, and the last height stays.
- A widget that has no size of its own (for example a list with an open height) is an error: red box and banner.

## Identity and drawing

- A node id is the identity. The widget has a key made of it, so Dart's `State` lives as long as the Swift view and `dispose` follows its disappearance. A row that a lazy list drops loses its `State`, as SwiftUI drops `@State`.
- It is a child of the one host widget, painted at its node's place among the others, with its clips, transforms and opacity. A sheet covers it for the eye and the finger.
- After a hot restart Swift sends every property again. Dart `State` is gone, as always.

## Widgets with text (gate 4)

A plain `TextField` with its own controller would be a second owner of the text. For a `Binding<String>` the props object offers a `textController` that follows the same rules as our own text field: composing, a write by the app, a value changed by the setter. Using `set` from a text field's `onChanged` is allowed, but the rules during composition then do not hold; the documentation says so.

## Tests

- Gate 1: four small projects, one per row of the table, that must **fail** to build with the expected message, and one that must build.
- Gate 2, on Android and Windows: one widget, value changed from both sides, counted: each change crosses once, no echo; `State` kept over updates and gone after the view; the same in a lazy list; a sheet over the widget; `.measured` in a scroll view.
- Gate 4: Pinyin in an embedded text field with `textController`.
- Lines of widget code and of the `#else` branches count as app-specific in the share number.
