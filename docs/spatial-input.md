# Spatial gestures and input kinds

`SpatialEventGesture` sends a collection of touches, mouse clicks and stylus contacts. Track a contact by its `id`. `onChanged` includes a contact that ended or was cancelled while other contacts remain. The following update removes that contact. `onEnded` carries the last contact or the remaining contacts when the interaction is cancelled together.

The Flutter host hit-tests each new contact. Transforms, clipping, scroll offsets, the active modal and disabled state affect delivery. The engine resolves the requested coordinate space. An event includes the local time of delivery on the monotonic clock and keyboard modifiers. Stylus angles use the orientation and tilt supplied by Flutter, converted to a screen-plane azimuth and elevation above the screen. A device driver can supply zero for an unmeasured angle. An Android stylus is a `.pencil` input. This does not supply Apple Pencil squeeze or double-tap events.

`AnyGesture` preserves the wrapped gesture's recognition and callbacks. For a timed hold, a pinch or a deferred tap together with a spatial gesture, attach separate modifiers with `simultaneousGesture`. The host reports those combinations inside a single recognizer. A tap or drag in the same recognizer follows the first contact.

The `inputKinds` overloads of `onTapGesture` and `onLongPressGesture` filter devices before a gesture takes the pointer from other controls. Screen reader actions remain available. Touchscreens are `.directTouch`, mice are `.pointer`, and a trackpad click presented by the OS as a mouse click is also `.pointer`. A trackpad pan or scroll signal does not expose the individual fingers. Explicit requests for these `.indirectTouch` contacts report the limitation.
