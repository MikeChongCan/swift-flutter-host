#if canImport(AppKit)
import AppKit
import _SwiftUICore

@MainActor
private final class WindowNativeToolbar: NSToolbar {
    var onDisplayModeChange: ((DisplayMode) -> Void)?

    override var displayMode: DisplayMode {
        get { super.displayMode }
        set {
            let previous = super.displayMode
            super.displayMode = newValue
            let applied = super.displayMode
            if applied != previous { onDisplayModeChange?(applied) }
        }
    }
}

/// Mirrors a root's `WindowToolbar` into the window's `NSToolbar` (unified style, like SwiftUI on
/// macOS): a sidebar toggle for split views, the title aligned past the sidebar, plain buttons as
/// native toolbar items, other content as hosted views.
@MainActor
final class WindowToolbarController: NSObject, NSToolbarDelegate {
    private weak var window: NSWindow?
    private weak var host: GraphHostingView?
    private var current = WindowToolbar()
    private var identifiers: [NSToolbarItem.Identifier] = []
    private var allowedIdentifiers: [NSToolbarItem.Identifier] = []
    private var customizationID: String?
    private var entries: [NSToolbarItem.Identifier: ToolbarEntry] = [:]
    private var hostedViews: [NSToolbarItem.Identifier: NSHostingView<AnyView>] = [:]
    private var visibilityPriorities: [ToolbarItemVisibilityPriority: NSToolbarItem.VisibilityPriority] = [:]
    private var reportedUnsupportedPriority = false
    private var reportedUnsupportedPlacement = false
    private var reportedCustomizationOptions = false
    private var alignsNaturalTitle = true

    static let toggleSidebar = NSToolbarItem.Identifier("SwiftUI.toggleSidebar")
    static let sidebarSpacer = NSToolbarItem.Identifier("SwiftUI.sidebarSpacer")
    static let title = NSToolbarItem.Identifier("SwiftUI.title")
    private static let alignedTitle = NSToolbarItem.Identifier("SwiftUI.alignedTitle")

    /// The window title, drawn as an item so it can follow the sidebar like SwiftUI's.
    private let titleLabel = NSTextField(labelWithString: "")
    /// Pushes the title (and navigation items) past the sidebar column.
    private let spacerView = NSView()
    private var spacerWidth: NSLayoutConstraint?
    private let alignedTitleLabel = NSTextField(labelWithString: "")
    private var alignedTitleInset: NSLayoutConstraint?
    private lazy var alignedTitleView: NSStackView = {
        let inset = NSView()
        inset.translatesAutoresizingMaskIntoConstraints = false
        let width = inset.widthAnchor.constraint(equalToConstant: 1)
        width.isActive = true
        inset.heightAnchor.constraint(equalToConstant: 1).isActive = true
        alignedTitleInset = width
        let view = NSStackView(views: [inset, alignedTitleLabel])
        view.orientation = .horizontal
        view.alignment = .centerY
        view.spacing = 0
        return view
    }()
    private var observations: [NSKeyValueObservation] = []
    private var notificationTokens: [NSObjectProtocol] = []
    private var updatesToolbar = false
    private var checksRequiredItems = false

