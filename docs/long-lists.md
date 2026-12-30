# Long lists

A lazy list keeps an identity and size index for its data. It builds rows in the visible part and keeps a limited cache of retired row graphs. State declared on a row follows that row's identity while it remains in the data.

A `ForEach` can defer a fixed set of siblings, such as a button followed by a divider. They keep separate positions and state. The item stays alive while any sibling is visible. A button resolves its style when the control appears. Sections and variable-length branches still determine their rows individually.

A distant jump uses estimated sizes for rows that the list has yet to measure. As those rows enter the viewport, the list uses their measured size. A jump with an explicit `scrollTo` anchor keeps the named row on that anchor as layout resolves. When a row enters above an overlapping row during a scroll, the viewport adjusts by the change in measured size. Flutter continues the drag or fling through the adjustment.

Move and delete callbacks get offsets in their `ForEach` data. A selection `tag` can use a different value from the data identifier.

## Gate 3

Start the Gate 0 Android app with the intent extra `cold=list`. It shows 10,000 uneven rows, checks the first, middle and last anchors on the frames after each jump, and checks the visible area during scrolling and 160 jumps. It sends touch events through Flutter to scroll, swipe and reorder. The log includes the peak live rows and scene nodes and ends with `GATE G3 DONE`. Every check must pass. [Android gate](../tests/gate0/app/lib/long_list.dart)

Start the release app with `cold=sheet` to record three openings of the same form. `sheet-no-date` removes the date picker. `sheet-plain` shows a single text view. The log records time in Swift, text measurement, wire application, Flutter build and raster work, and total frame span. Compare the frame that first contains the sheet across builds with the same mode. [Release sheet profile](../tests/gate0/app/lib/sheet_profile.dart)
