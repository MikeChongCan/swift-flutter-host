# Pointer and screen reader behavior

A mouse or trackpad entering a view sends `onHover(true)`. Moving within it sends local points to `onContinuousHover`. Leaving the view ends both. Flutter tests the frontmost visible branch again when content moves under the pointer. A scroll clip, a mask source, and a view with hit testing turned off cannot intercept a hover outside the painted region.

`help` shows a tooltip after half a second and supplies a hint to screen readers. An explicit hint takes precedence. The tooltip takes no taps. Highlight adds a translucent rounded surface, lift enlarges the view and adds a shadow. An ancestor can change the automatic style or turn off effects with `defaultHoverEffect` and `hoverEffectDisabled`. A custom style can compose the named effects. Eye tracking has no input source on this host.

## Screen readers

A phone context menu around several buttons keeps their individual names, identifiers, bounds and activations. Each enabled button also offers the surrounding menu. A menu around a single caption or button keeps one spoken stop. Use [`accessibilityElement(children: .combine)`](https://developer.apple.com/documentation/swiftui/accessibilitychildbehavior/combine) to make the first button the default action of a combined stop and expose the others as named actions.

For a button containing text and symbols, set [`accessibilityLabel`](https://developer.apple.com/documentation/swiftui/view/accessibilitylabel(_:)) on the button to supply a localized title. The host otherwise reads symbol names as words, omitting `fill`. A standard `Label` already hides its decorative icon.

Alternate input labels on an enabled control offer its activation as named accessibility actions. A screen reader can read custom content on demand. High-importance details also follow the name, and other details follow the hint. An app's own action with the same name wins. Grouped controls retain the details of their labels. Voice recognition and the set of commands a device accepts depend on its accessibility service.

The engine uses a supplied activation point when it synthesizes a touch for an accessible gesture. A non-gesture target that cannot use the point reports it. Categorized actions use the category in the spoken action name. A custom rotor supplies readable entries, including text ranges and model labels. Flutter has no native VoiceOver rotor, so that navigation limitation appears in the unsupported API report.
