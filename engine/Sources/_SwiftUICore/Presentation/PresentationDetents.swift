import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public protocol CustomPresentationDetent {
    typealias Context = PresentationDetent.Context
    static func height(in context: Context) -> CGFloat?
}

public struct PresentationDetent: Hashable, Sendable {
    @dynamicMemberLookup
    public struct Context {
        public let maxDetentValue: CGFloat
        let environment: EnvironmentValues

        public subscript<Value>(dynamicMember key: KeyPath<EnvironmentValues, Value>) -> Value {
            environment[keyPath: key]
        }
    }

    private enum Kind: Hashable, Sendable {
        case medium, large, fixed(CGFloat), fraction(CGFloat), custom(ObjectIdentifier)
    }
    private let kind: Kind
    private let customHeight: (@Sendable (Context) -> CGFloat?)?

    private init(_ kind: Kind, customHeight: (@Sendable (Context) -> CGFloat?)? = nil) {
        self.kind = kind
        self.customHeight = customHeight
    }

    public static let medium = PresentationDetent(.medium)
    public static let large = PresentationDetent(.large)
    public static func height(_ height: CGFloat) -> PresentationDetent { PresentationDetent(.fixed(height)) }
    public static func fraction(_ fraction: CGFloat) -> PresentationDetent { PresentationDetent(.fraction(fraction)) }
    public static func custom<D: CustomPresentationDetent>(_ type: D.Type) -> PresentationDetent {
        PresentationDetent(.custom(ObjectIdentifier(type))) { D.height(in: $0) }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.kind == rhs.kind }
    public func hash(into hasher: inout Hasher) { hasher.combine(kind) }

    func height(in context: Context, top: CGFloat) -> CGFloat? {
        let maximum = context.maxDetentValue
        let height: CGFloat?
        switch kind {
        case .medium: height = (maximum + top) / 2
        case .large: height = maximum
        case .fixed(let value): height = value
        case .fraction(let value): height = maximum * value
        case .custom: height = customHeight?(context)
        }
        guard let height, height.isFinite else { return nil }
        return min(maximum, max(0, height))
    }
}

struct SheetDetents: Equatable {
    let values: Set<PresentationDetent>
    let selection: Binding<PresentationDetent>?
    let selected: PresentationDetent?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.values == rhs.values && lhs.selected == rhs.selected && GraphComparison.isIdentical(lhs.selection, rhs.selection)
    }
}

private struct SheetPreference: ViewModifier {
    @Environment(\.interfaceFamily) var family
    @Environment(\.isPhoneSheet) var inSheet
    let name: String
    let required: Bool
    let edit: (inout PresentationAppearance) -> Void

    func body(content: Content) -> some View {
        content._presentationAppearance(edit)._unsupported(required && (family != .phone || !inSheet), name)
    }
}

extension View {
    public func presentationDetents(_ detents: Set<PresentationDetent>) -> some View {
        sheetDetents(detents, selection: nil)
    }

    public func presentationDetents(_ detents: Set<PresentationDetent>, selection: Binding<PresentationDetent>) -> some View {
        sheetDetents(detents, selection: selection)
    }

    private func sheetDetents(_ detents: Set<PresentationDetent>, selection: Binding<PresentationDetent>?) -> some View {
        modifier(SheetPreference(name: "presentationDetents", required: !detents.isEmpty && detents != [.large]) {
            $0.detents = SheetDetents(values: detents, selection: selection, selected: selection?.wrappedValue)
        })
    }

    public func presentationDragIndicator(_ visibility: Visibility) -> some View {
        modifier(SheetPreference(name: "presentationDragIndicator", required: visibility == .visible) {
            $0.indicator = visibility
        })
    }

    public func presentationBackgroundInteraction(_ interaction: PresentationBackgroundInteraction) -> some View {
        modifier(SheetPreference(name: "presentationBackgroundInteraction", required: interaction.limit != nil) {
            $0.interaction = interaction
        })
    }
}
