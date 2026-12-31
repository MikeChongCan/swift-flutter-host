# Navigation, tabs, search, and menus

## Navigation

An inline phone title stays centered in the bar when it fits. A long title can shift or
truncate to leave eight points between the text and the adjacent toolbar actions.
The spacing applies to the title only. Principal controls keep their available width.

On Flutter, each floating bottom toolbar button blurs the scrolling content behind its
capsule. Backends without compositing use an opaque background inside the same shape.
The space between buttons stays open to the page.

In a phone bottom toolbar, a `Spacer` in a `ToolbarItemGroup` or a flexible
`ToolbarSpacer` takes the available horizontal space. For example, put a spacer between
two buttons to place them at the leading and trailing margins. A group with only
fixed gaps stays centered.

In a regular-width phone layout, each visible `NavigationSplitView` column has its own navigation
bar. Set `navigationBarTitleDisplayMode(.inline)` on the column content to center the title in
that bar. A nested `NavigationStack` is optional.

A phone `NavigationStack` can zoom a destination from a `matchedTransitionSource` with the same identifier and namespace on the previous page. The match uses the source’s laid-out bounds, intersected with the visible scroll area when applicable. Popping goes back to that source. Source configuration supplies a background, rounded clip, and shadow during the transition. Keep `navigationTransition` on the destination’s outer view. Use `.automatic`, `.crossFade`, `.zoom`, or `AnyNavigationTransition` to select the transition.

