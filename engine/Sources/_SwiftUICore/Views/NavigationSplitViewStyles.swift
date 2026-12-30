/// The split view that a style renders. A built-in style uses this configuration to place its columns.
public struct NavigationSplitViewStyleConfiguration {
    let make: @MainActor (NavigationSplitViewStyleKind) -> AnyView
}

public enum NavigationSplitViewStyleKind: Hashable, Sendable { case automatic, balanced, prominentDetail }

@MainActor @preconcurrency
public protocol NavigationSplitViewStyle {
    associatedtype Body: View = AnyView
    typealias Configuration = NavigationSplitViewStyleConfiguration

    @ViewBuilder func makeBody(configuration: Configuration) -> Body
    var _kind: NavigationSplitViewStyleKind { get }
}

extension NavigationSplitViewStyle {
    public var _kind: NavigationSplitViewStyleKind { .automatic }
}

extension NavigationSplitViewStyle where Body == AnyView {
    public func makeBody(configuration: Configuration) -> Body { configuration.make(_kind) }
}

public struct AutomaticNavigationSplitViewStyle: NavigationSplitViewStyle {
    public init() {}
}

public struct BalancedNavigationSplitViewStyle: NavigationSplitViewStyle {
    public init() {}
    public var _kind: NavigationSplitViewStyleKind { .balanced }
}

public struct ProminentDetailNavigationSplitViewStyle: NavigationSplitViewStyle {
    public init() {}
    public var _kind: NavigationSplitViewStyleKind { .prominentDetail }
}

extension NavigationSplitViewStyle where Self == AutomaticNavigationSplitViewStyle {
    public static var automatic: Self { .init() }
}

extension NavigationSplitViewStyle where Self == BalancedNavigationSplitViewStyle {
    public static var balanced: Self { .init() }
}

extension NavigationSplitViewStyle where Self == ProminentDetailNavigationSplitViewStyle {
    public static var prominentDetail: Self { .init() }
}

extension View {
    public func navigationSplitViewStyle<S: NavigationSplitViewStyle>(_ style: S) -> some View {
        _setStyle(NavigationSplitViewStyleConfiguration.self, _AnyStyle(style) { AnyView(style.makeBody(configuration: $0)) })
    }
}
