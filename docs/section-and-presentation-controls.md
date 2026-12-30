# List sections and swipe actions

## List sections

Use `listSectionMargins` on a section in a phone list. It replaces the chosen outer margins around the section’s header, rows, and footer. Other edges keep the list style’s defaults. A `nil` amount restores the default for those edges. Row padding remains controlled by `listRowInsets`. [List section margins](https://developer.apple.com/documentation/swiftui/view/listsectionmargins(_:_:))

`sectionIndexLabel` adds a section to the phone list’s trailing index. Tapping or dragging through the index jumps to a section, including one whose rows the lazy list has yet to mount. `listSectionIndexVisibility(.hidden)` hides the index while keeping ordinary scrolling. [Section index](https://developer.apple.com/documentation/swiftui/view/listsectionindexvisibility(_:))

## Swipe actions

`swipeActionsContainer()` gives phone rows in a scroll view the same shared swipe state as list rows. Start a swipe on another row to close the previous one. The open actions also close when the container scrolls or receives an outside tap. Leading and trailing actions follow layout direction. `onPresentationChanged` reports when an action group settles open or closes, including when the row leaves the lazy viewport. The desktop fallback exposes swipe actions through the row’s context menu and reports requests for a swipe presentation callback. [Swipe action coordination](https://developer.apple.com/documentation/swiftui/view/swipeactionscontainer())
