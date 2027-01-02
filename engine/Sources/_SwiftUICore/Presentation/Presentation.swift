import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Copy only the presenter's appearance. Its environment may depend on the
/// same presentation layer that constructs the chrome (a menu in a sheet).
private struct PhoneChromeStyle: Equatable {
    let scheme: ColorScheme
    let direction: LayoutDirection
    let typeSize: DynamicTypeSize
    let tint: Color?
    let reduceTransparency: Bool
    let horizontalClass: UserInterfaceSizeClass?
    let verticalClass: UserInterfaceSizeClass?

    init(_ environment: EnvironmentValues) {
        scheme = environment.colorScheme
        direction = environment.layoutDirection
        typeSize = environment.dynamicTypeSize
        tint = environment.tint
        reduceTransparency = environment.accessibilityReduceTransparency
        horizontalClass = (environment.lookup(ObjectIdentifier(HorizontalSizeClassKey.self)) as? UserInterfaceSizeClass?) ?? nil
        verticalClass = (environment.lookup(ObjectIdentifier(VerticalSizeClassKey.self)) as? UserInterfaceSizeClass?) ?? nil
    }

    func apply(to environment: inout EnvironmentValues) {
        environment.colorScheme = scheme
        environment.layoutDirection = direction
        environment.dynamicTypeSize = typeSize
        environment.tint = tint
        environment.accessibilityReduceTransparency = reduceTransparency
    }
}

private enum PhonePresentationIDKey: EnvironmentKey { static let defaultValue: Int? = nil }

extension EnvironmentValues {
    var phonePresentationID: Int? {
        get { self[PhonePresentationIDKey.self] }
        set { self[PhonePresentationIDKey.self] = newValue }
    }
}

/// A modal or anchored presentation shown in the host's presentation layer (above the root view).
/// Presentations are rendered with SwiftUI views, so every backend gets them for free.
@MainActor
final class PresentationEntry {
    enum Kind: Equatable {
        case sheet
        case fullScreenCover
        case alert
        case confirmationDialog
        case popover
        case menu
        /// `_windowCover`: above every other presentation, whichever came first.
        case windowCover
    }

    let id: Int
    let kind: Kind
    var adaptedKind: Attribute<Kind>?
    var activeKind: Kind {
        guard let adaptedKind, !adaptedKind.isDestroyed else { return kind }
        return adaptedKind.value
    }
    /// Builds the presented content (with the presenter's environment).
    let make: @MainActor (_ViewInputs) -> _ViewOutputs
    let environment: Attribute<EnvironmentValues>
    fileprivate var chromeStyle: Attribute<PhoneChromeStyle?>?
    /// A phone presentation has its own appearance preference, shared by its content and chrome.
    fileprivate var preferredScheme: Attribute<ColorScheme?>?
    /// A phone sheet publishes whether its current detent dims the page behind it.
    var dimsPhoneBackground: Attribute<Bool>?
    /// Keep the outgoing item until the card has moved off screen, even
    /// when the app requests another item in the middle of the slide.
    var holdingSheetContent: Attribute<Bool>?
    var slideSheet: (@MainActor (_ showing: Bool, _ completion: @escaping @MainActor () -> Void) -> Bool)?
    var animatesOpening = true
    var sheetNavigationTransition: SheetNavigationTransition?
    /// Presenter frame in host coordinates (anchored presentations).
    let anchor: Attribute<CGRect>?
    var arrowEdge: Attribute<Edge>?
    /// For a presenter inside another presentation (a picker's menu in a sheet), its frame as of the last update:
    /// the presentation layer lays out both, so reading `anchor` while placing the menu would be a cycle. Nil until
    /// the first update has measured it.
    var deferredAnchor: Attribute<CGRect?>?
    let dismiss: @MainActor () -> Void
    /// The content's `PresentationAppearance` (observed by the chrome): blocks or confirms
    /// interactive dismissal, sets background, corner radius and sizing.
    let appearanceBox = _PresentationAppearanceBox()
    var appearance: PresentationAppearance { appearanceBox.appearance }
    let sizingHistory = PresentationSizingHistory()
    let phonePreferredSize: Attribute<PhoneSheetPreferredSize?>
    /// A sheet's toolbar items (`.toolbar` in its content): shown along the sheet's bottom edge, as on macOS,
    /// rather than in the window's toolbar.
    let toolbar: Attribute<[ToolbarEntry]>
    var back: Attribute<[BackTarget]>?
    var isPresented: (@MainActor () -> Bool)?

    /// Escape key / click outside: honors `interactiveDismissDisabled` and
    /// `dismissalConfirmationDialog`.
    func interactiveDismiss() {
        if let confirm = appearance.dismissConfirmation { confirm(); return }
        if appearance.isInteractiveDismissDisabled { return }
        dismiss()
    }

    init(id: Int, kind: Kind, subgraph: Subgraph, environment: Attribute<EnvironmentValues>, anchor: Attribute<CGRect>?, dismiss: @escaping @MainActor () -> Void, make: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) {
        toolbar = Attribute(subgraph, value: [], isEqual: { $0 == $1 })
        phonePreferredSize = Attribute(subgraph, value: nil, isEqual: { $0 == $1 })
        self.id = id
        self.kind = kind
        self.environment = environment
        self.anchor = anchor
        self.dismiss = dismiss
        self.make = make
    }
}

@MainActor
final class PresentationRegistry {
    let entries: Attribute<[PresentationEntry]>
    let navigationMatches = NavigationMatchRegistry()
    var rootBack: Attribute<[BackTarget]>?
    var backPreview: BackPreview?
    var lastCanGoBack = false
    var onCanGoBackChange: ((Bool) -> Void)?
    private var nextID = 0

    init(subgraph: Subgraph) {
        entries = Attribute(subgraph, value: [], isEqual: { lhs, rhs in lhs.map(\.id) == rhs.map(\.id) })
    }

    func makeID() -> Int {
        nextID += 1
        return nextID
    }

    func present(_ entry: PresentationEntry) {
        guard !(entries.peekValue ?? []).contains(where: { $0.id == entry.id }) else { return }
        entry.sizingHistory.record(.zero, axes: SizingAxes())
        entry.phonePreferredSize.setValue(nil)
        let shown = entries.peekValue ?? []
        // At once: what a cover hides must not show through while it comes in.
        if entry.kind == .windowCover { return entries.setValue(shown + [entry]) }
        // Phone sheets animate the card itself. An insertion animation here
        // would fade every descendant, including the fields and the backdrop.
        let updated = shown.filter { $0.kind != .windowCover } + [entry] + shown.filter { $0.kind == .windowCover }
        if entry.animatesOpening {
            withAnimation(entry.activeKind == .sheet && entry.dimsPhoneBackground != nil ? nil : .easeOut(duration: 0.18)) { entries.setValue(updated) }
        } else {
            withTransaction(\.disablesAnimations, true) { entries.setValue(updated) }
        }
    }

