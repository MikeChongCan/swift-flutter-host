# Animatable macros

Annotate a value-type view, shape or modifier with `@Animatable` to synthesize its `animatableData`. The animation graph uses those values to evaluate a view's body and a shape's path at each sampled time. The generated vector preserves declaration order and uses each property's own `AnimatableData`, including multi-component values such as points and sizes. `AnimatableValues` also supports direct elementwise vector arithmetic. [Apple's macro reference](https://developer.apple.com/documentation/swiftui/animatable())

The macro reads mutable stored instance properties with an explicit type, an inferred floating-point literal, or a supported scalar or geometry constructor. A property must conform to `Animatable` and have value semantics for snapshots. `@AnimatableIgnored` excludes values such as labels, toggles and reference objects. Known SwiftUI dynamic properties, computed properties, constants, static properties and lazy fields are excluded. An existing `animatableData` witness takes precedence. [Apple's exclusion marker](https://developer.apple.com/documentation/swiftui/animatableignored())

Use an explicit witness for conditional fields or custom interpolation. Synthesis requires a struct with at least one eligible property. Class and enum declarations receive a compiler diagnostic.
