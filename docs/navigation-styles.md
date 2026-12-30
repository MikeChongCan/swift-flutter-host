# Split-view and toolbar styles

## Navigation split views

`NavigationSplitViewStyle.makeBody(configuration:)` receives the configured split view. A custom style can render the columns by calling a built-in style’s `makeBody(configuration:)` and can add its own surrounding views. The built-in keeps the split view’s column bindings, compact navigation, and toolbar preferences. [NavigationSplitViewStyle](https://developer.apple.com/documentation/swiftui/navigationsplitviewstyle)

In a regular-width phone layout, `.balanced` reserves space for visible leading columns. `.prominentDetail` overlays the leading columns so the detail keeps its width when the columns appear or disappear. Compact layouts use stacked navigation. Desktop layouts place visible columns side by side. [Balanced style](https://developer.apple.com/documentation/swiftui/balancednavigationsplitviewstyle) [Prominent detail style](https://developer.apple.com/documentation/swiftui/prominentdetailnavigationsplitviewstyle)

## Large navigation titles

On phones the scroll viewport keeps its expanded position while the title moves up. Lists and lazy stacks keep the rows exposed below the receding title visible. Once the inline title appears, the large label stops painting. This keeps descenders out of the ten points of background below the toolbar. Scrolling back restores the large label in place.

## Window toolbar labels

Set `windowToolbarLabelStyle(fixed:)` on a scene to choose automatic, icon only, title and icon, or title only. The binding form allows the style to change and supports persistence with `AppStorage`. Toolbar item content can read the current style through `EnvironmentValues.toolbarLabelStyle`. Ordinary page content and the keyboard toolbar receive `nil`. [ToolbarLabelStyle](https://developer.apple.com/documentation/swiftui/toolbarlabelstyle) [Fixed toolbar label style](https://developer.apple.com/documentation/swiftui/scene/windowtoolbarlabelstyle(fixed:))

AppKit applies the native toolbar display mode and writes user display-mode changes back through the binding. On Flutter, a binding controls the rendered labels and responds to app changes. Flutter reports the missing system customization control when the scene uses the binding form. [Bound toolbar label style](https://developer.apple.com/documentation/swiftui/scene/windowtoolbarlabelstyle(_:))