    func remove(id: Int) {
        guard let entry = (entries.peekValue ?? []).first(where: { $0.id == id }) else { return }
        withAnimation(entry.kind == .windowCover || (entry.activeKind == .sheet && entry.dimsPhoneBackground != nil) ? nil : .easeIn(duration: 0.12)) {
            entries.setValue((entries.peekValue ?? []).filter { $0.id != id })
        }
    }

    var top: PresentationEntry? { entries.peekValue?.last }
    /// Back is synchronous. A dismissal may have changed a binding before
    /// the next layout removes the corresponding presentation.
    var backPresentation: PresentationEntry? {
        entries.peekValue?.last { $0.isPresented?() == true }
    }
    /// Whether a `_windowCover` hides the window's views and its other presentations.
    var isCovered: Bool { top?.kind == .windowCover }

    func isDimmedByPhoneSheet(above id: Int?) -> Bool {
        for entry in entries.value.reversed() {
            if entry.id == id { break }
            if entry.activeKind == .sheet, let dimming = entry.dimsPhoneBackground, !dimming.isDestroyed, dimming.value { return true }
        }
        return false
    }
}

extension _ViewInputs {
    /// Registers a presentation driven by `isPresented` (evaluated in an eager observer).
    func makePresentation(
        kind: PresentationEntry.Kind,
        arrowEdge: Attribute<Edge>? = nil,
        holdingSheetContent: Attribute<Bool>? = nil,
        navigationStyle: (@MainActor () -> NavigationTransitionStyle?)? = nil,
        isPresented: @escaping @MainActor () -> Bool,
        setPresented: @escaping @MainActor (Bool) -> Void,
        onDismiss: @escaping @MainActor () -> Void = {},
        make: @escaping @MainActor (_ViewInputs) -> _ViewOutputs
    ) {
        let host = self.host
        let registry = host.presentations!
        let id = registry.makeID()
        let presenterEnvironment = environment
        let dismiss: @MainActor () -> Void = { setPresented(false) }
        let phone = host.renderer.backend.interfaceFamily == .phone
        let scheme = phone ? Attribute<ColorScheme?>(subgraph, value: nil, isEqual: { $0 == $1 }) : nil
        let contentEnvironment = Attribute<EnvironmentValues>(subgraph) {
            var env = presenterEnvironment.value
            if let preferred = scheme?.value { env.colorScheme = preferred }
            env.dismiss = DismissAction(action: dismiss)
            env.isPresented = true
            env.navigationMatchScope = nil
            env.mountedNavigationTransition = nil
            // Submenus share the lifecycle of their parent. A presented
            // sheet or popover owns its menus independently of the stack below.
            if kind != .menu { env.navigationPageCovered = false }
            if phone {
                env.phonePresentationID = id
                env.phoneSheetGlass = false
            }
            if phone && (kind == .sheet || kind == .fullScreenCover) {
                env.isPhoneSheet = kind == .sheet
                env.isPhoneCover = kind == .fullScreenCover
            }
            if kind == .menu, let dismissParent = env.menuActionDismissal {
                // Back dismisses one level. Selecting a leaf also closes the parent menu.
                env.buttonDismissAction = {
                    dismiss()
                    dismissParent()
                }
            } else {
                env.buttonDismissAction = kind == .menu || kind == .alert || kind == .confirmationDialog ? dismiss : nil
            }
            env.buttonDismissIsMenu = kind == .menu
            return env
        }
        // A view's geometry is its place in its scroll view's content, if it is in one.
        let geometry = self.geometry, spaces = coordinateSpaces
        let frame = Attribute<CGRect>(subgraph, isEqual: { $0 == $1 })
        frame.setRule { [weak frame] in
            // An open popover stays in place while its source slides
            // behind a pushed page. Resume tracking when that page returns.
            if kind == .popover && presenterEnvironment.value.navigationPageCovered,
               let last = frame?.peekValue { return last }
            let offset = spaces?.globalOffset() ?? .zero
            return geometry.value.frame.offsetBy(dx: offset.x, dy: offset.y)
        }
        let entry = PresentationEntry(id: id, kind: kind, subgraph: subgraph, environment: contentEnvironment, anchor: frame, dismiss: dismiss, make: make)
        entry.arrowEdge = arrowEdge
        entry.preferredScheme = scheme
        entry.holdingSheetContent = holdingSheetContent
        let adaptable = phone && (kind == .sheet || kind == .popover || kind == .fullScreenCover)
        if adaptable {
            entry.dimsPhoneBackground = Attribute(subgraph, value: false, isEqual: { $0 == $1 })
            if let navigationStyle {
                entry.sheetNavigationTransition = SheetNavigationTransition(registry: registry.navigationMatches,
                                                                             style: navigationStyle,
                                                                             presenter: presenterEnvironment)
            }
        }
        if adaptable || kind == .popover || kind == .menu, AnyAttribute.withoutDependencies({ presenterEnvironment.value.isPresented }) {
            let deferred = Attribute<CGRect?>(subgraph, value: nil, isEqual: { $0 == $1 })
            entry.deferredAnchor = deferred
            frame.order = depth
            frame.onChange = { [unowned host] value in host.enqueueAfterUpdate { deferred.setValue(value) } }
            frame.isEager = true
        }
        // Observed: `isPresented` often reads a binding into an `@Observable` model (`$model.isShown`), which changes
        // without the presenter's body running again.
        let tabActivity = AnyAttribute.withoutDependencies { presenterEnvironment.value.tabPageActivity }
        let coveredMenu: @MainActor () -> Bool = { kind == .menu && presenterEnvironment.value.navigationPageCovered }
        let visible: @MainActor () -> Bool = { tabActivity?.value != false && isPresented() && !coveredMenu() }
        let observer = makeObservedAttribute(subgraph, of: Bool.self, isEqual: { $0 == $1 }, visible)
        entry.isPresented = { [weak observer] in
            guard let observer, !observer.isDestroyed else { return false }
            return AnyAttribute.withoutDependencies(visible)
        }
        if phone {
            // The first snapshot precedes registry.present. Later changes settle
            // before commit without pulling the presenter from the layer's layout.
            let style = Attribute<PhoneChromeStyle?>(subgraph, value: nil, isEqual: { $0 == $1 })
            entry.chromeStyle = style
            let appearance = Attribute<PhoneChromeStyle?>(subgraph, isEqual: { $0 == $1 }) {
                observer.value ? PhoneChromeStyle(presenterEnvironment.value) : nil
            }
            appearance.onChange = { [unowned host] value in
                guard let value else { return }
                host.enqueueBeforeCommit { _ in style.setSourceValueDuringUpdate(value) }
            }
            appearance.isEager = true
        }
        if adaptable {
            entry.adaptedKind = makeObservedAttribute(subgraph, of: PresentationEntry.Kind.self, isEqual: { $0 == $1 }) { [weak entry, unowned host] in
                guard let entry, let adaptation = entry.appearance.compactAdaptation else { return kind }
                let proposal = host.hostProposal
                let horizontal = entry.chromeStyle?.value?.horizontalClass ?? ((proposal.width ?? 600) < 600 ? .compact : .regular)
                let vertical = entry.chromeStyle?.value?.verticalClass ?? ((proposal.height ?? 500) < 500 ? .compact : .regular)
                guard horizontal == .compact || vertical == .compact else { return kind }
                return adaptation.kind(for: kind, verticalCompact: vertical == .compact)
            }
        }
        observer.order = depth
        var wasPresented = false
        observer.onChange = { [weak observer, unowned host] presented in
            host.enqueueAfterUpdate { [registry] in
                if presented {
                    if entry.slideSheet?(true, {}) != true { registry.present(entry) }
                } else if wasPresented, let slide = entry.slideSheet {
                    // Keep the sheet mounted until its surface leaves the window.
                    // Reopening the same entry queues another entrance after the slide.
                    let finish: @MainActor () -> Void = { [weak registry, weak observer] in
                        guard let observer, !observer.isDestroyed, !observer.value else { return }
                        registry?.remove(id: id)
                        if !isPresented() { onDismiss() }
                    }
                    if !slide(false, finish) { finish() }
                } else {
                    registry.remove(id: id)
                    // Clear the presenter's state as well, or going back
                    // would reopen the menu on the retained page.
                    if wasPresented && !presenterEnvironment.isDestroyed && coveredMenu() && isPresented() { dismiss() }
                    if wasPresented && !isPresented() { onDismiss() }
                }
                wasPresented = presented
            }
        }
        observer.isEager = true
        subgraph.onDestroy { [weak host] in
            host?.enqueueAfterUpdate {
                registry.navigationMatches.setSource(nil, from: nil, forSheet: id)
                registry.remove(id: id)
            }
        }
    }
}

