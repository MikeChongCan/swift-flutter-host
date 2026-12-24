# Embedded Flutter views

Status: design, reviewed once by two reviewers and then changed (see the end). Not built. Generator and compile checks come with gate 1, drawing with gate 2, widgets with text with gate 4.

An app can show a widget written in Dart inside its SwiftUI tree. Swift declares it, Dart implements it, and both compilers check it.

```swift
@FlutterView
struct NoteEditor {
    @Binding var text: String                       // both ways
    var isReadOnly: Bool                            // Swift to Dart
    var onSubmit: @MainActor (String) -> Void       // Dart to Swift
}
```
```dart
abstract interface class FlutterViews {             // generated; the app passes one implementation when it starts
  Widget noteEditor(BuildContext context, {required FlutterBinding<String> text, required bool isReadOnly, required void Function(String) onSubmit});
}
```

## Two parts

- **`@FlutterView`, a Swift macro.** It expands inside the declaration, so it sees private properties and cannot be out of date. It writes the main-actor code that encodes the properties, sets a binding and calls a closure, and a schema with a hash. Each property's type must conform to `FlutterValue`: the Swift compiler decides what may cross, also for types of other modules, type aliases and inferred types.
  `FlutterValue`: `Bool`, `Int`, `Double`, `String`, `Data`, arrays, dictionaries with `String` keys, optionals, and structs and enums marked `@FlutterValue`. No live `@Observable` object: pass a binding to a value in it.
  Refused with a message at the declaration: generic views, closures that return a value, throw or are `async`, property wrappers other than `@Binding`, stored properties without a written type.
- **The Dart generator** reads the same declarations and writes the interface and the value classes (immutable, collections unmodifiable). Names carry the Swift module when two views share a name. It runs in the build, before Dart is compiled.

## What must fail to build

| Mistake | Caught by |
|---|---|
| Type that cannot cross; generic view; closure that is not allowed | Swift compiler, at the declaration |
| View not implemented in Dart | Dart compiler: missing method |
| Property added, removed or renamed | Dart compiler: the method's named parameters no longer match |
| Property of an incompatible type | Dart compiler |
| Old generated Dart | Build step: it generates again and fails on a difference |

Each row and each kind of change has its own failing project with the expected message, and there is one project that must build.
What no compiler catches: Dart code that also accepts the new type (`Int` read as `num`), and an implementation that forwards everything with `noSuchMethod`.
At each attach the hash **per view** is compared, because a hot restart can bring new Dart to an old Swift library. Debug: red box and banner. Release: log, and that view is refused.

## In the app

- `#if canImport(Darwin)` Apple view `#else` `NoteEditor(...)` `#endif` where the Apple view does not compile elsewhere. Not `canImport(UIKit)`: our stand-in module makes that true on Android and Windows. Not `os(iOS)`: a Mac build would get the Flutter view.
- `SomeView().flutterView { NoteEditor(...) }` where it does. The result is `some View` on every platform, so no Apple-only modifier can follow it. Elsewhere the original value is made and not shown.
- Apple builds link a small package without engine, backend or generator. It has the macro's Apple form and the modifier, which returns the original view and never runs the closure. There, `NoteEditor` is **not** a `View`: using it alone on Apple is a compile error, not a crash. The cost on Apple is compile time and this package, nothing at run time.
- A UIKit view without a replacement keeps the red box and the banner.

## Data

1. Swift owns each value.
2. The host reads each property in a graph rule that tracks **both** kinds of storage: graph state and `@Observable` objects (`makeObservedAttribute`). The engine's hook for native views tracks neither in its update: a test shows a view that is told "a" and never "b".
3. Swift keeps per property the bytes that Dart holds. Encoding is always the same for the same value (dictionary keys sorted). Only properties that differ go into the batch.
4. `set` in Dart is one call to Swift, with the same rule as a text edit:
   - The app wrote meanwhile: `set` is refused, the app's value returns.
   - Else the binding is written and read back. The answer is *accepted* or *changed to this value*. "Bytes that Dart holds" is then that value, so nothing comes again with the next batch.
   - The view is gone or the session is another one: *ignored*, counted, and Dart changes nothing.
   Bindings belong to the shown state. The registration ends when the view leaves the **graph**, not when its drawing goes after a removal animation. A binding into a collection checks that its element is still there.
5. Dart gets values by normal rebuilds. `FlutterBinding<T>` is an immutable pair of `value` and `set`. No notifier that someone must dispose, and no listener that runs in the middle of a batch.
6. `set` and closures may be called from event handlers, timers and futures. During a build or a layout they are an error in debug; in release they run after the frame, in order, and are dropped if the view is gone by then.

## Size

A widget cannot be measured by the callback for texts: that runs in the middle of Swift's layout, builds no widget and never calls Swift.

- Default: the view takes the proposal. Stacks also ask with zero, open and infinite sizes; for these it answers its minimum, ideal and maximum, by default 0, 10 and infinite, like Apple's representables. Only when the **final** place has an open side is it an error: banner and log.
- `sizeThatFits` in Swift. It runs again when a property changes, also one that Dart has set. So the version for layout and the version for the wire are two values.
- `.measured(estimate:)`: Flutter lays the widget out with the width that Swift gave and reports its height. The report is a graph input of its own: it names the width it belongs to, and one for an old width is ignored. Swift uses it in the next frame.
  So the first frame uses the estimate and views below **do** move once. The estimate is required, because a list would otherwise make far too many rows. The width must be known.
  A height animation in Flutter is followed one frame late. A loop is a height that comes back to an earlier value again and again at the same width: logged with a banner, the larger one stays until a property or the width changes.
  A widget that takes all height it can get is laid out in a large finite height and reported, not in an infinite one: Flutter cannot recover from that error in the middle of a layout.

## Identity and drawing

- The node id is the widget's key. Dart's `State` lives as long as the Swift view. A row that a lazy list drops loses its `State`, as SwiftUI drops `@State`.
- The widget is a child of the one host widget, at its node's place among the others, with its clips, transforms and opacity. A sheet covers it for the eye and the finger.
- What a widget opens in Flutter's overlay (menu, tooltip, selection handles) would lie above a sheet. Each presented level therefore has its own overlay in the host.

## Widgets with text (gate 4)

A plain `TextField` with its own controller is a second owner of the text. `text.field(...)` gives a controller **and** a focus node, owned by a host widget. Both are needed: the text rules depend on focus. The engine's focused field is then named by node **and** property, because one widget can have two text bindings.
Calling `set` from `onChanged` of a plain text field works, but not during composition. The documentation says so.

## Tests

- Gate 1: the failing projects and the good one. A view with `private` properties, a value type of another module.
- Gate 2, on Android and Windows: value changed from both sides, graph state and `@Observable`; each change crosses once; a `set` that meets an app write; a setter that changes the value; `set` on a deleted row; `State` kept and dropped at the right time, also in a lazy list; a sheet over a widget and over its open menu; `.measured` in a list and with a height animation.
- Gate 4: Pinyin in two text bindings of one widget.
- Widget code and `#else` branches count as app-specific in the share number.

## Changed after the review

Accepted: macro instead of a syntax-only generator for the Swift side; named parameters instead of a props object with notifiers; the refuse and answer rules of `set`; tracking of `@Observable`; the measured size as a graph input, with an estimate; repeated heights instead of ten frames; `canImport(Darwin)`; no `View` conformance on Apple; field named by node and property; overlay per level; a failing project per claim.
Declined: compiling the closure on Apple is not avoided. The owner wants the modifier at the call site, and a closure at a call site is always type-checked.
