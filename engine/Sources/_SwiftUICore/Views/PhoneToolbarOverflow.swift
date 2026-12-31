import Foundation
import Observation

extension ToolbarEntry {
    var phoneOverflowTitle: String? {
        guard let button else { return nil }
        return [button.title, button.help].compactMap { $0 }.first { !$0.isEmpty }
    }

    var phoneOverflowPriority: ToolbarItemVisibilityPriority? {
        guard phoneOverflowTitle != nil else { return nil }
        if let visibilityPriority, visibilityPriority != .automatic { return visibilityPriority }
        switch placement {
        case .navigation, .cancellationAction, .primaryAction, .confirmationAction: return nil
        default: return .automatic
        }
    }
}

@Observable @MainActor
final class PhoneToolbarOverflowSelection {
    private(set) var movedIDs: Set<String> = []

    func update(_ ids: Set<String>) {
        // The menu reads the selection only in its own presentation graph. The
        // placement rule must not depend on the selection it publishes.
        AnyAttribute.withoutDependencies {
            if movedIDs != ids { movedIDs = ids }
        }
    }
}

struct PhoneToolbarOverflowItems: View {
    let supplied: [ToolbarEntry]
    let actions: [ToolbarEntry]
    let selection: PhoneToolbarOverflowSelection
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let moved = selection.movedIDs
        Group {
            ForEach(supplied, id: \.id) { entry in
                if let payload = entry.overflowItems { ToolbarCapturedMenuItems(item: payload) }
            }
            ForEach(actions.filter { moved.contains($0.id) }, id: \.id) { entry in
                if let button = entry.button, let title = entry.phoneOverflowTitle {
                    ToolbarCapturedMenuItems(item: ToolbarMenuContent(
                        content: AnyView(PhoneToolbarOverflowAction(title: title, button: button)),
                        environment: entry.environment))
                }
            }
        }
        .onChange(of: supplied.isEmpty && moved.isEmpty) { _, empty in
            if empty { dismiss() }
        }
    }
}

private struct PhoneToolbarOverflowAction: View {
    let title: String
    let button: ToolbarButton

    var body: some View {
        Button(role: button.isDestructive ? .destructive : nil, action: button.action) {
            if let image = button.systemImage { Label(title, systemImage: image).labelStyle(.titleAndIcon) }
            else { Text(title) }
        }
        .disabled(!button.isEnabled)
    }
}

enum PhoneToolbarSide { case leading, trailing }

enum PhoneToolbarSlot: LayoutValueKey {
    struct Action {
        let id: String
        let priority: ToolbarItemVisibilityPriority
    }

    enum Value {
        case center, overflow, leading(Action?), trailing(Action?)

        var action: Action? {
            switch self {
            case .leading(let action), .trailing(let action): return action
            case .center, .overflow: return nil
            }
        }
    }

    static var defaultValue: Value { .center }
}

/// Fits the two action groups as a unit so the lower-priority item can move
/// from either side of the bar. The controls stay mounted when space changes.
struct PhoneToolbarOverflowLayout: Layout {
    let titleLeads: Bool
    let titleGap: CGFloat
    let hasSuppliedMenu: Bool
    let selection: PhoneToolbarOverflowSelection
    private var stack: HStackLayout { HStackLayout(spacing: 8) }