struct ButtonDismissKey: EnvironmentKey { static let defaultValue: (@MainActor () -> Void)? = nil }
private struct ButtonDismissIsMenuKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Inside menus, alerts and dialogs, buttons dismiss the presentation after their action.
    var buttonDismissAction: (@MainActor () -> Void)? {
        get { self[ButtonDismissKey.self] }
        set { self[ButtonDismissKey.self] = newValue }
    }

    var buttonDismissIsMenu: Bool {
        get { self[ButtonDismissIsMenuKey.self] }
        set { self[ButtonDismissIsMenuKey.self] = newValue }
    }

    var menuActionDismissal: (@MainActor () -> Void)? {
        buttonDismissIsMenu && menuActionDismissBehavior != .disabled ? buttonDismissAction : nil
    }

    var resolvedButtonDismissAction: (@MainActor () -> Void)? {
        buttonDismissIsMenu ? menuActionDismissal : buttonDismissAction
    }
}

// MARK: - Presentation layer

/// Root of the presentation tree (one per host, above the root view).
struct _PresentationLayer: View {
    var body: Never { primitiveBody(Self.self) }

    static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let registry = inputs.host.presentations!
        let family = inputs.host.renderer.backend.interfaceFamily
        let attribute = Attribute<ViewList>(inputs.subgraph, isEqual: ViewList.isStructurallyEqual) {
            let entries = registry.entries.value
            return ViewList(nodes: entries.map { entry in
                .nested(.explicit(AnyHashable(entry.id)), ViewList(element: ViewListElement { placement in
                    var chromeInputs = placement
                    if family == .desktop {
                        chromeInputs.environment = entry.environment
                    } else {
                        // Phone entries cover the host. Shared ZStack placement would
                        // read the upper entry's layout while sizing its presenter.
                        chromeInputs.geometry = inputs.geometry
                        chromeInputs.environment = Attribute(placement.subgraph) {
                            var environment = placement.environment.value
                            environment.phonePresentationID = entry.id
                            entry.chromeStyle?.value?.apply(to: &environment)
                            if let scheme = entry.preferredScheme?.value { environment.colorScheme = scheme }
                            return environment
                        }
                        chromeInputs.safeAreas = makeObservedAttribute(placement.subgraph, of: SafeAreas.self, isEqual: { $0 == $1 }) {
                            let running = placement.safeAreas.value
                            guard entry.activeKind == .sheet else { return running }
                            return PhoneSheet.safeAreas(running, width: inputs.geometry.value.size.width,
                                                        preferredWidth: entry.phonePreferredSize.value?.width,
                                                        placement: entry.appearance.placement, direction: placement.host.hostLayoutDirection)
                        }
                    }
                    let areas = chromeInputs.safeAreas
                    let chrome = Attribute<_PresentationChrome>(placement.subgraph) {
                        // Only anchored presentations read the presenter's frame (a presenter
                        // inside another presentation lives in this layer).
                        var insets = EdgeInsets()
                        let kind = entry.activeKind
                        if family == .phone {
                            insets = areas.value.combined.physical(placement.host.hostLayoutDirection)
                            if kind == .sheet { insets.top = areas.value.origin.top }
                        }
                        return _PresentationChrome(
                            entry: entry,
                            family: family,
                            insets: insets,
                            bottomInset: areas.value.container.bottom,
                            anchor: kind == .popover || kind == .menu
                                ? entry.deferredAnchor.map { $0.value } ?? entry.anchor?.value : nil,
                            // Phone sheets determine modality from their live detent.
                            isCovered: registry.entries.value.last !== entry &&
                                !(family == .phone && registry.entries.value.last?.activeKind == .sheet),
                            resolvedKind: kind)
                    }
                    return _PresentationChrome._makeView(view: _GraphValue(chrome), inputs: chromeInputs)
                }))
            })
        }
        return inputs.makeLayoutContainer(layout: inputs.constant(_ZStackLayout(alignment: .topLeading)), list: ViewList(nodes: [.dynamic(nil, attribute)]))
    }
}

/// Content of an entry (calls the presenter's builder).
struct _PresentationContent: View {
    let entry: PresentationEntry
    var body: Never { primitiveBody(Self.self) }