Phone sheets use the same source matching for their opening and closing card animation, including sources outside a navigation stack. The sheet keeps its own detents and drag behavior. A missing, offscreen, or ambiguous match fades and reports the unavailable source. The desktop stack supports `.crossFade`. Zoom on a desktop, or on a presentation without a zoom-capable card, reports the unavailable transition. Reduced Motion uses the phone stack’s existing non-animated update and a fade for explicitly styled sheets. [Navigation transitions](https://developer.apple.com/documentation/swiftui/navigationtransition)

`navigationLinkIndicatorVisibility` hides a list row’s disclosure indicator and its reserved space. `.visible` can add the indicator to a link outside a list. [Link indicator visibility](https://developer.apple.com/documentation/swiftui/view/navigationlinkindicatorvisibility(_:))

## Toolbars and search

`toolbarTitleMenu` makes an inline or large phone navigation title open its menu. `ToolbarTitleMenu()` can use the app’s save and print command groups. Explicit items from `ToolbarOverflowMenu` and `toolbarOverflowMenu` share the navigation bar’s More button. A phone editor or browser role leads with the inline title and leaves the center available for principal actions. Scrolling can minimize navigation chrome in either direction. The restoration and safe area settings control when the bar returns and whether the page reserves its height while minimized. [Toolbar minimization](https://developer.apple.com/documentation/swiftui/toolbarminimizationbehavior)

`ToolbarItemGroup(placement:content:label:)` keeps related actions together. With enough width, the actions appear side by side. As space runs out they become a menu under the supplied label. The automatic `ControlGroup` style uses the same rule for a labeled group. Choose `.controlGroupStyle(.menu)` to use the label at every width. A group without a label keeps its inline controls.

`ToolbarContent.visibilityPriority(_:)` controls which toolbar actions stay visible as the bar narrows. Phone navigation can move titled buttons from both edges into More, starting with lower priorities. Explicit menu actions keep their order and appear before moved buttons. Back and default primary and confirmation actions stay in the bar. AppKit uses native toolbar overflow priorities for buttons. The engine reports explicit priorities for unsupported phone placements and for controls without a menu action. [Toolbar visibility priority](https://developer.apple.com/documentation/swiftui/toolbarcontent/visibilitypriority(_:))

`DefaultToolbarItem` can move the existing title, search field, or sidebar toggle within an AppKit window toolbar. Phone navigation supports title placement in the top bar and search placement in the principal or bottom slot. Placing search within a group retains the same editor, focus, and query as the toolbar expands. `ToolbarSpacer` supplies a fixed gap or expands within the available action group. [Default toolbar items](https://developer.apple.com/documentation/swiftui/defaulttoolbaritem) [Toolbar spacers](https://developer.apple.com/documentation/swiftui/toolbarspacer)

Use `toolbar(id:)` with stable item IDs to enable AppKit’s customization palette and retain its order and visibility between windows. `.disabled` fixes an item in place. `.reorderable` permits moving an item and keeps it available in the bar. `.defaultCustomization(.hidden)` initially leaves an item in the palette. Phone navigation applies the visibility defaults and can include a hidden `.alwaysAvailable` action in More. The phone backend reports requests for its missing customization editor. [Toolbar customization](https://developer.apple.com/documentation/swiftui/view/toolbar(id:content:))

On a phone, the inactive bottom search can use a single magnifying-glass button. An active search can keep the regular toolbar actions with `searchPresentationToolbarBehavior(.avoidHidingContent)`. A navigation bar drawer can stay visible or recede with scrolling. A phone `.toolbarPrincipal` search uses the principal slot inside a navigation stack or sheet. Without a navigation chrome host it falls back to a drawer and reports the missing slot.

`searchFocused` follows the actual editor focus, including typed focus values. `searchSelection` bridges one range or insertion point through the same UTF-16 offsets as text fields. It reports a request for multiple ranges. Token searches show selected chips and suggested entries and support removal, editable bindings, token completions, and programmatic presentation. The chips are separate controls beside the editor, and text selection stays relative to the text alone. [Search selection](https://developer.apple.com/documentation/swiftui/view/searchselection(_:))

`searchDictationBehavior(.preventDictation)` keeps the search field free of an inline microphone. Speech input from the platform keyboard follows that keyboard’s configuration. The engine reports requests for `.inline` speech activation. [Dictating search text](https://developer.apple.com/documentation/swiftui/view/searchdictationbehavior(_:))

## Tabs

`TabView` accepts a builder of typed `Tab` and `TabSection` content, including conditional content, groups, and `ForEach`. Visited typed tabs keep their view state and independent navigation stacks while another tab is selected. A parked tab stays out of the displayed tree, skips input events, and cannot present over the active tab. The legacy `tabItem` form mounts its selected page.

The phone uses a bottom tab bar. A prominent or search tab can sit separately from the other tabs. Scrolling can reduce the bar to the selected tab and keep a bottom accessory beside it. The selected button restores the full bar. Accessory content receives its expanded or inline placement through the environment. `.sidebarAdaptable` can show named, collapsible sections in a sidebar. Tab customization uses explicit identifiers, stores visibility and section order in the caller’s binding, and offers a menu for editing and resetting them. `.pinned` tabs stay available, and `.sidebarOnly` tabs appear in the sidebar. [Tab navigation](https://developer.apple.com/documentation/swiftui/enhancing-your-app-content-with-tab-navigation)

`contentToolbar(for: .tabViewSidebar)` puts actions on the sidebar itself. Attach it to a sidebar-adaptable `TabView` to keep those actions visible as selection changes. [Content toolbar placement](https://developer.apple.com/documentation/swiftui/contenttoolbarplacement)

With a shared `searchable`, the first tab with the search role owns the search UI. `.searchTabSelection` activates it when selected. Without a search tab, each tab can search and changing tabs resets the search. Page-style tabs use a paged horizontal viewport, with selectable index dots and optional indicator backgrounds. [Tab search activation](https://developer.apple.com/documentation/swiftui/view/tabviewsearchactivation(_:))

## Menus

On a phone, tapping a link behind an open menu or anchored popover dismisses the presentation. Tap again to follow the link. If a navigation push covers the current page, its menus close, including toolbar menus, context menus and submenus. This also applies to a menu that stays open after individual actions. Going back restores the page with its menus closed.

An open popover or sheet keeps its own presentation binding when the stack underneath changes. A popover stays in place while its source page is covered and tracks the source again when the page returns. Menus inside that presentation belong to it.

Replacing data at the same stack depth leaves a menu open if its presenter keeps its identity. Replacing the presenter, for example with a different `.id`, closes its menu. Changes in another stack leave the menu alone. Back closes one submenu level at a time.

`menuActionDismissBehavior` can apply to a menu or an individual action. Buttons and picker options normally dismiss the menu. Stepper buttons keep an automatic menu open. `.enabled` and `.disabled` explicitly select the behavior. A context menu on a phone can display a custom preview above its actions. The desktop context menu displays its actions. [Menu action dismissal](https://developer.apple.com/documentation/swiftui/view/menuactiondismissbehavior(_:)) [Context menu previews](https://developer.apple.com/documentation/swiftui/view/contextmenu(menuitems:preview:))

`paletteSelectionEffect` controls selected palette picker options and toggles in a palette control group. The default tints template icons, and adds an outline around icons with their own colors. `.custom` leaves the selection appearance to the label. `.symbolVariant` applies the requested variant to the selected icon. [Palette selection effects](https://developer.apple.com/documentation/swiftui/paletteselectioneffect)
