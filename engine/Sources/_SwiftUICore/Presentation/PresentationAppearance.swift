import Foundation
import Observation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Presentation appearance (from the presented content)

/// How a sheet is sized (`presentationSizing`).
public struct PresentationSizing: Hashable, Sendable {
    let minimumSize: CGSize
    let idealSize: CGSize?
    public static let automatic = PresentationSizing(minimumSize: CGSize(width: 320, height: 160), idealSize: nil)
    /// A standard form sheet.
    public static let form = PresentationSizing(minimumSize: CGSize(width: 500, height: 300), idealSize: CGSize(width: 580, height: 500))
    /// A large, document-like sheet.
    public static let page = PresentationSizing(minimumSize: CGSize(width: 600, height: 420), idealSize: CGSize(width: 800, height: 700))
    /// Exactly the content's size.
    public static let fitted = PresentationSizing(minimumSize: .zero, idealSize: nil)

    public func fitted(horizontal: Bool, vertical: Bool) -> PresentationSizing {
        PresentationSizing(minimumSize: CGSize(width: horizontal ? 0 : minimumSize.width, height: vertical ? 0 : minimumSize.height), idealSize: idealSize)
    }
    public func sticky(horizontal: Bool = false, vertical: Bool = false) -> PresentationSizing { _noteUnsupported(self) }
}

/// What a sheet's content asks of its presentation.
public struct PresentationAppearance: Equatable, @unchecked Sendable {
    public var background: AnyShapeStyle?
    var backgroundView: AnyView?
    var backgroundAlignment: Alignment = .center
    public var cornerRadius: CGFloat?
    public var sizing = PresentationSizing.automatic
    public var isInteractiveDismissDisabled = false
    var detents: SheetDetents?
    var indicator: Visibility?
    var interaction: PresentationBackgroundInteraction?
    var contentInteraction = PresentationContentInteraction.automatic
    var placement = PresentationPlacement.automatic
    var compactAdaptation: CompactPresentationAdaptation?
    /// Presents a confirmation instead of dismissing interactively.
    public var dismissConfirmation: (@MainActor () -> Void)?

    public init() {}

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.cornerRadius == rhs.cornerRadius && lhs.sizing == rhs.sizing && lhs.isInteractiveDismissDisabled == rhs.isInteractiveDismissDisabled
            && lhs.detents == rhs.detents && lhs.indicator == rhs.indicator && lhs.interaction == rhs.interaction
            && lhs.contentInteraction == rhs.contentInteraction && lhs.placement == rhs.placement && lhs.compactAdaptation == rhs.compactAdaptation
            && (lhs.dismissConfirmation == nil) == (rhs.dismissConfirmation == nil)
            && GraphComparison.isIdentical(lhs.background, rhs.background)
            && lhs.backgroundAlignment == rhs.backgroundAlignment && GraphComparison.isIdentical(lhs.backgroundView, rhs.backgroundView)
    }
}

public struct PresentationAppearanceKey: PreferenceKey {
    public static var defaultValue: PresentationAppearance { PresentationAppearance() }
    public static func reduce(value: inout PresentationAppearance, nextValue: () -> PresentationAppearance) {
        let next = nextValue()
        if let background = next.background {
            value.background = background
            value.backgroundView = next.backgroundView
            value.backgroundAlignment = next.backgroundAlignment
        }
        value.cornerRadius = next.cornerRadius ?? value.cornerRadius
        if next.sizing != .automatic { value.sizing = next.sizing }
        value.isInteractiveDismissDisabled = value.isInteractiveDismissDisabled || next.isInteractiveDismissDisabled
        value.detents = next.detents ?? value.detents
        value.indicator = next.indicator ?? value.indicator
        value.interaction = next.interaction ?? value.interaction
        if next.contentInteraction != .automatic { value.contentInteraction = next.contentInteraction }
        if next.placement != .automatic { value.placement = next.placement }
        value.compactAdaptation = next.compactAdaptation ?? value.compactAdaptation
        value.dismissConfirmation = next.dismissConfirmation ?? value.dismissConfirmation
    }
}