    static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let entry = AnyAttribute.withoutDependencies { view.attribute.value.entry }
        let kind = AnyAttribute.withoutDependencies { entry.activeKind }
        var contentInputs = inputs.requesting(PresentationAppearanceKey.self)
        if entry.preferredScheme != nil {
            contentInputs = contentInputs.requesting(WindowConfigurationKey.self).requesting(PreferredColorSchemeKey.self)
        }
        let isSheet = kind == .sheet || kind == .fullScreenCover
        let desktopToolbar = isSheet && inputs.host.renderer.backend.interfaceFamily == .desktop
        // The presentation layer lays out both the presenter and its children.
        // Only the content inherits the presenter. Reading that environment to
        // construct the chrome would depend on the layer currently being built.
        contentInputs.environment = entry.environment
        if kind == .menu {
            let phone = inputs.host.renderer.backend.interfaceFamily == .phone
            contentInputs.environment = entry.environment.map(inputs.subgraph) { environment in
                var menu = environment
                // A toolbar draws only the presenter's icon. A menu needs its row titles.
                // Individual items can still provide their own label style.
                if phone, menu.labelStyleBox?.identity == ObjectIdentifier(IconOnlyLabelStyle.self) {
                    menu.labelStyleBox = nil
                }
                menu.menuAnchor = entry.deferredAnchor.map { $0.value } ?? entry.anchor?.value
                return menu
            }
        }
        if desktopToolbar { contentInputs = contentInputs.requesting(ToolbarItemsKey.self) }
        let needsBack = isSheet && inputs.host.renderer.backend.interfaceFamily == .phone
        if needsBack {
            contentInputs = contentInputs.requesting(NavigationBackKey.self)
            // These belong to the mounted page, not the reusable presenter.
            let editMode = _defaultEditModeBinding()
            contentInputs.environment = entry.environment.map(inputs.subgraph) { environment in
                var page = environment
                page.editMode = editMode
                page.isPhoneSheet = kind == .sheet
                page.isPhoneCover = kind == .fullScreenCover
                if kind == .sheet, let style = entry.sheetNavigationTransition?.style(), style != .custom {
                    page.mountedNavigationTransition = style
                }
                page.phoneSheetGlass = inputs.environment.value.phoneSheetGlass
                page.hasCustomSheetBackground = inputs.environment.value.hasCustomSheetBackground
                page[PhoneBarModeKey.self] = inputs.environment.value[PhoneBarModeKey.self]
                page[PhoneTitleOffset.self] = inputs.environment.value[PhoneTitleOffset.self]
                return page
            }
        } else if kind == .popover && inputs.host.renderer.backend.interfaceFamily == .phone {
            contentInputs.environment = entry.environment.map(inputs.subgraph) { environment in
                var page = environment
                page.isPhoneSheet = false
                page.isPhoneCover = false
                return page
            }
        }
        var outputs = entry.make(contentInputs)
        if let scheme = entry.preferredScheme {
            let configuration = outputs.preferences.attribute(for: WindowConfigurationKey.self, in: inputs.subgraph)
            let preferences = outputs.preferences
            let preference = Attribute<ColorScheme?>(inputs.subgraph, isEqual: { $0 == $1 }) {
                preferences.value(for: PreferredColorSchemeKey.self) ?? configuration?.value.preferredColorScheme
            }
            preference.onChange = { [weak host = inputs.host] value in
                host?.enqueueAfterUpdate { scheme.setValue(value) }
            }
            preference.isEager = true
            inputs.subgraph.onDestroy { [weak host = inputs.host] in
                host?.enqueueAfterUpdate { scheme.setValue(nil) }
            }
        }
        if needsBack {
            entry.back = outputs.preferences.attribute(for: NavigationBackKey.self, in: inputs.subgraph)
            entry.back?.isEager = true
        } else {
            entry.back = nil
        }
        let host = inputs.host
        if let appearance = outputs.preferences.attribute(for: PresentationAppearanceKey.self, in: inputs.subgraph) {
            let observer = Attribute<PresentationAppearance>(inputs.subgraph, isEqual: { $0 == $1 }) { appearance.value }
            observer.onChange = { [unowned host] value in
                // The chrome reads preferences after layout. Carry a bound
                // phone detent's animation across that update boundary once
                // the presentation has published its initial selection.
                let transaction = host.currentTransaction
                let previous = entry.appearance.detents?.selected
                let next = value.detents?.selected
                let animation: Animation? = if needsBack, kind == .sheet, let previous, let next,
                                               previous != next, !transaction.disablesAnimations {
                    transaction.animation
                } else {
                    nil
                }
                host.enqueueAfterUpdate {
                    if let animation {
                        withAnimation(animation) { entry.appearanceBox.appearance = value }
                    } else {
                        entry.appearanceBox.appearance = value
                    }
                }
            }
            observer.isEager = true
        }
        if desktopToolbar {
            // The sheet shows its own toolbar items (`_SheetActionBar`); the window's toolbar doesn't get them.
            if let items = outputs.preferences.attribute(for: ToolbarItemsKey.self, in: inputs.subgraph) {
                let observer = Attribute<[ToolbarEntry]>(inputs.subgraph, isEqual: { $0 == $1 }) { items.value }
                observer.onChange = { [unowned host] value in host.enqueueAfterUpdate { entry.toolbar.setValue(value) } }
                observer.isEager = true
            }
            if inputs.requests(ToolbarItemsKey.self) {
                outputs.preferences[ToolbarItemsKey.self] = Attribute(inputs.subgraph, value: [], isEqual: { $0 == $1 })
            }
        }
        return outputs
    }
}

extension _PresentationContent: _GraphComparable {
    nonisolated static func _isIdentical(_ lhs: _PresentationContent, _ rhs: _PresentationContent) -> Bool {
        _onMainActor { lhs.entry === rhs.entry }
    }
}

struct _PresentationChrome: View {
    let entry: PresentationEntry
    let family: InterfaceFamily
    let insets: EdgeInsets
    let bottomInset: CGFloat
    let anchor: CGRect?
    /// Under another presentation: a screen reader doesn't read it.
    var isCovered = false
    var resolvedKind: PresentationEntry.Kind? = nil
    @Environment(\.layoutDirection) private var direction
    private var kind: PresentationEntry.Kind { resolvedKind ?? entry.activeKind }

    var body: some View {
        chrome.accessibilityHidden(isCovered)
            .accessibilityAddTraits(family == .phone && kind == .sheet ? [] : .isModal)
            .accessibilityAction(.escape) { entry.interactiveDismiss() }
            ._unsupported(entry.appearance.contentInteraction != .automatic && (kind != .sheet || family != .phone),
                          "presentationContentInteraction requires a phone sheet")
            ._unsupported(entry.appearance.placement != .automatic && kind != .sheet, "presentationPlacement requires a sheet")
            ._unsupported(entry.appearance.compactAdaptation != nil && entry.adaptedKind == nil,
                          "presentationCompactAdaptation requires compact phone presentation chrome")
            ._unsupported(entry.appearance.requestedSizing?.takesAutomaticSize == false && kind != .sheet && kind != .popover,
                          "presentationSizing requires a sheet or popover")
    }