    private struct Groups {
        var leading: [Int] = []
        var trailing: [Int] = []
        var center: Int?
        var hidden: Set<Int> = []
        var moved: Set<String> = []
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let groups = groups(in: subviews, sizes: sizes, width: width)
        let height = sizes.indices.filter { !groups.hidden.contains($0) }.map { sizes[$0].height }.max() ?? 0
        let ideal = groupWidth(groups.leading, sizes) + groupWidth(groups.trailing, sizes)
            + (groups.center.map { sizes[$0].width } ?? 0)
        return CGSize(width: width ?? ideal, height: max(44, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let groups = groups(in: subviews, sizes: subviews.map { $0.sizeThatFits(.unspecified) }, width: bounds.width)
        for index in groups.hidden { subviews[index].hide() }
        selection.update(groups.moved)

        let left = LayoutSubviews(elements: groups.leading.map { subviews[$0] }, layoutDirection: subviews.layoutDirection)
        let right = LayoutSubviews(elements: groups.trailing.map { subviews[$0] }, layoutDirection: subviews.layoutDirection)
        var leftCache = stack.makeCache(subviews: left)
        var rightCache = stack.makeCache(subviews: right)
        let idealLeft = stack.sizeThatFits(proposal: .unspecified, subviews: left, cache: &leftCache).width
        let idealRight = stack.sizeThatFits(proposal: .unspecified, subviews: right, cache: &rightCache).width
        let leftFlexes = left.contains(where: \.isSpacer)
        let rightFlexes = right.contains(where: \.isSpacer)
        let centerWidth = groups.center.map { subviews[$0].sizeThatFits(.unspecified).width } ?? 0
        // Reserve the title's clearance before a flexible spacer consumes the spare width.
        let leftGap = left.last?.isSpacer == false ? titleGap : 0
        let rightGap = right.first?.isSpacer == false ? titleGap : 0
        let spare = max(0, bounds.width - idealLeft - idealRight - centerWidth - leftGap - rightGap)
        let flexibleShare = leftFlexes && rightFlexes ? spare / 2 : spare
        let leftWidth = min(idealLeft + (leftFlexes ? flexibleShare : 0), max(bounds.width / 2, bounds.width - idealRight))
        let rightWidth = min(idealRight + (rightFlexes ? flexibleShare : 0), bounds.width - leftWidth)
        let leftSize = placeGroup(left, limit: leftWidth, bounds: bounds, alignedRight: false, cache: &leftCache)
        let rightSize = placeGroup(right, limit: rightWidth, bounds: bounds, alignedRight: true, cache: &rightCache)
        if let center = groups.center {
            placePhoneBarCenter(subviews[center], in: bounds, leftWidth: leftSize.width + leftGap,
                                rightWidth: rightSize.width + rightGap, titleLeads: titleLeads)
        }
    }

    private func placeGroup(_ views: Subviews, limit: CGFloat, bounds: CGRect, alignedRight: Bool,
                            cache: inout _StackLayoutCache) -> CGSize {
        let proposal = ProposedViewSize(width: limit, height: bounds.height)
        let size = stack.sizeThatFits(proposal: proposal, subviews: views, cache: &cache)
        let origin = CGPoint(x: alignedRight ? bounds.maxX - size.width : bounds.minX, y: bounds.midY - size.height / 2)
        stack.placeSubviews(in: CGRect(origin: origin, size: size), proposal: proposal, subviews: views, cache: &cache)
        return size
    }

    private func groups(in views: Subviews, sizes: [CGSize], width: CGFloat?) -> Groups {
        var result = Groups()
        var candidates: [(index: Int, action: PhoneToolbarSlot.Action)] = []
        var overflow: Int?
        for index in views.indices {
            let value = views[index][PhoneToolbarSlot.self]
            switch value {
            case .center: result.center = index
            case .leading: result.leading.append(index)
            case .trailing: result.trailing.append(index)
            case .overflow: overflow = index
            }
            if let action = value.action { candidates.append((index, action)) }
        }
        guard let overflow else { return result }

        func showOverflow() {
            result.trailing.append(overflow)
        }
        if hasSuppliedMenu { showOverflow() }
        else { result.hidden.insert(overflow) }
        guard let width else { return result }

        let centerWidth = min(width / 2, result.center.map { sizes[$0].width } ?? 0)
        let naturalWidth = groupWidth(result.leading, sizes) + groupWidth(result.trailing, sizes) + centerWidth
        guard naturalWidth > width else { return result }

        // Equal priorities move from the logical trailing edge first.
        let logicalOrder = result.leading + result.trailing
        let ranks = Dictionary(uniqueKeysWithValues: logicalOrder.enumerated().map { ($0.element, $0.offset) })
        candidates.sort {
            if $0.action.priority != $1.action.priority { return $0.action.priority < $1.action.priority }
            return (ranks[$0.index] ?? 0) > (ranks[$1.index] ?? 0)
        }
        for candidate in candidates {
            if result.hidden.remove(overflow) != nil { showOverflow() }
            result.leading.removeAll { $0 == candidate.index }
            result.trailing.removeAll { $0 == candidate.index }
            result.hidden.insert(candidate.index)
            result.moved.insert(candidate.action.id)
            if groupWidth(result.leading, sizes) + groupWidth(result.trailing, sizes) + centerWidth <= width { break }
        }
        return result
    }

    private func groupWidth(_ group: [Int], _ sizes: [CGSize]) -> CGFloat {
        group.reduce(0) { $0 + sizes[$1].width } + 8 * CGFloat(max(0, group.count - 1))
    }
}
