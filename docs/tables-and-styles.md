# Table content and control styles

Tables use the existing column grid, row selection, sorting, and actions. Column content can be factored into reusable values. A column's alignment applies to its header and its cells. Numeric alignment uses trailing tabular digits. An explicit numbering system reports that the column’s locale is used.

`TableColumnCustomization` is codable and follows each column’s customization identifier. Its visibility subscript updates the mounted table. The column header menu can show and hide columns, move them, and change their width. Columns without an identifier keep their declared position. Changing order preserves visibility and widths. Tables use header menu actions for these operations. Direct drag resizing and reordering are outside the implemented surface.

`DisclosureTableRow` expands and collapses its child rows through a binding. Tables initialized with a children key path keep expansion state by row identifier. Header rows span the columns. Table row item providers and insert handlers use the engine’s drag-and-drop path, with the same host limits as other views.

`GroupedListStyle` uses the framework’s grouped rows and section rendering. `BorderedTextFieldStyle` uses the square-border field. `TabsPickerStyle` uses the segmented surface on phones and draws an underline below the active tab on desktop. Glass button styles draw a capsule with material behind the label. The prominent style adds a saturated accent layer for contrast. A destructive role uses red. The button keeps its action, pressed feedback and disabled state.

`WheelDatePickerStyle` shows scrollable calendar or time columns. It applies the picker’s date range, calendar, locale and time zone. Picking a date uses the same wall-clock and daylight-saving rules as the phone calendar. Date picker and text editor style configurations retain the underlying controls when a custom style wraps them.