    @ViewBuilder private var chrome: some View {
        let entry = self.entry
        let appearance = entry.appearanceBox.appearance
        let radius = appearance.cornerRadius ?? 10
        switch kind {
        case .sheet where family == .phone:
            PhoneSheet(entry: entry, insets: insets, bottomInset: bottomInset)
        case .sheet:
            let actions = entry.toolbar.value.filter { !$0.isSidebarItem && $0.search == nil && $0.placement != .principal }
            let automatic = appearance.sizing.takesAutomaticSize
            let aligned: Alignment = switch appearance.placement {
            case .leading: direction == .rightToLeft ? .trailing : .leading
            case .trailing: direction == .rightToLeft ? .leading : .trailing
            case .automatic, .center: .center
            }
            ZStack(alignment: aligned) {
                Color.black.opacity(0.25)
                PresentationSizingLayout(sizing: appearance.requestedSizing, automatic: ProposedViewSize(width: 320, height: 160),
                                         history: entry.sizingHistory) {
                    VStack(spacing: 0) {
                        _PresentationContent(entry: entry)
                        if !actions.isEmpty { _SheetActionBar(items: actions) }
                    }
                }
                    .frame(minWidth: automatic ? 320 : nil, minHeight: automatic ? 160 : nil)
                    .background(RoundedRectangle(cornerRadius: radius).fill(appearance.background ?? AnyShapeStyle(Color.controlBackground)))
                    .clipShape(RoundedRectangle(cornerRadius: radius))
                    .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
                    .padding(40)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        case .fullScreenCover where family == .phone:
            _PhoneNavigationLevel(content: AnyView(_PresentationContent(entry: entry)), pop: nil, inlineByDefault: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(insets)
                .background(Rectangle().fill(appearance.background ?? AnyShapeStyle(BackgroundStyle())))
                .contentShape(Rectangle())
                .environment(\.isPhoneSheet, false)
                .transition(.move(edge: .bottom))
        case .fullScreenCover:
            let actions = entry.toolbar.value.filter { !$0.isSidebarItem && $0.search == nil && $0.placement != .principal }
            VStack(spacing: 0) {
                _PresentationContent(entry: entry).frame(maxWidth: .infinity, maxHeight: .infinity)
                if !actions.isEmpty { _SheetActionBar(items: actions) }
            }
            .background(Rectangle().fill(appearance.background ?? AnyShapeStyle(BackgroundStyle())))
            .transition(.move(edge: .bottom))
        case .windowCover:
            _PresentationContent(entry: entry)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .transition(.identity)
        case .alert, .confirmationDialog:
            ZStack {
                Color.black.opacity(0.2)
                _PresentationContent(entry: entry)
                    .padding(20)
                    .frame(width: 280)
                    .background(
                        RoundedRectangle(cornerRadius: 12).fill(Color.controlBackground)
                            .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
                    )
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        case .popover where family == .phone, .menu where family == .phone:
            PhoneAnchoredPresentation(entry: entry, isMenu: kind == .menu, anchor: anchor, insets: insets, isCovered: isCovered)
        case .popover, .menu:
            // A deferred anchor not measured yet: shown once it is (the next update), not at the corner.
            let measuring = anchor == nil && entry.deferredAnchor != nil
            // Content with a background of its own (`presentationBackground(.clear)`) draws the whole card.
            let isCard = appearance.background == nil
            _AnchoredLayout(anchor: anchor ?? .zero, gap: kind == .menu ? 2 : 8, insets: insets) {
                Color.clear.contentShape(Rectangle()).onTapGesture { entry.interactiveDismiss() }
                    // The way out for who does not see that there is an outside. After the content.
                    .accessibilityLabel("Dismiss").accessibilityAddTraits(.isButton).accessibilitySortPriority(-1)
                PresentationSizingLayout(sizing: kind == .popover ? appearance.requestedSizing : nil, automatic: .unspecified,
                                         history: entry.sizingHistory) {
                    _PresentationContent(entry: entry)
                }
                    .padding(!isCard ? 0 : kind == .menu ? 4 : 12)
                    .background(RoundedRectangle(cornerRadius: 8).fill(appearance.background ?? AnyShapeStyle(Color.controlBackground)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isCard ? Color.separator : .clear))
                    .shadow(color: .black.opacity(isCard ? 0.25 : 0), radius: 10, y: 4)
                    .opacity(measuring ? 0 : 1)
            }
        }
    }
}

struct PhoneSheet: View {
    static let maximumWidth: CGFloat = 600

    // The card begins below the top exclusion and may already be clear of
    // side cutouts. Descendants may expand only as far as its clipped edges.
    static func safeAreas(_ host: SafeAreas, width: CGFloat, preferredWidth: CGFloat? = nil, placement: PresentationPlacement = .automatic,
                          direction: LayoutDirection = .leftToRight) -> SafeAreas {
        let outside = max(0, width - min(maximumWidth, preferredWidth ?? width))
        let side = placement == .leading || placement == .trailing
        let touchesLeft = (placement == .leading) == (direction == .leftToRight)
        let left = side ? (touchesLeft ? 0 : outside) : outside / 2
        let margins = EdgeInsets(leading: left, trailing: outside - left).physical(direction)
        var card = host.ignoring(.all, edges: .top)
        card.origin = EdgeInsets(top: host.combined.top, leading: margins.leading, trailing: margins.trailing)
        for edge in [Edge.leading, .trailing] {
            card.container[edge] = max(0, host.container[edge] - margins[edge])
            card.keyboard[edge] = max(0, host.keyboard[edge] - margins[edge])
        }
        return card
    }

    let entry: PresentationEntry
    let insets: EdgeInsets
    let bottomInset: CGFloat
    @Environment(\.self) var environment
    @State var selected: PresentationDetent?
    @State var drag: CGFloat?
    @State var closing = false
    @State var visit = 0
}

/// A sheet's toolbar items along its bottom edge, as macOS shows them: other items leading, then destructive,
/// cancellation and confirmation actions trailing.
struct _SheetActionBar: View {
    let items: [ToolbarEntry]

    private static let trailing: [ToolbarItemPlacement] = [.destructiveAction, .cancellationAction, .confirmationAction]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items.filter { !Self.trailing.contains($0.placement) }, id: \.id) { item($0) }
            Spacer(minLength: 0)
            ForEach(Self.trailing, id: \.self) { placement in
                ForEach(items.filter { $0.placement == placement }, id: \.id) { item($0) }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func item(_ entry: ToolbarEntry) -> some View {
        entry.content.environment(\.self, entry.environment)
    }
}

extension _PresentationChrome: _GraphComparable {
    nonisolated static func _isIdentical(_ lhs: _PresentationChrome, _ rhs: _PresentationChrome) -> Bool {
        _onMainActor { lhs.entry === rhs.entry && lhs.resolvedKind == rhs.resolvedKind && lhs.family == rhs.family && lhs.insets == rhs.insets &&
            lhs.bottomInset == rhs.bottomInset && lhs.anchor == rhs.anchor && lhs.isCovered == rhs.isCovered }
    }
}

/// Fills the layer with the first subview (backdrop) and places the second below (or above) the
/// anchor rectangle, clamped to the layer bounds.
struct _AnchoredLayout: Layout, Equatable {
    let anchor: CGRect
    let gap: CGFloat
    let insets: EdgeInsets

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 400, height: 400))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard subviews.count == 2 else { return }
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        // Keep the dismissal target full-size. Only the popup needs a safe rectangle.
        let safe = CGRect(x: bounds.minX + insets.leading, y: bounds.minY + insets.top,
                          width: max(0, bounds.width - insets.horizontal), height: max(0, bounds.height - insets.vertical))
        let width = min(max(0, safe.width - 16), 420)
        let height = max(0, safe.height - 16)
        var size = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        if size.height > height {
            size = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: height))
        }
        var x = anchor.midX - size.width / 2
        if size.width < anchor.width + 40 { x = anchor.minX }
        x = min(max(safe.minX + 8, x), safe.maxX - size.width - 8)
        var y = anchor.maxY + gap
        if y + size.height > safe.maxY - 8, anchor.minY - gap - size.height > safe.minY { y = anchor.minY - gap - size.height }
        y = max(safe.minY + 8, min(y, safe.maxY - size.height - 8))
        subviews[1].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
    }
}

