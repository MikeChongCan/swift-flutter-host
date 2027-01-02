import Foundation

public enum ToolbarMinimizationBehavior: Hashable, Sendable {
    case automatic, never, onScrollDown, onScrollUp

    var direction: ScrollMinimizationDirection? {
        switch self {
        case .onScrollDown: .down
        case .onScrollUp: .up
        case .automatic, .never: nil
        }
    }
}

public enum ToolbarMinimizationRestoration: Hashable, Sendable { case automatic, atScrollEdge }
public enum ToolbarMinimizationSafeAreaAdjustment: Hashable, Sendable { case automatic, disabled, enabled }

enum ScrollMinimizationDirection: Equatable { case down, up }

/// Track the last extreme so a series of short scrolls can minimize or restore the bar.
struct BarScrollMinimization: Equatable {
    private(set) var minimized = false
    private var extreme: CGFloat = 0
    private var direction: ScrollMinimizationDirection?

    mutating func update(offset: CGFloat?, direction: ScrollMinimizationDirection?, restoreAtEdge: Bool = false) {
        guard let direction else { self = Self(); return }
        let y = max(0, offset ?? 0)
        if self.direction != direction {
            self.direction = direction
            minimized = false
            extreme = y
            return
        }

        // Ignore minor changes from scroll bounce and content measurement.
        let travel: CGFloat = 8
        if minimized {
            if direction == .down {
                extreme = max(extreme, y)
                if y == 0 || (!restoreAtEdge && extreme - y >= travel) { minimized = false; extreme = y }
            } else {
                extreme = min(extreme, y)
                if y - extreme >= travel { minimized = false; extreme = y }
            }
        } else if direction == .down {
            extreme = min(extreme, y)
            if y - extreme >= travel { minimized = true; extreme = y }
        } else {
            extreme = max(extreme, y)
            if extreme - y >= travel { minimized = true; extreme = y }
        }
    }
}

struct ToolbarMenuContent {
    let content: AnyView
    let environment: EnvironmentValues
}

struct ToolbarCapturedMenuItems: View {
    let item: ToolbarMenuContent

    var body: some View {
        item.content.transformEnvironment(\.self) { environment in
            let presentation = environment
            environment = item.environment
            environment.isPresented = presentation.isPresented
            environment.dismiss = presentation.dismiss
            environment.buttonDismissAction = presentation.buttonDismissAction
            environment.buttonDismissIsMenu = presentation.buttonDismissIsMenu
            environment.buttonStyle = presentation.buttonStyle
            environment.customButtonStyle = presentation.customButtonStyle
            environment.toggleStyle = presentation.toggleStyle
            environment.customToggleStyle = presentation.customToggleStyle
            environment[style: MenuStyleConfiguration.self] = presentation[style: MenuStyleConfiguration.self]
            environment.menuIsBorderless = presentation.menuIsBorderless
            environment.font = presentation.font
            environment.foregroundStyles = presentation.foregroundStyles
            environment.labelColors = presentation.labelColors
            environment.phoneMenuHasCheckmarks = presentation.phoneMenuHasCheckmarks
        }
    }
}

struct PhoneToolbarConfiguration {
    var role: ToolbarRole?
    var titleMenu: ToolbarMenuContent?
    var minimizing: ToolbarMinimizationBehavior?
    var restoring: ToolbarMinimizationRestoration?
    var safeAreaAdjustment: ToolbarMinimizationSafeAreaAdjustment?

    mutating func takeDefaults(from fallback: Self) {
        role = role ?? fallback.role
        titleMenu = titleMenu ?? fallback.titleMenu
        minimizing = minimizing ?? fallback.minimizing
        restoring = restoring ?? fallback.restoring
        safeAreaAdjustment = safeAreaAdjustment ?? fallback.safeAreaAdjustment
    }
}

enum PhoneToolbarConfigurationKey: PreferenceKey, EnvironmentKey {
    static var defaultValue: PhoneToolbarConfiguration { PhoneToolbarConfiguration() }

    static func reduce(value: inout PhoneToolbarConfiguration, nextValue: () -> PhoneToolbarConfiguration) {
        value.takeDefaults(from: nextValue())
    }
}

extension EnvironmentValues {
    var phoneToolbarConfiguration: PhoneToolbarConfiguration {
        get { self[PhoneToolbarConfigurationKey.self] }
        set { self[PhoneToolbarConfigurationKey.self] = newValue }
    }
}

struct PhoneToolbarConfigurationModifier: ViewModifier {
    var configuration: PhoneToolbarConfiguration
    var titleMenu: AnyView? = nil
    let supported: Bool
    let api: String
    var reportsOnDesktop = true
    @Environment(\.self) private var environment

    func body(content: Content) -> some View {
        var configuration = configuration
        if let titleMenu { configuration.titleMenu = ToolbarMenuContent(content: titleMenu, environment: environment) }
        let provided = configuration
        let phone = environment.interfaceFamily == .phone
        return content
            .transformEnvironment(\.phoneToolbarConfiguration) { values in
                guard phone && supported else { return }
                var resolved = provided
                resolved.takeDefaults(from: values)
                values = resolved
            }
            .transformPreference(PhoneToolbarConfigurationKey.self) { values in
                if phone && supported { values.takeDefaults(from: provided) }
            }
            ._unsupported(!supported || (!phone && reportsOnDesktop), api)
    }
}

extension View {
    public func toolbarTitleMenu<C: View>(@ViewBuilder content: () -> C) -> some View {
        modifier(PhoneToolbarConfigurationModifier(configuration: .init(), titleMenu: AnyView(content()),
                                                    supported: true, api: "toolbarTitleMenu", reportsOnDesktop: false))
    }

    public func toolbarMinimizationBehavior(_ behavior: ToolbarMinimizationBehavior, for bars: ToolbarPlacement...) -> some View {
        modifier(PhoneToolbarConfigurationModifier(configuration: .init(minimizing: behavior),
                                                    supported: bars.allSatisfy { $0 == .navigationBar || $0 == .automatic },
                                                    api: "toolbarMinimizationBehavior", reportsOnDesktop: behavior != .automatic))
    }

    public func toolbarMinimizationRestoration(_ restoration: ToolbarMinimizationRestoration, for bars: ToolbarPlacement...) -> some View {
        modifier(PhoneToolbarConfigurationModifier(configuration: .init(restoring: restoration),
                                                    supported: bars.allSatisfy { $0 == .navigationBar || $0 == .automatic },
                                                    api: "toolbarMinimizationRestoration", reportsOnDesktop: restoration != .automatic))
    }

    public func toolbarMinimizationSafeAreaAdjustment(_ adjustment: ToolbarMinimizationSafeAreaAdjustment, for bars: ToolbarPlacement...) -> some View {
        modifier(PhoneToolbarConfigurationModifier(configuration: .init(safeAreaAdjustment: adjustment),
                                                    supported: bars.allSatisfy { $0 == .navigationBar || $0 == .automatic },
                                                    api: "toolbarMinimizationSafeAreaAdjustment", reportsOnDesktop: adjustment != .automatic))
    }
}
