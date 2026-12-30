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
    private var entries: [NSToolbarItem.Identifier: ToolbarEntry] = [:]
    private var hostedViews: [NSToolbarItem.Identifier: NSHostingView<AnyView>] = [:]
    private var visibilityPriorities: [ToolbarItemVisibilityPriority: NSToolbarItem.VisibilityPriority] = [:]
    private var reportedUnsupportedPriority = false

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
    private var setsDisplayMode = false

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
        guard current.chrome.hasSidebar else { return }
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
                window.toolbar = nil
                window.titleVisibility = .visible
            }
            return
        }
        if window.toolbar == nil {
            let nsToolbar = WindowNativeToolbar(identifier: "SwiftUI.WindowToolbar")
            nsToolbar.delegate = self
            nsToolbar.displayMode = .iconOnly
            nsToolbar.allowsUserCustomization = false
            window.toolbarStyle = .unified
            window.titleVisibility = .hidden
            window.toolbar = nsToolbar
            nsToolbar.onDisplayModeChange = { [weak self] mode in self?.displayModeChanged(mode) }
        }

        var newEntries: [NSToolbarItem.Identifier: ToolbarEntry] = [:]
        var ids: [NSToolbarItem.Identifier] = []
        // Like SwiftUI, a window shows one search field (the first).
        var seenSearch = false
        let items = toolbar.items.filter { entry in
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
        func add(_ entry: ToolbarEntry) {
            let id = NSToolbarItem.Identifier("SwiftUI.item.\(entry.id)")
            newEntries[id] = entry
            ids.append(id)
        }
        let embedsSidebarInset = toolbar.chrome.hasSidebar && toolbar.labelStyle != nil
        if toolbar.chrome.hasSidebar {
            if !toolbar.chrome.removesSidebarToggle { ids.append(Self.toggleSidebar) }
            items.filter(\.isSidebarItem).forEach(add)
            // Put padding inside the actionable title item when users can pick
            // a label style. A separate custom spacer prevents Text Only mode.
            if !embedsSidebarInset { ids.append(Self.sidebarSpacer) }
        }
        let main = items.filter { !$0.isSidebarItem }
        main.filter { $0.placement == .navigation || $0.placement == .cancellationAction || $0.placement == .topBarLeading }.forEach(add)
        ids.append(embedsSidebarInset ? Self.alignedTitle : Self.title)
        let principal = main.filter { $0.placement == .principal }
        if !principal.isEmpty {
            ids.append(.flexibleSpace)
            principal.forEach(add)
        }
        let trailing = main.filter { ![.navigation, .cancellationAction, .topBarLeading, .principal].contains($0.placement) }
        if !trailing.isEmpty || !principal.isEmpty { ids.append(.flexibleSpace) }
        trailing.forEach(add)

        setsDisplayMode = true
        defer { setsDisplayMode = false }
        entries = newEntries
        if ids != identifiers {
            identifiers = ids
            hostedViews = hostedViews.filter { newEntries[$0.key] != nil }
            rebuild()
        } else {
            refreshItems()
        }
        if let native = window.toolbar {
            let allowsDisplayModeChanges = toolbar.labelStyleSelection != nil
            if #available(macOS 15, *) {
                native.allowsDisplayModeCustomization = allowsDisplayModeChanges
            } else {
                native.allowsUserCustomization = allowsDisplayModeChanges
            }
            let mode = toolbar.labelStyle.map { Self.displayMode($0) } ?? .iconOnly
            if native.displayMode != mode { native.displayMode = mode }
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
        guard !setsDisplayMode, let selection = current.labelStyleSelection else { return }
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

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }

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
        configure(item, with: entry)
        return item
    }

    private func configure(_ item: NSToolbarItem, with entry: ToolbarEntry) {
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
            if let hosted = hostedViews[item.itemIdentifier] {
                hosted.rootView = view
            } else {
                let hosted = NSHostingView(rootView: view)
                hostedViews[item.itemIdentifier] = hosted
                item.view = hosted
            }
            if let hosted = hostedViews[item.itemIdentifier] {
                let size = hosted.sizeThatFits(.unspecified)
                hosted.frame.size = size
            }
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