// MARK: - Presentation modifiers

public struct _SheetModifier<SheetContent: View>: ViewModifier {
    let isPresented: Binding<Bool>
    let onDismiss: (() -> Void)?
    let content: () -> SheetContent
    let kind: PresentationEntry.Kind
    var arrowEdge: Edge = .top
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let outputs = body(inputs)
        let source = modifier.attribute
        let kind = AnyAttribute.withoutDependencies { source.value.kind }
        let canAdapt = kind == .sheet || kind == .popover || kind == .fullScreenCover
        let hold = canAdapt && inputs.host.renderer.backend.interfaceFamily == .phone
            ? Attribute(inputs.subgraph, value: false, isEqual: { $0 == $1 }) : nil
        // This attribute outlives the presented view. Ordinary view comparison
        // ignores @State initial values, which a new presentation needs again.
        let content = Attribute<SheetContent>(inputs.subgraph, isEqual: { _, _ in false })
        content.setRule { [unowned content] in
            let sheet = source.value
            return observingChanges(invalidating: content) {
                // Preserve the item until its closing animation is complete.
                if let hold, let previous = content.peekValue, hold.value || !sheet.isPresented.wrappedValue { return previous }
                return sheet.content()
            }
        }
        let navigationStyle: @MainActor () -> NavigationTransitionStyle? = {
            AnyView(content.value).navigationTransitionStyle
        }
        inputs.makePresentation(
            kind: kind, arrowEdge: kind == .popover ? source.map(inputs.subgraph) { $0.arrowEdge } : nil,
            holdingSheetContent: hold, navigationStyle: hold == nil ? nil : navigationStyle,
            isPresented: { source.value.isPresented.wrappedValue },
            setPresented: { value in AnyAttribute.withoutDependencies { source.value.isPresented.wrappedValue = value } },
            onDismiss: { AnyAttribute.withoutDependencies { source.peekValue?.onDismiss?() } }
        ) { inputs in
            return SheetContent._makeView(view: _GraphValue(content), inputs: inputs)
        }
        return outputs
    }
}

extension View {
    public func _presentMenu<Items: View>(isPresented: Binding<Bool>, onDismiss: @escaping () -> Void,
                                          @ViewBuilder items: @escaping () -> Items) -> some View {
        modifier(_SheetModifier(isPresented: isPresented, onDismiss: onDismiss,
                                content: { _MenuItems(content: items()) }, kind: .menu))
    }

    public func sheet<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(_SheetModifier(isPresented: isPresented, onDismiss: onDismiss, content: content, kind: .sheet))
    }

    public func sheet<Item: Identifiable, Content: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        let presented = Binding<Bool>(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
        return modifier(_SheetModifier(isPresented: presented, onDismiss: onDismiss, content: {
            Group { if let value = item.wrappedValue { content(value) } }
        }, kind: .sheet))
    }

    /// Covers all of the window, its toolbar (Android's app bar) too.
    public func fullScreenCover<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(_SheetModifier(isPresented: isPresented, onDismiss: onDismiss, content: content, kind: .fullScreenCover))
            .toolbar(isPresented.wrappedValue ? .hidden : .automatic, for: .automatic)
    }

    public func fullScreenCover<Item: Identifiable, Content: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        let presented = Binding<Bool>(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
        return fullScreenCover(isPresented: presented, onDismiss: onDismiss) {
            Group { if let value = item.wrappedValue { content(value) } }
        }
    }

    /// Not in Apple's SwiftUI, whose apps put a window of their own above the scene's for this: covers the window and
    /// everything it presents (sheets, menus, alerts, those that come later too), at once, while `isPresented`. What is
    /// under it gets no touches, keys or shortcuts, and screen readers don't read it. For an app's lock screen.
    public func _windowCover<Content: View>(isPresented: Bool, @ViewBuilder content: @escaping () -> Content) -> some View {
        accessibilityHidden(isPresented)
            .modifier(_SheetModifier(isPresented: .constant(isPresented), onDismiss: nil, content: content, kind: .windowCover))
            .toolbar(isPresented ? .hidden : .automatic, for: .automatic)
    }

    public func popover<Content: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge = .top, @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(_SheetModifier(isPresented: isPresented, onDismiss: nil, content: content, kind: .popover, arrowEdge: arrowEdge))
            ._unsupported(!attachmentAnchor.isBounds, "popover attachmentAnchor")
            ._unsupported(arrowEdge != .top && arrowEdge != .bottom, "popover arrowEdge")
    }

    public func popover<Item: Identifiable, Content: View>(item: Binding<Item?>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge = .top, @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        let presented = Binding<Bool>(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
        return modifier(_SheetModifier(isPresented: presented, onDismiss: nil, content: {
            Group { if let value = item.wrappedValue { content(value) } }
        }, kind: .popover, arrowEdge: arrowEdge))
            ._unsupported(!attachmentAnchor.isBounds, "popover attachmentAnchor")
            ._unsupported(arrowEdge != .top && arrowEdge != .bottom, "popover arrowEdge")
    }

    public func alert<A: View>(_ title: Text, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A) -> some View {
        modifier(_SheetModifier(isPresented: isPresented, onDismiss: nil, content: {
            _DialogContent(title: title, message: nil, actions: AnyView(actions()), vertical: false)
        }, kind: .alert))
    }

    public func alert<A: View, M: View>(_ title: Text, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A, @ViewBuilder message: @escaping () -> M) -> some View {
        modifier(_SheetModifier(isPresented: isPresented, onDismiss: nil, content: {
            _DialogContent(title: title, message: AnyView(message()), actions: AnyView(actions()), vertical: false)
        }, kind: .alert))
    }

    @_disfavoredOverload public func alert<S: StringProtocol, A: View>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A) -> some View {
        alert(Text(title), isPresented: isPresented, actions: actions)
    }

    @_disfavoredOverload public func alert<S: StringProtocol, A: View, M: View>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A, @ViewBuilder message: @escaping () -> M) -> some View {
        alert(Text(title), isPresented: isPresented, actions: actions, message: message)
    }

}

