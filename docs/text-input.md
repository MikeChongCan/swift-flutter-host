# Text and keyboard input

A phone field uses Flutter's editable text connection. The editor keeps its
selection and composing range when Swift redraws a parent or changes a style.
A binding can transform the text. While the keyboard still has a composing
range, the host waits for its commit before it returns that transformation.
An independent app assignment replaces the composition immediately.
Empty fields, including secure fields, draw their prompts with the field font
and placeholder color, independent of the surrounding Flutter text decoration.

A localized prompt follows the locale of its view, including when the text
comes from a package bundle. Changing the language updates the placeholder
and the field's accessibility label. The search editor keeps its query and
focus. Use `Text(verbatim:)` for a prompt that should stay unchanged.

The wire uses UTF-16 offsets for the caret, selections and attributed runs.
This also applies to text with emoji and combining marks. Plain-text `State`
bindings and their key-path projections keep the exact Unicode scalars committed
by the keyboard, including when an edit switches between composed and decomposed
forms. An attributed editor keeps overlapping foreground, background, bold,
italic, underline and strike attributes through an edit. Composition adds an
underline to the marked range. The host does not provide a rich text toolbar.

Tap to position the caret. Long press or drag to select. The Flutter SDK supplies
selection handles, localized clipboard commands and keyboard editing shortcuts
also when a SwiftView fills the window. A standalone SwiftView updates the
clipboard language and layout direction when the platform locale changes.
An embedding can supply its own Localizations and Directionality.
Ctrl+Z undoes a change. Ctrl+Shift+Z
and Ctrl+Y redo it. A screen reader can focus the same editor by activating
its label. A disabled field cannot open the keyboard. A secure field disables
copy and cut, correction, suggestions and personalized learning.

On Android a link can set `@FocusState` while the activity is still opening.
The host keeps the keyboard request until the window has focus and Flutter
has attached the editor. Losing editor focus cancels the request. If a dialog
or another app covers a visible keyboard, the same editor can show it again
on return. Dismissing the keyboard with Back leaves it closed even when the
field keeps its caret. Tap the field to reopen it.

`keyboardType`, `submitLabel`, `textContentType`, capitalization and correction
are hints to the installed keyboard. Android decides the visible keyboard and
whether to offer an autofill suggestion. See [system services](system-services.md)
for the supported submit labels and app key handling.

The Gate 0 typing checks drive the input connection while the surrounding
view changes. The Flutter tests also send composing updates in Chinese,
Japanese and Korean, then verify that the final edit arrives exactly once.
These tests do not establish which candidates a particular keyboard offers.
