# Parity with Apple's SwiftUI

Behaviour and update counts are checked against **real SwiftUI**, not against our expectations.

## How it works

1. `Parity/Scenarios/*.swift` contains scenarios: a root view plus scripted model mutations. The
   directory is symlinked into two targets:
   * `AppleParityScenarios` in the `AppleSwiftUI/` package — compiled against Apple's SwiftUI,
   * `ParityScenarios` — compiled against this SwiftUI.
   Files just `import SwiftUI`: each target's package decides which framework that is, so
   **the same source** runs on both, unchanged. The Apple targets need their own package: SwiftPM
   puts all modules of a build on one search path ahead of the SDK, so next to this package's
   `SwiftUI` module their `import SwiftUI` would resolve to it.
2. View code reports work through `Probe`:
   * `let _ = Probe.body("Name")` inside `body` → `body.Name`,
   * `.probeLayout("name")` wraps a view in a transparent `Layout` that counts
     `layout.name.sizeThatFits` / `layout.name.place` (the only way to observe layout inside
     Apple's SwiftUI).
3. `swift run --package-path AppleSwiftUI parity-recorder` hosts each scenario in an
   `NSHostingView` (400×600, offscreen), applies each step, pumps the run loop, and writes
   `Parity/Golden/swiftui-golden.json`.
4. `ParityTests` runs the same scenarios on the headless backend and compares:
   * `body.*` must be **equal** (fewer = a missed update, more = wasted work),
   * `layout.*` must be **≤** SwiftUI's (SwiftUI is allowed to do less layout work).

`PARITY_REPORT=1 swift test --filter ParityTests` prints a side-by-side table.

## iOS layout (Gate 5)

The Gate 5 fixture records 30 SwiftUI screens on iOS. Each screen runs in ten viewport profiles that cover phone, landscape, tablet, split window and fold cover/open sizes, plus right-to-left layout and accessibility text size 2. The recorder embeds each viewport in an iPad simulator with the matching UIKit size classes. The fold profiles represent window dimensions.

1. On a Mac, boot an iPad simulator with `simslim boot <udid>`.
2. From the repository root, run `super-build slot -- tests/gate5/ios/record.sh <udid>`. The recorder writes `tests/gate5/ios-layout.json`.
3. On Linux with Swift and Flutter installed, run `tests/gate5/check.sh`. It builds the Swift library and mounts the same screens in `SwiftView` with the bundled font. The test resizes each live graph through all ten profiles. Each marked rectangle must have the same identity and be within 2 pt for x, y, width and height.

The Flutter session derives the horizontal size class from its viewport width (compact below 600 logical pixels) and the vertical class from its height (compact below 480). Both update when the viewport changes. Stacks, grids and custom layouts place subviews using leading-to-trailing coordinates. The engine converts those positions to physical frames using the container's layout direction. `LayoutSubviews.layoutDirection` reports that direction during measurement and placement.

Dynamic Type uses the point size and baseline distance for each phone text style. The text, symbol and field layouts share that font resolution. A custom font with `relativeTo:` scales by the selected style's baseline distance.

## Adding a scenario

1. Add views/models and a `ParityScenario` to `Parity/Scenarios/Scenarios.swift`
   (only API both frameworks have; `Layout` methods must stay nonisolated).
2. Add its name to `scenarioNames` in `Tests/ParityTests/ParityTests.swift`.
3. `swift run --package-path AppleSwiftUI parity-recorder` (re-record on new macOS releases,
   commit the JSON).
4. `swift test --filter ParityTests`.

## Findings so far (macOS 27.0.1)

* Body counts of all 12 scenarios match exactly.
* Apple SwiftUI keeps overlay *content* changes inside the overlay (plus one re-placement of the
  primary view), but re-lays out the whole enclosing stack for: background content changes,
  structural changes inside an overlay (`if` in the overlay builder), fixed-frame content changes
  and color-only changes. SwiftUI confines all of these (0 layout events outside).
* `objectWillChange` with an unchanged value (`b = b`) still re-evaluates every observer.

## The reference app

`Sources/ReferenceApp` (`swift run --package-path AppleSwiftUI ReferenceApp`) is a large SwiftUI
app covering state, observation, layout, custom layouts, overlays, identity, lists/navigation,
forms, environment, animation, preferences, text, presentations, async and a 1000-row performance
lab, with a live body-evaluation panel. `swift run ReferenceApp2` runs the same sources, unchanged, on this SwiftUI. Next: promote
each screen's interactions into parity scenarios.
