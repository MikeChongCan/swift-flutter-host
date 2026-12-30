# Named shape styles and views

Use `.fill` for translucent overlays. Its hierarchical levels change the overlay strength. `.link` uses the semantic link color, and `.selection` follows the accent on phone layouts and the window and focus state on desktop layouts. `.windowBackground` follows the standard window surface. Desktop wallpaper tint and a custom background supplied directly by the Flutter host are unavailable to this style.

`HierarchicalShapeStyleModifier` preserves the underlying paint. For example, `LinearGradient(...).secondary` reduces stop opacity while keeping the gradient. Each shape can declare a fill, stroke, or separator role, and the drawing view passes that role to style resolution.

`FillShapeView`, `StrokeShapeView`, and `StrokeBorderShapeView` render a shape over an optional background view. A `ShapeView` exposes its shape for further fill and stroke operations. Each chained operation paints over the previous one. `strokeBorder` first insets an `InsettableShape` by half the stroke width. Flutter uses its existing even-odd fill path. Disabling edge antialiasing and an inner shadow combined with an even-odd fill report renderer limitations.

`OffsetShape`, `RotatedShape`, `ScaledShape`, and `TransformedShape` change the underlying path and can be used wherever a `Shape` is accepted. Offset, angle, scale, and anchor values participate in shape animation. The affine wrapper animates the underlying shape and uses the supplied affine transform.

`RoundedRectangularShape.corners(in:)` exposes the logical corner styles for a proposed size. Capsules and circles report the maximum possible radius when the size is unknown. `ConcentricRectangle` can use the corner radii of the nearest rounded view supplied by `containerShape`. It computes each corner from the parent radius and the two inward edge distances, and honors a minimum radius. A missing rounded container falls back to the supplied minimum and reports the missing geometry when drawn as a view.
