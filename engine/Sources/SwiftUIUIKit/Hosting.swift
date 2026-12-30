import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

public struct UIHostingControllerSizingOptions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let preferredContentSize = Self(rawValue: 1 << 0)
    public static let intrinsicContentSize = Self(rawValue: 1 << 1)
}

@MainActor
private final class HostingRoot<Content: View> {
    var content: Content
    init(_ content: Content) { self.content = content }
}

open class UIHostingController<Content: View>: UIViewController {
    private let root: HostingRoot<Content>
    open var rootView: Content {
        get { root.content }
        set {
            root.content = newValue
            viewIfLoaded?.invalidateIntrinsicContentSize()
        }
    }

    open var sizingOptions: UIHostingControllerSizingOptions = [] {
        didSet {
            guard oldValue != sizingOptions else { return }
            (viewIfLoaded as? HostingView)?.usesIntrinsicSize = sizingOptions.contains(.intrinsicContentSize)
            viewIfLoaded?.invalidateIntrinsicContentSize()
        }
    }

    public init(rootView: Content) {
        root = HostingRoot(rootView)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable, message: "Use init(rootView:) for Flutter-hosted SwiftUI")
    public required init?(coder: NSCoder) { return nil }

    public init?(coder: NSCoder, rootView: Content) {
        root = HostingRoot(rootView)
        super.init(nibName: nil, bundle: nil)
        note("UIHostingController.init(coder:rootView:): storyboard decoding")
    }

    open override func loadView() {
        let host = HostingView(frame: .zero)
        host.hostingContent = { [root] in AnyView(root.content) }
        host.usesIntrinsicSize = sizingOptions.contains(.intrinsicContentSize)
        view = host
    }

    open func sizeThatFits(in size: CGSize) -> CGSize {
        view.sizeThatFits(size)
    }

    open override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if sizingOptions.contains(.preferredContentSize) {
            preferredContentSize = sizeThatFits(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
        }
    }
}

private class HostingView: UIView {
    var usesIntrinsicSize = false
    private var isMeasuring = false

    override var intrinsicContentSize: CGSize {
        usesIntrinsicSize ? sizeThatFits(CGSize(width: CGFloat.infinity, height: CGFloat.infinity)) : super.intrinsicContentSize
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        guard !isMeasuring, let hostingContent else { return super.sizeThatFits(size) }
        let proposal = ProposedViewSize(width: size.width.isFinite ? max(0, size.width) : nil,
                                        height: size.height.isFinite ? max(0, size.height) : nil)
        isMeasuring = true
        defer { isMeasuring = false }
        if let size = hostedMeasurement?(proposal) { return size }
        guard let backend = window?.graph?._backend ?? ViewGraph._live.last?._backend else {
            note("UIHostingController.sizeThatFits: no active SwiftUI renderer")
            return super.sizeThatFits(size)
        }
        // Before mounting, measure without committing a render tree.
        let graph = ViewGraph(rootView: hostingContent(), backend: backend, environment: environmentValues,
                              proposedSize: proposal, _isWindow: false)
        return graph.sizeThatFits(proposal)
    }
}

@MainActor public protocol UIConfigurationState {}
@MainActor public protocol UIContentConfiguration {
    func makeContentView() -> any UIView & UIContentView
    func updated(for state: any UIConfigurationState) -> Self
}
@MainActor public protocol UIContentView: AnyObject {
    var configuration: any UIContentConfiguration { get set }
}

@MainActor
public struct UIHostingConfiguration<Content: View, Background: View>: UIContentConfiguration, HostingConfigurationValue {
    private let content: Content
    private let background: Background
    private var insets: EdgeInsets
    private var minimum: CGSize

    private init(content: Content, background: Background, insets: EdgeInsets, minimum: CGSize) {
        self.content = content
        self.background = background
        self.insets = insets
        self.minimum = minimum
    }

    public init(@ViewBuilder content: () -> Content) where Background == EmptyView {
        self.init(content: content(), background: EmptyView(),
                  insets: EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16), minimum: .zero)
    }

    public func background<B: View>(@ViewBuilder content: () -> B) -> UIHostingConfiguration<Content, B> {
        UIHostingConfiguration<Content, B>(content: self.content, background: content(), insets: insets, minimum: minimum)
    }

    public func background<S: ShapeStyle>(_ style: S) -> UIHostingConfiguration<Content, some View> {
        background { Rectangle().fill(style) }
    }

    public func margins(_ edges: Edge.Set = .all, _ length: CGFloat) -> Self {
        margins(edges, EdgeInsets(top: length, leading: length, bottom: length, trailing: length))
    }

    public func margins(_ edges: Edge.Set = .all, _ insets: EdgeInsets) -> Self {
        var result = self
        if edges.contains(.top) { result.insets.top = insets.top }
        if edges.contains(.leading) { result.insets.leading = insets.leading }
        if edges.contains(.bottom) { result.insets.bottom = insets.bottom }
        if edges.contains(.trailing) { result.insets.trailing = insets.trailing }
        return result
    }

    public func minSize(width: CGFloat? = nil, height: CGFloat? = nil) -> Self {
        var result = self
        result.minimum = CGSize(width: max(0, width ?? 0), height: max(0, height ?? 0))
        return result
    }

    public func makeContentView() -> any UIView & UIContentView { ConfiguredHostingView(self) }

    public func updated(for state: any UIConfigurationState) -> Self { self }

    fileprivate var swiftUIView: AnyView {
        AnyView(content.padding(insets)
            .frame(minWidth: minimum.width, minHeight: minimum.height)
            .background { background })
    }
}

@MainActor
private protocol HostingConfigurationValue {
    var swiftUIView: AnyView { get }
}

private final class ConfiguredHostingView: HostingView, UIContentView {
    private var value: any UIContentConfiguration

    var configuration: any UIContentConfiguration {
        get { value }
        set {
            guard let hosting = newValue as? any HostingConfigurationValue else {
                note("UIHostingConfiguration.configuration: expected a hosting configuration")
                return
            }
            value = newValue
            hostingContent = { hosting.swiftUIView }
            invalidateIntrinsicContentSize()
        }
    }

    init(_ configuration: some UIContentConfiguration & HostingConfigurationValue) {
        value = configuration
        super.init(frame: .zero)
        usesIntrinsicSize = true
        hostingContent = { configuration.swiftUIView }
    }

    @available(*, unavailable, message: "Use makeContentView()")
    required init?(coder: NSCoder) { return nil }
}
