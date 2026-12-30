# Text input borders

`textInputBorderShape(.capsule)` and `.roundedRectangle` set the contour for fields, secure fields, editors and search controls in a view hierarchy. An explicit contour adds a bezel to a plain field. `.automatic` restores the control's existing bezel and layout. The modifier can apply directly to a control or on an ancestor. [Apple's text input border modifier](https://developer.apple.com/documentation/swiftui/view/textinputbordershape(_:))

Flutter uses the same contour to paint the bezel, clip the editor and decide where a pointer can focus the field. The editor keeps its identity, selection and active input when the contour changes. Search uses the contour around the existing magnifier, editor and clear action together. Apple targets using Apple's SwiftUI continue to use the system's controls.

Use `Shape.textInputBorder` to draw or clip adjacent content with the same explicit contour. It uses the rounded rectangle when the environment leaves the choice automatic. The capsule radius is half of the shorter side. The rounded rectangle uses a radius of six points, limited by the available bounds. A legacy native input host without custom bezel support reports the modifier and uses its standard field appearance.