    init(window: NSWindow, host: GraphHostingView) {
        self.window = window
        self.host = host
        super.init()
        for label in [titleLabel, alignedTitleLabel] {
            label.font = .systemFont(ofSize: 15, weight: .bold)
            label.lineBreakMode = .byTruncatingTail
            label.stringValue = window.title
        }
        spacerView.translatesAutoresizingMaskIntoConstraints = false
        let width = spacerView.widthAnchor.constraint(equalToConstant: 1)
        width.isActive = true
        spacerView.heightAnchor.constraint(equalToConstant: 1).isActive = true
        spacerWidth = width
        observations.append(window.observe(\.title, options: [.new]) { [weak self] window, _ in
            MainActor.assumeIsolated {
                self?.titleLabel.stringValue = window.title
                self?.alignedTitleLabel.stringValue = window.title
                window.toolbar?.items.first {
                    $0.itemIdentifier == Self.title || $0.itemIdentifier == Self.alignedTitle
                }?.menuFormRepresentation?.title = window.title
            }
        })
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didResizeNotification] {
            notificationTokens.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateTitleColor()
                    self?.scheduleAlignment()
                }
            })
        }
        updateTitleColor()
    }

    private func updateTitleColor() {
        let color: NSColor = window?.isKeyWindow == true ? .labelColor : .tertiaryLabelColor
        titleLabel.textColor = color
        alignedTitleLabel.textColor = color
    }

    private var alignmentScheduled = false

    private func scheduleAlignment() {
        guard !alignmentScheduled else { return }
        alignmentScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.alignmentScheduled = false
                self?.alignToSidebar()
            }
        }
    }

    /// SwiftUI places the title (after navigation items) 10pt past the sidebar column.
    private func alignToSidebar() {
        guard current.chrome.hasSidebar, alignsNaturalTitle else { return }
        window?.contentView?.superview?.layoutSubtreeIfNeeded()
        let label = current.labelStyle == nil ? titleLabel : alignedTitleLabel
        let inset = current.labelStyle == nil ? spacerWidth : alignedTitleInset
        guard label.window != nil, let inset else { return }
        let target = current.chrome.isSidebarVisible ? current.chrome.sidebarWidth + 10 : 0
        let actual = label.convert(label.bounds, to: nil).minX
        let width = max(0, inset.constant + target - actual)
        if abs(width - inset.constant) > 0.5 {
            inset.constant = width
            scheduleAlignment()
        }
    }

    func update(_ toolbar: WindowToolbar) {
        guard let window else { return }
        current = toolbar
        if toolbar.isEmpty {
            if window.toolbar != nil {
                window.toolbar?.delegate = nil
                window.toolbar = nil
                window.titleVisibility = .visible
            }
            return
        }
        let previousDefaults = identifiers
        let previousAllowed = Set(allowedIdentifiers)
        let previousCustomization = customizationID
        customizationID = toolbar.items.lazy.compactMap { $0.customization?.toolbarID }.first
        let nativeID = NSToolbar.Identifier(customizationID.map { "SwiftUI.WindowToolbar.\($0)" } ?? "SwiftUI.WindowToolbar")
        let createsToolbar = window.toolbar?.identifier != nativeID
        updatesToolbar = true
        defer { updatesToolbar = false }
        var newEntries: [NSToolbarItem.Identifier: ToolbarEntry] = [:]
        var ids: [NSToolbarItem.Identifier] = []
        var allowed: [NSToolbarItem.Identifier] = []
        let invalidPlacements: Set<ToolbarItemPlacement> = [.keyboard, .bottomBar, .status]
        if !reportedUnsupportedPlacement && toolbar.items.contains(where: { $0.defaultItemKind != nil && invalidPlacements.contains($0.placement) }) {
            reportedUnsupportedPlacement = true
            print("[SwiftUI] DefaultToolbarItem needs a window toolbar placement on AppKit.")
        }
        if !reportedCustomizationOptions && toolbar.items.contains(where: { entry in
            guard let customization = entry.customization else { return false }
            return !customization.options.isEmpty || customization.toolbarID != customizationID
        }) {
            reportedCustomizationOptions = true
            print("[SwiftUI] An AppKit window supports one customizable toolbar and native palette options.")
        }
        // Like SwiftUI, a window shows one search field (the first).
        var seenSearch = false
        let items = relocatingToolbarSearch(toolbar.items, phone: false).filter { entry in
            if entry.defaultItemKind != nil && invalidPlacements.contains(entry.placement) { return false }
            guard entry.search != nil else { return true }
            defer { seenSearch = true }
            return !seenSearch
        }
        let priorities = Set(items.compactMap { $0.button == nil ? nil : $0.visibilityPriority }).union([.automatic]).sorted()
        let standardIndex = priorities.firstIndex(of: .automatic) ?? 0
        let standardPriority = NSToolbarItem.VisibilityPriority.standard.rawValue
        visibilityPriorities = Dictionary(uniqueKeysWithValues: priorities.enumerated().map { index, priority in
            (priority, NSToolbarItem.VisibilityPriority(rawValue: standardPriority + index - standardIndex))
        })
        if !reportedUnsupportedPriority && items.contains(where: { $0.visibilityPriority != nil && $0.button == nil }) {
            reportedUnsupportedPriority = true
            print("[SwiftUI] visibilityPriority needs a native menu action in an AppKit toolbar.")
        }
        func append(_ id: NSToolbarItem.Identifier, visible: Bool = true) {
            if !allowed.contains(id) { allowed.append(id) }
            if visible { ids.append(id) }
        }
        let titleRequest = items.first { $0.defaultItemKind == .title }
        let sidebarRequest = items.first { $0.defaultItemKind == .sidebarToggle }
        alignsNaturalTitle = titleRequest == nil && !toolbar.chrome.removesTitle
        let embedsSidebarInset = toolbar.chrome.hasSidebar && toolbar.labelStyle != nil && alignsNaturalTitle
        func add(_ entry: ToolbarEntry) {
            if let kind = entry.defaultItemKind {
                if kind == .title && entry.id == titleRequest?.id { append(Self.title) }
                if kind == .sidebarToggle && toolbar.chrome.hasSidebar && entry.id == sidebarRequest?.id {
                    append(Self.toggleSidebar)
                }
                return
            }
            if let spacer = entry.spacerSizing {
                append(spacer == .flexible ? .flexibleSpace : .space)
                return
            }
            let id = NSToolbarItem.Identifier("SwiftUI.item.\(entry.id)")
            guard newEntries[id] == nil else { return }
            newEntries[id] = entry
            let customization = entry.customization
            let hasDefaultVisibility = customization?.toolbarID == customizationID
            append(id, visible: !hasDefaultVisibility || customization?.isInitiallyVisible != false)
        }
        if toolbar.chrome.hasSidebar {
            if sidebarRequest == nil && !toolbar.chrome.removesSidebarToggle { append(Self.toggleSidebar) }
            items.filter(\.isSidebarItem).forEach(add)
            // Put padding inside the actionable title item when users can pick
            // a label style. A separate custom spacer prevents Text Only mode.
            if alignsNaturalTitle && !embedsSidebarInset { append(Self.sidebarSpacer) }
        }
        let main = items.filter { !$0.isSidebarItem }
        main.filter { $0.placement == .navigation || $0.placement == .cancellationAction || $0.placement == .topBarLeading }.forEach(add)
        if alignsNaturalTitle { append(embedsSidebarInset ? Self.alignedTitle : Self.title) }
        let principal = main.filter { $0.placement == .principal }
        if !principal.isEmpty {
            append(.flexibleSpace)
            principal.forEach(add)
        }
        let trailing = main.filter { ![.navigation, .cancellationAction, .topBarLeading, .principal].contains($0.placement) }
        if !trailing.isEmpty || !principal.isEmpty { append(.flexibleSpace) }
        trailing.forEach(add)

        identifiers = ids
        allowedIdentifiers = allowed
        entries = newEntries
        hostedViews = hostedViews.filter { newEntries[$0.key] != nil }
        if createsToolbar {
            window.toolbar?.delegate = nil
            let native = WindowNativeToolbar(identifier: nativeID)
            native.delegate = self
            native.displayMode = .iconOnly
            native.autosavesConfiguration = customizationID != nil
            native.allowsUserCustomization = customizationID != nil
            window.toolbarStyle = .unified
            window.titleVisibility = .hidden
            window.toolbar = native
            native.onDisplayModeChange = { [weak self] mode in self?.displayModeChanged(mode) }
        }
        if let native = window.toolbar {
            if customizationID != nil {
                if native.items.isEmpty { rebuild() }
                reconcileCustomization(native, knownIDs: createsToolbar ? Set(allowed) : previousAllowed)
            } else if createsToolbar || previousDefaults != ids || previousCustomization != nil {
                rebuild()
            }
            refreshItems()
            let allowsDisplayModeChanges = toolbar.labelStyleSelection != nil || (customizationID != nil && toolbar.labelStyle == nil)
            if #available(macOS 15, *) {
                native.allowsDisplayModeCustomization = allowsDisplayModeChanges
                native.allowsUserCustomization = customizationID != nil
            } else {
                native.allowsUserCustomization = customizationID != nil || allowsDisplayModeChanges
            }
            if let style = toolbar.labelStyle {
                let mode = Self.displayMode(style)
                if native.displayMode != mode { native.displayMode = mode }
            } else if customizationID == nil && native.displayMode != .iconOnly {
                native.displayMode = .iconOnly
            }
        }
        scheduleAlignment()
    }

    private static func displayMode(_ style: ToolbarLabelStyle) -> NSToolbar.DisplayMode {
        switch style {
        case .iconOnly: .iconOnly
        case .titleAndIcon: .iconAndLabel
        case .titleOnly: .labelOnly
        default: .default
        }
    }

    private func displayModeChanged(_ mode: NSToolbar.DisplayMode) {
        guard !updatesToolbar, let selection = current.labelStyleSelection else { return }
        let style: ToolbarLabelStyle = switch mode {
        case .iconOnly: .iconOnly
        case .iconAndLabel: .titleAndIcon
        case .labelOnly: .titleOnly
        default: .automatic
        }
        if selection.wrappedValue != style { selection.wrappedValue = style }
    }

    // Replaces all items (identifier lists changed).
    private func rebuild() {
        guard let nsToolbar = window?.toolbar else { return }
        while !nsToolbar.items.isEmpty { nsToolbar.removeItem(at: 0) }
        for (index, id) in identifiers.enumerated() { nsToolbar.insertItem(withItemIdentifier: id, at: index) }
    }

    private func refreshItems() {
        guard let nsToolbar = window?.toolbar else { return }
        for item in nsToolbar.items {
            if let entry = entries[item.itemIdentifier] { configure(item, with: entry) }
        }
    }

    private func reconcileCustomization(_ toolbar: NSToolbar, knownIDs: Set<NSToolbarItem.Identifier>) {
        let supported = Set(allowedIdentifiers)
        for (index, item) in toolbar.items.enumerated().reversed() where !supported.contains(item.itemIdentifier) {
            toolbar.removeItem(at: index)
        }
        let fixed = toolbarImmovableItemIdentifiers(toolbar)
        var visible = Set(toolbar.items.map(\.itemIdentifier))
        for (position, id) in identifiers.enumerated() where !visible.contains(id) {
            if fixed.contains(id) || entries[id]?.customization?.behavior == .reorderable || !knownIDs.contains(id) {
                toolbar.insertItem(withItemIdentifier: id, at: min(position, toolbar.items.count))
                visible.insert(id)
            }
        }
    }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { allowedIdentifiers }

    func toolbarImmovableItemIdentifiers(_ toolbar: NSToolbar) -> Set<NSToolbarItem.Identifier> {
        Set(identifiers.filter { id in
            if id == .space || id == .flexibleSpace { return false }
            guard let item = entries[id]?.customization, item.toolbarID == customizationID else { return true }
            return item.behavior == .disabled
        })
    }

    func toolbarDidRemoveItem(_ notification: Notification) {
        guard !updatesToolbar, !checksRequiredItems, customizationID != nil else { return }
        checksRequiredItems = true
        // Moving an item can produce a remove followed by an insert. Wait until
        // the native editor has finished that operation before restoring items.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.checksRequiredItems = false
            guard let toolbar = self.window?.toolbar, self.customizationID != nil else { return }
            self.updatesToolbar = true
            self.reconcileCustomization(toolbar, knownIDs: Set(self.allowedIdentifiers))
            self.updatesToolbar = false
        }
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        if id == Self.title || id == Self.alignedTitle {
            item.view = id == Self.title ? titleLabel : alignedTitleView
            item.label = "Title"
            item.isBordered = false
            // AppKit uses the menu representation for a custom view in Text Only mode.
            let titleEntry = NSMenuItem(title: titleLabel.stringValue,
                                        action: #selector(NSWindow.makeKeyAndOrderFront(_:)), keyEquivalent: "")
            titleEntry.target = window
            item.menuFormRepresentation = titleEntry
            return item
        }
        if id == Self.sidebarSpacer {
            item.view = spacerView
            item.isBordered = false
            return item
        }
        if id == Self.toggleSidebar {
            item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Toggle Sidebar")
            item.label = "Toggle Sidebar"
            item.toolTip = "Hide or show the Sidebar"
            item.isBordered = true
            item.target = self
            item.action = #selector(toggleSidebar(_:))
            return item
        }
        guard let entry = entries[id] else { return nil }
        configure(item, with: entry, cacheHostedView: flag)
        return item
    }

    private func configure(_ item: NSToolbarItem, with entry: ToolbarEntry, cacheHostedView: Bool = true) {
        let priority = entry.button.flatMap { _ in visibilityPriorities[entry.visibilityPriority ?? .automatic] } ?? .standard
        if item.visibilityPriority != priority { item.visibilityPriority = priority }
        if let button = entry.button {
            item.view = nil
            if let name = button.systemImage {
                item.image = NSImage(systemSymbolName: name, accessibilityDescription: button.title ?? button.help)
                item.title = ""
            } else {
                item.image = nil
                item.title = button.title ?? ""
            }
            item.label = button.title ?? button.help ?? ""
            item.toolTip = button.help
            item.isBordered = true
            item.isEnabled = button.isEnabled
            item.autovalidates = false
            item.target = self
            item.action = #selector(performItem(_:))
            item.isNavigational = entry.placement == .navigation
        } else {
            let view = AnyView(entry.content.environment(\.self, entry.environment))
            let hosted = (cacheHostedView ? hostedViews[item.itemIdentifier] : nil) ?? NSHostingView(rootView: view)
            hosted.rootView = view
            if cacheHostedView { hostedViews[item.itemIdentifier] = hosted }
            hosted.frame.size = hosted.sizeThatFits(.unspecified)
            item.view = hosted
        }
    }

    @objc private func performItem(_ sender: NSToolbarItem) {
        entries[sender.itemIdentifier]?.button?.action()
    }

    @objc private func toggleSidebar(_ sender: Any?) {
        current.chrome.toggleSidebar?()
    }
}
#endif
