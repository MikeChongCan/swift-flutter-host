import Foundation

/// Specifies the proposal made to a presentation's content.
public protocol PresentationSizing {
    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize
}

/// Measures the presentation's mounted content with a proposed size.
public struct PresentationSizingRoot {
    let measure: @MainActor @Sendable (ProposedViewSize) -> CGSize

    public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        let measure = self.measure
        return _onMainActor { measure(proposal) }
    }
}

public struct PresentationSizingContext {
    let automaticProposal: ProposedViewSize
}

public struct AutomaticPresentationSizing: PresentationSizing {
    public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        context.automaticProposal
    }
}

public struct FormPresentationSizing: PresentationSizing {
    public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        ProposedViewSize(width: 580, height: 500)
    }
}

public struct PagePresentationSizing: PresentationSizing {
    public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        ProposedViewSize(width: 800, height: 700)
    }
}

public struct FittedPresentationSizing: PresentationSizing {
    public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        .unspecified
    }
}

extension PresentationSizing where Self == AutomaticPresentationSizing {
    public static var automatic: Self { Self() }
}

extension PresentationSizing where Self == FormPresentationSizing {
    public static var form: Self { Self() }
}

extension PresentationSizing where Self == PagePresentationSizing {
    public static var page: Self { Self() }
}

extension PresentationSizing where Self == FittedPresentationSizing {
    public static var fitted: Self { Self() }
}

extension PresentationSizing {
    public func fitted(horizontal: Bool, vertical: Bool) -> some PresentationSizing {
        var options = self as? ModifiedPresentationSizing ?? ModifiedPresentationSizing(base: self)
        options.fits = SizingAxes(horizontal: horizontal, vertical: vertical)
        return options
    }

    public func sticky(horizontal: Bool = false, vertical: Bool = false) -> some PresentationSizing {
        var options = self as? ModifiedPresentationSizing ?? ModifiedPresentationSizing(base: self)
        options.sticks = SizingAxes(horizontal: horizontal, vertical: vertical)
        return options
    }

    var takesAutomaticSize: Bool {
        if self is AutomaticPresentationSizing { return true }
        guard let modified = self as? ModifiedPresentationSizing else { return false }
        return modified.base is AutomaticPresentationSizing && modified.fits.isEmpty && modified.sticks.isEmpty
    }
}

struct SizingAxes: Equatable {
    var horizontal = false
    var vertical = false
    var isEmpty: Bool { !horizontal && !vertical }
}

private struct ModifiedPresentationSizing: PresentationSizing {
    let base: any PresentationSizing
    var fits = SizingAxes()
    var sticks = SizingAxes()

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        var proposal = base.proposedSize(for: root, context: context)
        if fits.horizontal { proposal.width = nil }
        if fits.vertical { proposal.height = nil }
        return proposal
    }
}

struct ResolvedPresentationSize: Equatable {
    let size: CGSize
    let sticks: SizingAxes
}

struct PhoneSheetPreferredSize: Equatable {
    let width: CGFloat
    /// Explicit detents own the height of the phone card.
    let height: CGFloat?
}

/// Holds the largest displayed sticky dimensions of one presentation.
@MainActor
final class PresentationSizingHistory {
    private var retained = CGSize.zero

    func record(_ size: CGSize, axes: SizingAxes) {
        retained.width = axes.horizontal ? max(retained.width, size.width) : 0
        retained.height = axes.vertical ? max(retained.height, size.height) : 0
    }

