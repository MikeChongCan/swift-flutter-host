# Glass and safe-area effects

## Glass surfaces

Both `Button("Save") {}.buttonStyle(.glass)` and `.buttonStyle(.glassProminent)` use an interactive capsule and the same live backdrop as `glassEffect`. Prominent buttons add an accent-colored fill for contrast behind the white label. Destructive actions use red. Disabled controls reduce opacity and ignore touches. Disabling a held button releases its pressed state on lift without triggering its action. Use `.glass(.clear)` for a lighter material.

`glassEffect` applies a clipped live Flutter backdrop blur, a translucent material tint and an inset outline. `.clear` samples the backdrop with a lighter blur and tint than `.regular`. `.identity` leaves the content unchanged. An interactive surface highlights its outline while an overlapping button is held. The Flutter material uses these optical effects. Apple-specific refraction and press animations are unavailable.

In light mode, standalone untinted interactive regular glass uses a top highlight and a soft lower shade to keep its edge visible on pale backgrounds. Buttons, grouped surfaces and pressed feedback keep their existing outline.

Setting `environment(\.accessibilityReduceTransparency, true)` gives glass an opaque base behind its tint and outline. Material fills and the default floating sheet background also become opaque and skip the blur. Explicit opacity and custom presentation backgrounds remain under the app's control. The host reads the SwiftUI environment value. It does not infer it from an Android animation setting.

`GlassEffectContainer` scopes grouping. Compatible surfaces with the same `glassEffectUnion` identifier share one path, tint and backdrop filter. Nearby compatible surfaces can also join based on container spacing. Geometry updates recalculate the joint path. The engine compares app identifiers on the Swift side and sends session-local tokens to Flutter.

In an animated update, `glassEffectID` matches the geometry of a replaced surface within its container. `glassEffectTransition(.matchedGeometry)` can also interpolate a new or disappearing surface from a nearby stable surface. `.materialize` fades and scales the material without borrowing a neighbor's shape. `.identity` omits the material transition. These transitions move and scale path geometry. They do not interpolate between unrelated path topologies. Identity, union and transition requests outside a container are reported.

A live backdrop filter that would break an isolated effect reports that limit and uses the local tint and outline. Glass within a moving sheet uses the same presentation offset as the sheet. A live glass surface below a sheet also switches that sheet to the live backdrop path.

## Background extension

`backgroundExtensionEffect()` mirrors a clipped copy of a view into the available top, bottom, left and right container safe areas and blurs the copies. It leaves the original content sharp. A copy follows the view's normal positioning and clipping and has no separate hit-test or accessibility nodes. `backgroundExtensionEffect(isEnabled: false)` leaves the original view and its clipping unchanged.

The safe-area calculation excludes space reserved by the keyboard. Copying requires a Flutter scene raster up to 4096 pixels per axis. Independently composited widgets are reported when they cannot contribute pixels to the mirror.

## Scroll edge styles

`scrollEdgeEffectStyle` and `scrollEdgeEffectHidden` apply per edge to scroll views within the modified hierarchy. Leading and trailing follow the layout direction. An effect draws in the portion of a scrolling viewport under stationary controls or a system safe area. It fades away when there is no scrolling content to move under that edge. `.hard` draws a stronger, straight boundary and `.soft` gradually fades the blurred region. For configured edges, `.automatic` and a `nil` style select the soft effect where an applicable overlap exists.

Blur samples the Flutter scene content of the scroll view. Editors and other separately composited Flutter widgets continue to paint as separate layers. The backend reports this limit when they intersect the affected view hierarchy.

References [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) · [Background extension](https://developer.apple.com/documentation/swiftui/view/backgroundextensioneffect()) · [Scroll edge styles](https://developer.apple.com/documentation/swiftui/scrolledgeeffectstyle)
