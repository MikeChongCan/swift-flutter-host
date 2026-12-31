# Transitions, layout and view tasks

`TupleContent` presents its children as siblings in the builder’s order. A stack lays out each child separately and keeps its local state. Menus, toolbars, commands and charts also read their entries in that order. `EmptyContent` is the empty view.

`EnvironmentalModifier` resolves at the point where the modifier is applied. Changes to its arguments or the surrounding environment update the resolved modifier while the underlying view keeps its state. When applied to a group, it preserves the separate children.

`geometryGroup()` gives the view its own render origin. Moving the group animates that origin, including for a child added halfway through a layout change. Each element of a group in a stack retains its layout identity.

`IdentityTransition`, `OpacityTransition`, `ScaleTransition`, `OffsetTransition`, `MoveTransition`, `SlideTransition`, `PushTransition` and `AsymmetricTransition` work in generic transition code and as erased transitions. Moves resolve against the presented view size. Push fades while entering and leaving through opposite edges.

When Flutter submits the first frame of an insertion, the transition starts together with removals and layout changes in the same animation scope. A removal by itself can start immediately. The first step uses at most one display interval. On a phone push, the previous page stays under the incoming page even after a slow layout. Animations already running keep their original timing.

`BlurReplaceTransition` animates blur, opacity and scale on one surface for the transitioning subtree. In the Flutter renderer, the active endpoint has an 8-point Gaussian blur and the settled endpoint has no filter. The normal scale range is 0.8 to 1.0. The `upUp` removal ends at 1.2. These constants describe this renderer. A backend without compositing reports blur and keeps the other effects. A custom clip combined with transition blur also reports and keeps the clip.

`transaction(_:body:)` changes the transaction for the modifiers applied inside its body. The placeholder restores the outer transaction for the original content. The shorter preference background and overlay forms center their result. `ignoresSafeArea(_:edges:alignment:)` places fixed-size content at the specified alignment in the expanded safe area on phones. Omitting the alignment or passing `nil` centers it.

`GridLayout` uses the same row and column measurements as `Grid`. It accepts `GridRow` children when used through `AnyLayout`. A nil spacing uses the grid's default gap of eight points on that axis.

`Gesture.updating` returns a `GestureStateGesture`. Ending or cancelling the gesture resets its state with the transaction supplied to `GestureState`. A reset closure can choose the transaction using the last gesture value. Optional gesture states can omit the initial nil.

The `task` modifiers use the supplied task name. The two `executorPreference` forms use Swift's task executor for unisolated work. An actor-isolated operation still runs on the declared actor. Changing an identifier or removing the view cancels the previous task, just as it does for ordinary view tasks.
