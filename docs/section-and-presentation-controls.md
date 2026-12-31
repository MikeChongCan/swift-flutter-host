# List sections, swipe actions, and sheet controls

## List sections

A phone list under a large navigation title starts at the bottom of the title band. A visible first section header occupies its usual band. When a conditional header contains no views, including inside `Group` or `AnyView`, the first row starts at the same position as an unheaded section. Expandable sections keep the disclosure control when the header content is empty.

On a phone, the disclosure indicator sits at the trailing edge. The root label
starts at the ordinary row inset and each level adds 20 pt. Other rows keep
their leading edge when you add, expand, or remove a group.
Desktop lists align rows with a shared disclosure column.

Use `listSectionMargins` on a section in a phone list. It replaces the chosen outer margins around the section’s header, rows, and footer. Other edges keep the list style’s defaults. A `nil` amount restores the default for those edges. Row padding remains controlled by `listRowInsets`. [List section margins](https://developer.apple.com/documentation/swiftui/view/listsectionmargins(_:_:))

`sectionIndexLabel` adds a section to the phone list’s trailing index. Tapping or dragging through the index jumps to a section, including one whose rows the lazy list has yet to mount. `listSectionIndexVisibility(.hidden)` hides the index while keeping ordinary scrolling. [Section index](https://developer.apple.com/documentation/swiftui/view/listsectionindexvisibility(_:))

## Alert and confirmation dialog cards

The automatic cancel button in a `confirmationDialog` uses the app’s translation of
`Cancel` when available. Otherwise it follows the environment locale for Simplified and
Traditional Chinese, German, French, Spanish, Korean and Japanese, with English as the
fallback. App-provided button titles still use their normal text lookup.

The card background casts the shadow in an alert or confirmation dialog. A text field in an
alert stays editable without requiring a shadow on the embedded editor. Applying a shadow
directly to a text field or to a container that includes one still reports the unsupported effect.

In a phone alert, put a `TextField` or `SecureField` in the actions builder. Each input gets a
full-width rounded field above the buttons. One or two actions share a row and larger sets
stack vertically. The default actions in these input alerts have at least 44 points of height.

## Swipe actions

`swipeActionsContainer()` gives phone rows in a scroll view the same shared swipe state as list rows. Start a swipe on another row to close the previous one. The open actions also close when the container scrolls or receives an outside tap. Leading and trailing actions follow layout direction. `onPresentationChanged` reports when an action group settles open or closes, including when the row leaves the lazy viewport. The desktop fallback exposes swipe actions through the row’s context menu and reports requests for a swipe presentation callback. [Swipe action coordination](https://developer.apple.com/documentation/swiftui/view/swipeactionscontainer())

## Sheets and popovers

`presentationSizing(_:)` accepts the automatic, fitted, form, and page sizes or a custom `PresentationSizing`. A custom size can measure the presentation’s content with `PresentationSizingRoot.sizeThatFits(_:)`. Specify a dimension to propose that size, or leave it unspecified to fit the content. `fitted(horizontal:vertical:)` selects which dimensions fit the content, and `sticky(horizontal:vertical:)` retains the largest selected dimensions until dismissal. The available window size limits the result. Phone detents control height when explicitly set, and the sizing still controls width. Popovers also use the measured sizing. Full-screen presentations and fixed dialog or menu chrome report explicit sizing. [Presentation sizing](https://developer.apple.com/documentation/swiftui/view/presentationsizing(_:))

`presentationCompactAdaptation` chooses phone sheet, popover, or cover chrome in a compact window. The vertical preference takes precedence when both dimensions are compact. For explicitly configured adaptation, `.automatic` follows the standard compact conversions and `.none` keeps the original presentation. Switching to different chrome rebuilds the presented view. Keep state that must persist across that change in the presenting view or in a shared model. [Compact adaptation](https://developer.apple.com/documentation/swiftui/view/presentationcompactadaptation(horizontal:vertical:))

`presentationPlacement` can center the sheet or place it along its leading or trailing edge. Directional placement follows right-to-left layout. The phone retains its detent heights and drag indicator in the chosen placement. [Presentation placement](https://developer.apple.com/documentation/swiftui/presentationplacement)

`presentationContentInteraction(.scrolls)` lets the scroll view use the available vertical distance first, then hands the remainder of the same drag to the phone sheet. A drag outside the scroll viewport can resize the sheet directly. `.resizes` and `.automatic` use the default sheet priority when starting at the top of the scroll view. The desktop presentation reports a request for explicit scroll and resize priority. [Presentation content interaction](https://developer.apple.com/documentation/swiftui/view/presentationcontentinteraction(_:))
