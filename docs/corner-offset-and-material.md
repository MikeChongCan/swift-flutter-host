# Container corners and material surfaces

`containerCornerOffset(_:sizeToFit:)` moves a view away from the overlapping corners of its nearest explicit rounded container. Select the logical edges to consider. In each axis it uses the larger requested overlap. `sizeToFit` proposes the remaining width and height to the child and keeps the original allocation in the parent.

`GeometryProxy.containerCornerInsets` provides the same per-corner horizontal and vertical clearances. The host uses circular arc geometry with the declared corner radius and the view’s placement, including logical leading and trailing in right-to-left layouts. Hardware and window-control corner metadata is unavailable. Without an explicit rounded container the modifier leaves the layout in place and reports the missing data.

`materialActiveAppearance` sets the activity of materials in a view or on an individual `Material`. Automatic bar and window materials follow window activity and the scene phase. Other materials use their active appearance by default. Active and inactive appearances use different surface tints and strengths.

Flutter shape fills with a `Material` style blur the [current backdrop](viewport-effects.md#glass-surfaces) under a flat tint, clipped to the fill. Strokes and isolated or unsupported render paths use the resolved tint and report when the backdrop cannot be sampled. A mask uses the tint's alpha.

Shape and Canvas paths support hard pixel edges with `antialiased: false`. Impeller thresholds a separate coverage mask so translucent paint keeps its original opacity. If the shader is unavailable or the clipped capture exceeds 4,096 pixels per side, the host reports the limit and uses its direct path rasterizer.

## Clip edges and winding

`clipShape(_:style:)` uses the supplied fill rule for the visible outline and hit testing. A hole made with even-odd winding stays open after a resize. `clipped(antialiased:)` and `cornerRadius(_:antialiased:)` also preserve the edge setting.

A rectangular hard clip uses a scissor rectangle. For other hard edges Impeller uses the coverage mask for each clipped picture, separate from the opacity of the drawing inside. This keeps translucent children translucent. As with paths, a capture larger than 4,096 pixels per side reports and falls back to the native clip. Embedded controls have their own Flutter clip. Impeller can still smooth a native widget edge and the host reports that limitation. Older backends report unsupported clip styles.
