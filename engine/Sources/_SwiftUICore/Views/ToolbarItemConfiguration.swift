/// The horizontal sizing of a standard toolbar gap.
public struct SpacerSizing: Equatable, Sendable {
    private let expands: Bool

    public static let fixed = Self(expands: false)
    public static let flexible = Self(expands: true)
}

public struct ToolbarCustomizationBehavior: Equatable, Sendable {
    private let value: Int

    public static let `default` = Self(value: 0)
    public static let disabled = Self(value: 1)
    public static let reorderable = Self(value: 2)
}

public struct ToolbarCustomizationOptions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let alwaysAvailable = Self(rawValue: 1 << 0)
}

package struct ToolbarItemCustomization: Equatable {
    package let toolbarID: String
    package var behavior = ToolbarCustomizationBehavior.default
    package var defaultVisibility = Visibility.automatic
    package var options: ToolbarCustomizationOptions = []

    package var isInitiallyVisible: Bool { behavior != .default || defaultVisibility != .hidden }
}

struct ToolbarSpacerView: View {
    let sizing: SpacerSizing

    var body: some View {
        Group {
            if sizing == .flexible { Spacer(minLength: 0) }
            else { Color.clear.frame(width: 8, height: 1) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Places an existing system component in a toolbar position.
public struct DefaultToolbarItem: ToolbarContent {
    let kind: ToolbarDefaultItemKind
    let placement: ToolbarItemPlacement

    public nonisolated init(kind: ToolbarDefaultItemKind, placement: ToolbarItemPlacement = .automatic) {
        self.kind = kind
        self.placement = placement
    }

    public var body: Never { primitiveBody(Self.self) }

    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {
        items.append((placement, DefaultToolbarItemRequest(kind: kind)))
    }
}

struct DefaultToolbarItemRequest: View {
    let kind: ToolbarDefaultItemKind
    var body: some View { EmptyView() }
}

enum PhoneToolbarSearchPlacement: EnvironmentKey, PreferenceKey {
    static let defaultValue: ToolbarItemPlacement? = nil

    static func reduce(value: inout ToolbarItemPlacement?, nextValue: () -> ToolbarItemPlacement?) {
        value = value ?? nextValue()
    }

    static func placement(for request: ToolbarItemPlacement) -> ToolbarItemPlacement? {
        switch request {
        case .automatic, .bottomBar: .bottomBar
        case .principal: .principal
        default: nil
        }
    }
}

extension EnvironmentValues {
    var _phoneToolbarSearchPlacement: ToolbarItemPlacement? {
        get { self[PhoneToolbarSearchPlacement.self] }
        set { self[PhoneToolbarSearchPlacement.self] = newValue }
    }
}

func isPhoneTitlePlacement(_ placement: ToolbarItemPlacement) -> Bool {
    switch placement {
    case .automatic, .principal, .topBarLeading, .topBarTrailing: true
    default: false
    }
}

/// Keep the mounted search instance's identity while moving it to the requested slot.
package func relocatingToolbarSearch(_ items: [ToolbarEntry], phone: Bool) -> [ToolbarEntry] {
    func isSearch(_ entry: ToolbarEntry) -> Bool { phone ? entry.isPhoneToolbarSearch : entry.search != nil }
    let marker = items.firstIndex { entry in
        guard entry.defaultItemKind == .search else { return false }
        return phone ? PhoneToolbarSearchPlacement.placement(for: entry.placement) != nil
            : entry.placement != .keyboard && entry.placement != .bottomBar && entry.placement != .status
    }
    let existing = items.firstIndex(where: isSearch)
    guard let marker, let existing else { return items.filter { $0.defaultItemKind != .search } }
    var search = items[existing]
    let request = items[marker]
    if phone {
        search.placement = PhoneToolbarSearchPlacement.placement(for: request.placement) ?? search.placement
    } else if request.placement != .automatic {
        search.placement = request.placement
    }
    return items.enumerated().compactMap { index, entry in
        if index == marker { return search }
        return isSearch(entry) || entry.defaultItemKind == .search ? nil : entry
    }
}
