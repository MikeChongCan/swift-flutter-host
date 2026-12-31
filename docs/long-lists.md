# Long lists

A lazy list keeps an identity and size index for its data. A lookup indexes the requested prefix in growing batches, so the first screen can skip hashing distant positions. On array updates, `ForEach` reads the current IDs and reuses the position index if the IDs remain unique and in the same order. Rows still read their current values. The first position still wins if an identity occurs twice. The list builds rows in the visible part and keeps a limited cache of retired row graphs. State declared on a row follows that row's identity while it remains in the data.

Both `List` and `LazyVStack` can defer a fixed set of `ForEach` siblings, such as a button followed by a divider. For plain tuples the index keeps the ordered item IDs and the number of siblings per item. It derives individual slot IDs and row factories as the viewport requests them. Each sibling keeps its own position and state during animated edits. The item stays alive while any sibling is visible. A button resolves its style when the control appears. A leading `AnyView`, a group with optional children or a conditional can contribute a different number of rows for each item, including zero. The list resolves those rows individually.

When a conditional switches branches, it also releases the list mappings for the previous branch. For example, a modifier on a group containing two alternative lists can stay mounted while the contents change. Edits within the active branch still reach the same rows.

A distant jump uses estimated sizes for rows that the list has yet to measure. As those rows enter the viewport, the list uses their measured size. A jump with an explicit `scrollTo` anchor keeps the named row on that anchor as layout resolves. When a row enters above an overlapping row during a scroll, the viewport adjusts by the change in measured size. Flutter continues the drag or fling through the adjustment.

`LazyVGrid` and `LazyHGrid` build complete lines intersecting a scroll view on the grid's axis when the cross-axis offer is finite. The same grid tracks set the cell proposals for fixed, flexible and adaptive items. Resizing recomputes the tracks and line measurements while cells keep their own `ForEach` identity. `ScrollViewReader` can jump to an offscreen cell from its estimated line and refine the anchor once the cell is laid out. Section headers and footers occupy their own full line. Grids with negative spacing or an unbounded cross-axis offer use eager layout. Grids outside a scroll view on their axis also use eager layout.

Move and delete callbacks get offsets in their `ForEach` data. A selection `tag` can use a different value from the data identifier.

## Editing bound rows

`List($items, editActions: .all)` and `ForEach($items, editActions: [.move, .delete])` edit the bound collection. Use `.moveDisabled` or `.deleteDisabled` to protect individual rows. An explicit `onMove` or `onDelete` replaces that action and leaves the other one in place.

Keep the row identifier stable when editing. A field binding follows the identifier through insertions and moves. If the row disappears during an edit, its binding retains the last value it read and ignores late writes. The row now occupying that index stays unchanged.

## Gate 3

Start the Gate 0 Android app with the intent extra `cold=list`. It shows 10,000 uneven rows, checks the first, middle and last anchors on the frames after each jump, and checks the visible area during scrolling and 160 jumps. It sends touch events through Flutter to scroll, swipe and reorder. The log includes the peak live rows and scene nodes and ends with `GATE G3 DONE`. Every check must pass. [Android gate](../tests/gate0/app/lib/long_list.dart)

Start the release app with `cold=sheet` to record three openings of the same form. `sheet-no-date` removes the date picker. `sheet-plain` shows a single text view. The log records time in Swift, text measurement, wire application, Flutter build and raster work, and total frame span. Compare the frame that first contains the sheet across builds with the same mode. [Release sheet profile](../tests/gate0/app/lib/sheet_profile.dart)

Match the first frame with a numeric `y` to the Flutter frame number. The timing fields are in microseconds. `native` includes the time spent in text callbacks. `apply` measures the Dart work to update the scene. Both occur inside `build` when the button action runs from the frame callback. `span` also includes waiting and raster time. Report the first opening separately from reopens. Repeating the test in fresh processes distinguishes the cost of loading types and date formats from the cost of rebuilding the form.

On a phone, the first form window uses the estimated row height until it has measured rows. Rows without interaction traits skip their gesture wrappers. Date labels reuse formatters while the locale and calendar stay the same. The graph reads stored modifier fields directly when their offsets are available. It prepares comparison functions from type metadata in the background. Comparing view values, running view code and updating the graph still happen on the UI thread. Include the first edit when checking changes to initial setup.

## Scroll position

For a transcript that opens at the latest message, set `.defaultScrollAnchor(.bottom)`. If the user is reading earlier messages, an append keeps that position. A user already at the bottom follows new messages. To center a short transcript instead, add `.defaultScrollAnchor(.center, for: .alignment)`. The roles `.initialOffset`, `.alignment` and `.sizeChanges` are independent. Passing `nil` for a role turns off the general anchor for that role.

Set `Transaction.scrollContentOffsetAdjustmentBehavior` to `.disabled` to skip automatic adjustments for a size change or for newly measured rows above the viewport. The offset still has to fit inside the content. A transaction's `scrollTargetAnchor` overrides the anchor on a bound scroll position. An explicit anchor on a reader's `scrollTo` takes precedence.

A custom `ScrollTargetBehavior` can use the axes and environment in `properties(context:)`. Setting `limitsScrolls` caps the projected motion after release at one viewport per axis before `updateTarget` runs. The drag itself stays unrestricted. Use `AnyScrollTargetBehavior` to switch between behaviors at runtime. An erased view-aligned behavior still uses the frames of its target views.