public enum Visibility: CaseIterable, Hashable, Sendable { case automatic, visible, hidden }

public enum PopoverAttachmentAnchor: Sendable {
    case rect(Anchor<CGRect>.Source)
    case point(UnitPoint)

    fileprivate var isBounds: Bool {
        guard case .rect(let source) = self else { return false }
        return source.isBounds
    }
}

extension Anchor.Source: @unchecked Sendable {}

struct _DialogContent: View {
    let title: Text
    let message: AnyView?
    let actions: AnyView
    let vertical: Bool
    @Environment(\.interfaceFamily) private var family
    @Environment(\.dialogIcon) private var icon
    @Environment(\.dialogSeverity) private var severity
    @Environment(\.dialogSuppression) private var suppression

    var body: some View {
        VStack(spacing: 12) {
            if icon != nil || severity == .critical {
                ZStack(alignment: .bottomTrailing) {
                    (icon ?? Image(systemName: "app.dashed")).resizable().scaledToFit().frame(width: 56, height: 56).accessibilityHidden(true)
                    if severity == .critical {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 22)).foregroundStyle(Color.yellow).accessibilityHidden(true)
                    }
                }
            }
            title.font(.headline).multilineTextAlignment(.center)
            if let message {
                message.font(.callout).multilineTextAlignment(.center)
            }
            if let suppression {
                Toggle(isOn: suppression.binding) { suppression.label.font(.callout) }
                    .toggleStyle(.checkbox)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if vertical {
                VStack(spacing: 6) { actions }.buttonStyle(.bordered).frame(maxWidth: .infinity)
            } else if family == .phone, let input = PhoneAlertInputs(actions) {
                input
            } else {
                HStack(spacing: 8) { actions }
            }
        }
    }
}

// MARK: - Menu

public struct Menu<Label: View, Content: View>: View {
    let label: Label
    let content: Content
    let primaryAction: (@MainActor () -> Void)?
    @State private var isPresented = false
    @Environment(\.menuIsBorderless) private var isBorderless
    @Environment(\.menuIndicatorVisibility) private var indicator
    @Environment(\.buttonStyle) private var buttonStyle
    @Environment(\.automaticButtonStyle) private var automaticStyle
    @Environment(\.customButtonStyle) private var customStyle
    @Environment(\.customMenuStyle) private var customMenuStyle
    /// Menus created from a style configuration render natively (not through the style again).
    var fromConfiguration = false

    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.content = content()
        self.label = label()
        self.primaryAction = nil
    }

    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label, primaryAction: @escaping @MainActor () -> Void) {
        self.content = content()
        self.label = label()
        self.primaryAction = primaryAction
    }

    public var body: some View {
        if !fromConfiguration, let customMenuStyle {
            customMenuStyle.make(MenuStyleConfiguration(label: _StyleContent(label), content: _StyleContent(content)))
        } else {
            nativeMenu
        }
    }

    private var nativeMenu: some View {
        Button {
            if let primaryAction { primaryAction() } else { isPresented = true }
        } label: {
            menuLabel
        }
        .transformEnvironment(\.menuActionDismissBehavior) { if primaryAction == nil { $0 = .disabled } }
        .modifier(_OptionalBorderless(isBorderless: isBorderless && customStyle == nil && buttonStyle != .plain))
        .modifier(_SheetModifier(isPresented: $isPresented, onDismiss: nil, content: {
            _MenuItems(content: content)
        }, kind: .menu))
    }

    /// macOS SwiftUI: with a plain or custom button style the menu is just its label, drawn by that
    /// style; borderless buttons add the indicator; otherwise it is a pull-down button showing the
    /// label's title and symbol, filling the proposed width (its label's own layout is ignored).
    /// Where automatic buttons are borderless (iOS) it is just its label too, in the button's tint.
    @ViewBuilder private var menuLabel: some View {
        if customStyle != nil || buttonStyle == .plain || (automaticStyle == .borderless && [.automatic, .borderless].contains(buttonStyle)) {
            label
        } else if buttonStyle == .borderless && !isBorderless {
            // Unlike borderless buttons, the menu's label keeps the primary color.
            HStack(spacing: 9) {
                label
                if indicator != .hidden { _MenuIndicator() }
            }
            .foregroundStyle(.primary)
        } else {
            let (title, symbol) = MenuItems.title(of: label)
            HStack(spacing: 0) {
                if let symbol {
                    _SwiftUICore.Label(title, systemImage: symbol)
                } else {
                    Text(title)
                }
                Spacer(minLength: 6.5)
                if indicator != .hidden { _MenuIndicator() }
            }
            .lineLimit(1)
        }
    }
}

struct _MenuIndicator: View {
    var body: some View {
        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
    }
}

extension Menu where Label == MenuStyleConfiguration.Label, Content == MenuStyleConfiguration.Content {
    /// A native menu from a style configuration (inside custom menu styles).
    public init(_ configuration: MenuStyleConfiguration) {
        self.init(content: { configuration.content }, label: { configuration.label })
        self.fromConfiguration = true
    }
}

extension EnvironmentValues {
    var customMenuStyle: _AnyStyle<MenuStyleConfiguration>? { self[style: MenuStyleConfiguration.self] }
}

extension Menu where Label == Text {
    public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(titleKey) }
    }

    public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content, primaryAction: @escaping @MainActor () -> Void) {
        self.init(content: content, label: { Text(titleKey) }, primaryAction: primaryAction)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content, primaryAction: @escaping @MainActor () -> Void) {
        self.init(content: content, label: { Text(title) }, primaryAction: primaryAction)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(title) }
    }
}

extension Menu where Label == _SwiftUICore.Label<Text, Image> {
    public init(_ titleKey: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { _SwiftUICore.Label(titleKey, systemImage: systemImage) }
    }

    public init(_ titleKey: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content, primaryAction: @escaping @MainActor () -> Void) {
        self.init(content: content, label: { _SwiftUICore.Label(titleKey, systemImage: systemImage) }, primaryAction: primaryAction)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, @ViewBuilder content: () -> Content, primaryAction: @escaping @MainActor () -> Void) {
        self.init(content: content, label: { _SwiftUICore.Label(title, systemImage: systemImage) }, primaryAction: primaryAction)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { _SwiftUICore.Label(title, systemImage: systemImage) }
    }
}

private struct MenuAnchorKey: EnvironmentKey { static let defaultValue: CGRect? = nil }

extension EnvironmentValues {
    fileprivate var menuAnchor: CGRect? {
        get { self[MenuAnchorKey.self] }
        set { self[MenuAnchorKey.self] = newValue }
    }
}

struct _MenuItems<Content: View>: View {
    let content: Content
    @Environment(\.menuAnchor) private var anchor
    @Environment(\.menuOrder) private var order
    @State private var above = false
    @Environment(\.interfaceFamily) private var family

