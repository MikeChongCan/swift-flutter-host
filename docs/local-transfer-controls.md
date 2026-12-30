# Drag and drop within the Flutter host

`itemProvider`, `onDrag`, and `draggable` supply data when a hold starts a drag. The Swift session keeps the providers until the drag ends. Optional draggable payloads returning nil and drag containers returning an empty collection leave the drag inactive.

A drag container collects the identifiers for the selection when a selected item begins the drag. A drag of an unselected item carries just that item's identifier. Containers and selections match the item identifier type and namespace. The payload closure can choose the items and their order.

A drop destination receives its own coordinates, size, and the local item identifiers when available. Multiple compatible items arrive in payload order. `dropConfiguration` chooses copy or move at the current location and can limit the item count. `onDropSessionUpdated` follows entry, movement, exit, and successful or cancelled completion. After an accepted move, `onDragSessionUpdated` lets the source update its own model.

A held drag can open an enabled button after a pause. Tab buttons spring load with the automatic behavior. `accessibilityDragPoint` and `accessibilityDropPoint` expose named pickup, drop, and cancellation actions to the screen reader. Drop actions use their declared point in the destination's coordinates.

`ForEach.reorderable` registers rows in a `reorderContainer`. A line marks the insertion edge while the pointer moves. A successful release reports the dragged identifiers, destination collection, and the next identifier or end of that collection. The app applies the change to its model. Stack and list reordering use mounted neighbor positions to determine which edge precedes a row. Empty collections have no row to target. This implementation has no drag-driven autoscroll, lifted-row placeholder, or general grid insertion policy.

The Flutter transfer takes place within one host view. The backend reports the boundary when it sees a drag source or drop destination. System-level alias and delete operations, inter-app transfer, and native drag previews require additional host integration. The existing native drag routes retain their provider handling. New session negotiation and spoken points require the Flutter host and report that limitation on other backends.
