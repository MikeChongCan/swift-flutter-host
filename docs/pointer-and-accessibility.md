# Pointer and screen reader behavior

A mouse or trackpad entering a view sends `onHover(true)`. Moving within it sends local points to `onContinuousHover`. Leaving the view ends both. Flutter tests the frontmost visible branch again when content moves under the pointer. A scroll clip, a mask source, and a view with hit testing turned off cannot intercept a hover outside the painted region.

`help` shows a tooltip after half a second and supplies a hint to screen readers. An explicit hint takes precedence. The tooltip takes no taps. Highlight adds a translucent rounded surface, lift enlarges the view and adds a shadow. An ancestor can change the automatic style or turn off effects with `defaultHoverEffect` and `hoverEffectDisabled`. A custom style can compose the named effects. Eye tracking has no input source on this host.