    var body: some View {
        if family == .phone {
            PhoneMenuItems(content: content, anchor: anchor)
        } else {
            MenuColumn(reverse: above && order != .fixed) { content }
                .onGeometryChange(for: Bool.self) { proxy in
                    guard let anchor else { return false }
                    return proxy.frame(in: .global).maxY <= anchor.minY
                } action: { above = $0 }
                .buttonStyle(_MenuItemButtonStyle())
                .frame(minWidth: 140, alignment: .leading)
        }
    }
}

private struct MenuColumn: Layout, Equatable {
    let reverse: Bool
    private let stack = _VStackLayout(alignment: .leading, spacing: 0)
    static var layoutProperties: LayoutProperties { _VStackLayout.layoutProperties }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        var stackCache = stack.makeCache(subviews: subviews)
        return stack.sizeThatFits(proposal: proposal, subviews: subviews, cache: &stackCache)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let rows = reverse ? LayoutSubviews(elements: subviews.elements.reversed(), layoutDirection: subviews.layoutDirection) : subviews
        var stackCache = stack.makeCache(subviews: rows)
        stack.placeSubviews(in: bounds, proposal: proposal, subviews: rows, cache: &stackCache)
    }
}

struct _MenuItemButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 4).fill(configuration.isPressed ? Color.accentColor : Color.clear))
            .foregroundStyle(configuration.isPressed ? Color.white : Color.primary)
    }
}

public struct _ContextMenuModifier<MenuContent: View>: ViewModifier {
    let menu: () -> MenuContent
    var preview: (() -> AnyView)? = nil
    @State private var isPresented = false
    @Environment(\.interfaceFamily) private var family

    public func body(content: Content) -> some View {
        content
            .modifier(_SecondaryClickModifier { _ in
                if MenuContent.self != EmptyView.self { isPresented = true }
            })
            .modifier(_SheetModifier(isPresented: $isPresented, onDismiss: nil, content: { presentedMenu }, kind: .menu))
    }

    @ViewBuilder private var presentedMenu: some View {
        if let preview, family == .phone {
            VStack(spacing: 16) {
                preview()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .allowsHitTesting(false)
                PhoneMenuCard { _MenuItems(content: menu()) }
            }
            .presentationBackground(Color.clear)
        } else {
            _MenuItems(content: menu())
                .preference(key: PhoneMenuPlacementKey.self, value: .beside)
        }
    }
}

struct _SecondaryClickModifier: PlatformEffectModifier {
    static var hasActions: Bool { true }
    let action: @MainActor (CGPoint?) -> Void
    static var pathComponent: String { "contextMenu" }
    func effect(size: CGSize) -> DisplayEffect { .opacity(1) }
    func actions(modifier: Attribute<Self>) -> RenderActions {
        var actions = RenderActions()
        actions.secondaryClick = { [weak modifier] point in
            guard let modifier else { return }
            AnyAttribute.withoutDependencies { modifier.value.action(point) }
        }
        return actions
    }
}

extension View {
    public func contextMenu<M: View>(@ViewBuilder menuItems: @escaping () -> M) -> some View {
        modifier(_ContextMenuModifier(menu: menuItems))
    }

    public func contextMenu<M: View, P: View>(@ViewBuilder menuItems: @escaping () -> M, @ViewBuilder preview: @escaping () -> P) -> some View {
        modifier(_ContextMenuModifier(menu: menuItems, preview: { AnyView(preview()) }))
    }

    /// What opens a context menu (a secondary click, a long press where there is only touch), for a menu the app draws
    /// itself. The point is in the view's coordinates; nil when the backend doesn't know it.
    public func _onSecondaryClick(perform action: @escaping @MainActor (CGPoint?) -> Void) -> some View {
        modifier(_SecondaryClickModifier(action: action))
    }
}

/// `.menuStyle(.borderlessButton)`: the menu's button has no bezel.
struct _OptionalBorderless: ViewModifier {
    let isBorderless: Bool
    func body(content: Content) -> some View {
        if isBorderless { content.buttonStyle(.borderless) } else { content }
    }
}

// MARK: - Legacy Alert / ActionSheet values

/// Mirrors the pre-iOS 15 `Alert` value (shown with the modern alert presentation).
public struct Alert {
    public struct Button {
        enum Role { case `default`, cancel, destructive }
        let label: Text
        let role: Role
        let action: (() -> Void)?

        public static func `default`(_ label: Text, action: (() -> Void)? = {}) -> Button { Button(label: label, role: .default, action: action) }
        public static func cancel(_ label: Text, action: (() -> Void)? = {}) -> Button { Button(label: label, role: .cancel, action: action) }
        public static func cancel(_ action: (() -> Void)? = {}) -> Button { Button(label: Text("Cancel"), role: .cancel, action: action) }
        public static func destructive(_ label: Text, action: (() -> Void)? = {}) -> Button { Button(label: label, role: .destructive, action: action) }
    }

    let title: Text
    let message: Text?
    let buttons: [Button]

    public init(title: Text, message: Text? = nil, dismissButton: Button? = nil) {
        self.title = title
        self.message = message
        self.buttons = [dismissButton ?? .default(Text("OK"))]
    }

    public init(title: Text, message: Text? = nil, primaryButton: Button, secondaryButton: Button) {
        self.title = title
        self.message = message
        self.buttons = [primaryButton, secondaryButton]
    }

    @MainActor @ViewBuilder var actions: some View {
        ForEach(buttons.indices, id: \.self) { index in
            let button = buttons[index]
            _SwiftUICore.Button(role: button.role == .cancel ? .cancel : button.role == .destructive ? .destructive : nil) {
                button.action?()
            } label: {
                button.label
            }
        }
    }
}

public struct ActionSheet {
    let alert: Alert
    public init(title: Text, message: Text? = nil, buttons: [Alert.Button] = [.cancel()]) {
        var alert = Alert(title: title, message: message)
        alert = Alert(title: title, message: message, buttons: buttons)
        self.alert = alert
    }
}

extension Alert {
    init(title: Text, message: Text?, buttons: [Button]) {
        self.title = title
        self.message = message
        self.buttons = buttons
    }
}

extension View {
    public func alert(isPresented: Binding<Bool>, content: () -> Alert) -> some View {
        let alert = content()
        return self.alert(alert.title, isPresented: isPresented) {
            alert.actions
        } message: {
            if let message = alert.message { message }
        }
    }

    public func alert<Item: Identifiable>(item: Binding<Item?>, content: @escaping (Item) -> Alert) -> some View {
        let isPresented = Binding<Bool>(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
        let alert = item.wrappedValue.map(content)
        return self.alert(alert?.title ?? Text(""), isPresented: isPresented) {
            if let alert { alert.actions }
        } message: {
            if let message = alert?.message { message }
        }
    }

    public func actionSheet(isPresented: Binding<Bool>, content: () -> ActionSheet) -> some View {
        alert(isPresented: isPresented) { content().alert }
    }
}