    func resolve(_ sizing: any PresentationSizing, limit: ProposedViewSize, automatic: ProposedViewSize,
                 measure: @escaping @MainActor @Sendable (ProposedViewSize) -> CGSize) -> ResolvedPresentationSize {
        let root = PresentationSizingRoot(measure: measure)
        let context = PresentationSizingContext(automaticProposal: automatic)
        var proposal = sizing.proposedSize(for: root, context: context)
        let sticks = (sizing as? ModifiedPresentationSizing)?.sticks ?? SizingAxes()

        func clamp(_ length: CGFloat?, to available: CGFloat?) -> CGFloat? {
            guard let length, !length.isNaN else { return nil }
            let preferred = max(0, length)
            if let available, available.isFinite { return min(preferred, max(0, available)) }
            return preferred.isFinite ? preferred : nil
        }

        proposal.width = clamp(proposal.width, to: limit.width)
        proposal.height = clamp(proposal.height, to: limit.height)
        let measured = measure(proposal)
        var idealWidth = proposal.width ?? measured.width
        if sticks.horizontal { idealWidth = max(idealWidth, retained.width) }
        let width = clamp(idealWidth, to: limit.width) ?? 0
        var idealHeight = proposal.height ?? measured.height
        if proposal.height == nil && width != (proposal.width ?? measured.width) {
            idealHeight = measure(ProposedViewSize(width: width, height: nil)).height
        }
        if sticks.vertical { idealHeight = max(idealHeight, retained.height) }
        let height = clamp(idealHeight, to: limit.height) ?? 0
        return ResolvedPresentationSize(size: CGSize(width: width, height: height), sticks: sticks)
    }
}

/// The regular sheet and popover already receive an independent container proposal.
struct PresentationSizingLayout: Layout {
    let sizing: (any PresentationSizing)?
    let automatic: ProposedViewSize
    let history: PresentationSizingHistory

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        guard let child = subviews.first else { return .zero }
        guard let sizing, !sizing.takesAutomaticSize else { return child.sizeThatFits(proposal) }
        return history.resolve(sizing, limit: proposal, automatic: automatic) { child.sizeThatFits($0) }.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard let child = subviews.first else { return }
        guard let sizing, !sizing.takesAutomaticSize else {
            history.record(.zero, axes: SizingAxes())
            child.place(at: bounds.origin, proposal: proposal)
            return
        }
        let sticks = (sizing as? ModifiedPresentationSizing)?.sticks ?? SizingAxes()
        history.record(bounds.size, axes: sticks)
        child.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(bounds.size))
    }
}

/// Measures the live phone card independently of its current detent. A source
/// attribute feeds the result back to chrome after layout dependency traversal.
struct PhoneSheetSizingContent: View {
    let entry: PresentationEntry
    let content: AnyView
    let limit: CGSize

    var body: Never { primitiveBody(Self.self) }

    static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let entry = AnyAttribute.withoutDependencies { view.attribute.value.entry }
        let outputs = AnyView._makeView(view: view.project(inputs) { $0.content },
                                        inputs: inputs.requesting(PresentationAppearanceKey.self))
        let preferences = outputs.preferences.attribute(for: PresentationAppearanceKey.self, in: inputs.subgraph)
        let host = inputs.host
        let measurement = Attribute<Measurement?>(inputs.subgraph, isEqual: { $0 == $1 }) {
            guard let appearance = preferences?.value, let sizing = appearance.requestedSizing,
                  !sizing.takesAutomaticSize else { return nil }
            let proposal = ProposedViewSize(view.attribute.value.limit)
            let layout = outputs.layout.value
            let resolved = entry.sizingHistory.resolve(sizing, limit: proposal, automatic: proposal) { layout.sizeThatFits($0) }
            return Measurement(resolved: resolved, usesDetents: appearance.detents != nil)
        }
        measurement.onChange = { [weak measurement, unowned host] _ in
            host.enqueueBeforeCommit { _ in
                guard let measurement, !measurement.isDestroyed else { return }
                let result = measurement.peekValue ?? nil
                let size = result?.resolved.size ?? .zero
                var sticks = result?.resolved.sticks ?? SizingAxes()
                if result?.usesDetents == true { sticks.vertical = false }
                entry.sizingHistory.record(size, axes: sticks)
                entry.phonePreferredSize.setSourceValueDuringUpdate(result.map {
                    PhoneSheetPreferredSize(width: size.width, height: $0.usesDetents ? nil : size.height)
                })
            }
        }
        measurement.isEager = true
        return outputs
    }

    private struct Measurement: Equatable {
        let resolved: ResolvedPresentationSize
        let usesDetents: Bool
    }
}