extension View {
    func _presentationAppearance(_ edit: @escaping (inout PresentationAppearance) -> Void) -> some View {
        transformPreference(PresentationAppearanceKey.self, edit)
    }

    public func presentationBackground<S: ShapeStyle>(_ style: S) -> some View {
        _presentationAppearance {
            $0.background = AnyShapeStyle(style)
            $0.backgroundView = nil
        }
    }

    public func presentationBackground<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View {
        modifier(SheetBackground(alignment: alignment, background: content()))
    }

    public func presentationCornerRadius(_ radius: CGFloat?) -> some View { _presentationAppearance { $0.cornerRadius = radius } }
    public func presentationSizing(_ sizing: PresentationSizing) -> some View { _presentationAppearance { $0.sizing = sizing } }

    /// Escape and clicks outside don't dismiss the sheet.
    public func interactiveDismissDisabled(_ isDisabled: Bool = true) -> some View {
        _presentationAppearance { $0.isInteractiveDismissDisabled = $0.isInteractiveDismissDisabled || isDisabled }
    }

    /// Dismissing the sheet interactively (or closing the window) asks for confirmation first.
    @_disfavoredOverload public func dismissalConfirmationDialog<S: StringProtocol, A: View>(_ title: S, shouldPresent: Bool, @ViewBuilder actions: @escaping () -> A) -> some View {
        modifier(_DismissalConfirmationModifier(title: Text(title), message: nil, shouldPresent: shouldPresent, actions: { AnyView(actions()) }))
    }

    @_disfavoredOverload public func dismissalConfirmationDialog<S: StringProtocol, A: View, M: View>(_ title: S, shouldPresent: Bool, @ViewBuilder actions: @escaping () -> A, @ViewBuilder message: @escaping () -> M) -> some View {
        let text = message()
        return modifier(_DismissalConfirmationModifier(title: Text(title), message: AnyView(text), shouldPresent: shouldPresent, actions: { AnyView(actions()) }))
    }

    public func dismissalConfirmationDialog<A: View>(_ title: Text, shouldPresent: Bool, @ViewBuilder actions: @escaping () -> A) -> some View {
        modifier(_DismissalConfirmationModifier(title: title, message: nil, shouldPresent: shouldPresent, actions: { AnyView(actions()) }))
    }

    public func presentationCompactAdaptation(_ adaptation: PresentationAdaptation) -> some View {
        presentationCompactAdaptation(horizontal: adaptation, vertical: adaptation)
    }

    public func presentationCompactAdaptation(horizontal: PresentationAdaptation, vertical: PresentationAdaptation) -> some View {
        _presentationAppearance { $0.compactAdaptation = CompactPresentationAdaptation(horizontal: horizontal, vertical: vertical) }
    }

    public func presentationContentInteraction(_ behavior: PresentationContentInteraction) -> some View {
        _presentationAppearance { $0.contentInteraction = behavior }
    }

    public func presentationPlacement(_ placement: PresentationPlacement) -> some View {
        _presentationAppearance { $0.placement = placement }
    }
}

private struct SheetBackground<Background: View>: ViewModifier {
    @Environment(\.isPhoneSheet) private var inSheet
    let alignment: Alignment
    let background: Background

    @ViewBuilder func body(content: Content) -> some View {
        if inSheet {
            content._presentationAppearance {
                $0.background = AnyShapeStyle(Color.clear)
                $0.backgroundView = AnyView(background)
                $0.backgroundAlignment = alignment
            }
        } else {
            content.background(alignment: alignment) { background }
                ._presentationAppearance { $0.background = AnyShapeStyle(Color.clear) }
        }
    }
}

public struct PresentationBackgroundInteraction: Equatable, Sendable {
    let limit: PresentationDetent?
    public static let automatic = PresentationBackgroundInteraction(limit: nil)
    public static let enabled = PresentationBackgroundInteraction(limit: .large)
    public static let disabled = PresentationBackgroundInteraction(limit: nil)
    public static func enabled(upThrough detent: PresentationDetent) -> PresentationBackgroundInteraction {
        PresentationBackgroundInteraction(limit: detent)
    }
}

