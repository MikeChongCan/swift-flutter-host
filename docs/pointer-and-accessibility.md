# Pointer and screen reader behavior

A mouse or trackpad entering a view sends `onHover(true)`. Moving within it sends local points to `onContinuousHover`. Leaving the view ends both. Flutter tests the frontmost visible branch again when content moves under the pointer. A scroll clip, a mask source, and a view with hit testing turned off cannot intercept a hover outside the painted region.

`help` shows a tooltip after half a second and supplies a hint to screen readers. An explicit hint takes precedence. The tooltip takes no taps. Highlight adds a translucent rounded surface, lift enlarges the view and adds a shadow. An ancestor can change the automatic style or turn off effects with `defaultHoverEffect` and `hoverEffectDisabled`. A custom style can compose the named effects. Eye tracking has no input source on this host.

## Screen readers

Generic views can return `ModifiedContent<Content, AccessibilityAttachmentModifier>` for a chain of accessibility labels, traits and actions. The last enabled label, value, hint or identifier overrides earlier ones. A screen reader can keep the same action across updates. The action uses the latest view state even when the view has no explicit label or value. For example, when a sheet gains a larger detent, the same increase action can expand it. A removed action stops responding.

On a phone an expandable `Section` heading exposes one button across the
header. Give the title an `accessibilityIdentifier` to locate that button
while the section is open or closed. The heading's own identifier takes
precedence. When several title children have identifiers, the heading
inherits none. A button with its own identifier stays a separate target.
Other buttons in the title are named actions on the heading.

In a `List`, an accessibility identifier on a `DisclosureGroup` identifies the header.
Expanded rows keep their own labels, identifiers and actions. Hiding the group from
accessibility also hides its rows.

A context menu preserves separate screen reader targets for the controls and title of a list row. Each button keeps its name, identifier, bounds and activation. A row tap can handle the title. Enabled targets also offer the menu on long press, and swipe and move actions are available as named actions. A single caption or button keeps one stop. Use [`accessibilityElement(children: .combine)`](https://developer.apple.com/documentation/swiftui/accessibilitychildbehavior/combine) to make the first button the default action of a combined stop and expose the others as named actions.

A button with text and decorative symbols speaks the text. Give an icon-only button a localized [`accessibilityLabel`](https://developer.apple.com/documentation/swiftui/view/accessibilitylabel(_:)) to describe its action. See [symbol descriptions](images-and-symbols.md) for fallback names.

Alternate input labels on an enabled control offer its activation as named accessibility actions. A screen reader can read custom content on demand. High-importance details also follow the name, and other details follow the hint. An app's own action with the same name wins. Grouped controls retain the details of their labels. Voice recognition and the set of commands a device accepts depend on its accessibility service.

The engine uses a supplied activation point when it synthesizes a touch for an accessible gesture. A non-gesture target that cannot use the point reports it. Categorized actions use the category in the spoken action name. A custom rotor supplies readable entries, including text ranges and model labels.

A custom `AccessibilityRotorContent` body can combine entries with `Group`, `ForEach` and conditional content. The entries appear as custom content in their current order. Flutter has no native VoiceOver rotor. The engine reports the navigation limit and leaves the entry’s `prepare` closure untouched when it reads the label.