public enum PresentationAdaptation: Hashable, Sendable { case automatic, none, popover, sheet, fullScreenCover }
public enum PresentationContentInteraction: Hashable, Sendable { case automatic, resizes, scrolls }
public enum PresentationPlacement: Hashable, Sendable { case automatic, center, leading, trailing }

struct CompactPresentationAdaptation: Equatable {
    let horizontal: PresentationAdaptation
    let vertical: PresentationAdaptation

    func kind(for original: PresentationEntry.Kind, verticalCompact: Bool) -> PresentationEntry.Kind {
        switch verticalCompact ? vertical : horizontal {
        case .none: return original
        case .popover: return .popover
        case .sheet: return .sheet
        case .fullScreenCover: return .fullScreenCover
        case .automatic:
            if original == .popover { return verticalCompact ? .fullScreenCover : .sheet }
            if original == .sheet && verticalCompact { return .fullScreenCover }
            return original
        }
    }
}

struct _DismissalConfirmationModifier: ViewModifier {
    let title: Text
    let message: AnyView?
    let shouldPresent: Bool
    let actions: () -> AnyView
    @State private var isShowing = false

    func body(content: Content) -> some View {
        let showing = $isShowing
        let shouldPresent = self.shouldPresent
        let message = self.message
        content
            .confirmationDialog(title.plainString, isPresented: showing, actions: actions) { message ?? AnyView(EmptyView()) }
            ._presentationAppearance { if shouldPresent { $0.dismissConfirmation = { showing.wrappedValue = true } } }
            ._windowConfiguration { if shouldPresent { $0.closeConfirmation = { showing.wrappedValue = true } } }
    }
}

// MARK: - Dialog details

public enum DialogSeverity: Hashable, Sendable { case automatic, critical, standard }

struct DialogIconKey: EnvironmentKey { static var defaultValue: Image? { nil } }
struct DialogSeverityKey: EnvironmentKey { static let defaultValue = DialogSeverity.automatic }
struct DialogSuppressionKey: EnvironmentKey { static var defaultValue: (label: Text, binding: Binding<Bool>)? { nil } }

extension EnvironmentValues {
    var dialogIcon: Image? {
        get { self[DialogIconKey.self] }
        set { self[DialogIconKey.self] = newValue }
    }
    var dialogSeverity: DialogSeverity {
        get { self[DialogSeverityKey.self] }
        set { self[DialogSeverityKey.self] = newValue }
    }
    var dialogSuppression: (label: Text, binding: Binding<Bool>)? {
        get { self[DialogSuppressionKey.self] }
        set { self[DialogSuppressionKey.self] = newValue }
    }
}

extension View {
    /// The icon of alerts and confirmation dialogs presented from this view.
    public func dialogIcon(_ icon: Image?) -> some View { environment(\.dialogIcon, icon) }
    /// `.critical` alerts show a caution badge.
    public func dialogSeverity(_ severity: DialogSeverity) -> some View { environment(\.dialogSeverity, severity) }
    /// A "Do not show this message again" checkbox in the dialog.
    public func dialogSuppressionToggle(isSuppressed: Binding<Bool>) -> some View {
        environment(\.dialogSuppression, (Text("Do not show this message again"), isSuppressed))
    }
    @_disfavoredOverload public func dialogSuppressionToggle<S: StringProtocol>(_ title: S, isSuppressed: Binding<Bool>) -> some View {
        environment(\.dialogSuppression, (Text(title), isSuppressed))
    }
    public func dialogSuppressionToggle(_ label: Text, isSuppressed: Binding<Bool>) -> some View {
        environment(\.dialogSuppression, (label, isSuppressed))
    }
    public func dialogPreventsAppTermination(_ prevents: Bool?) -> some View { _unsupported(prevents != nil) }
    public func presentationPreventsAppTermination(_ prevents: Bool?) -> some View { _unsupported(prevents != nil) }
}

/// Observable holder of a presentation's appearance.
@Observable
@MainActor
final class _PresentationAppearanceBox {
    var appearance = PresentationAppearance()
}
