import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct SheetDragAction {
    public internal(set) var expansion: CGFloat = 0
    let perform: @MainActor (PointerEvent.Phase, CGFloat, CGFloat) -> Void

    @MainActor public func handle(_ phase: PointerEvent.Phase, translation: CGFloat, velocity: CGFloat) {
        perform(phase, translation, velocity)
    }
}

/// A sheet has one surface even while it changes height. Its content and any
/// fields in it keep their identity across selection changes and drags.
private struct SheetDragModifier: ViewModifier {
    let expansion: CGFloat
    let perform: @MainActor (PointerEvent.Phase, CGFloat, CGFloat) -> Void
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let source = modifier.attribute
        var actions = RenderActions()
        actions.sheetDrag = SheetDragAction { [weak source] phase, translation, velocity in
            guard let source, !source.isDestroyed else { return }
            source.value.perform(phase, translation, velocity)
        }
        var child = inputs.with(path: "sheetDrag")
        child.render = child.makePlatformNode(content: child.constant(.effect(.group)), actions: actions)
        let node = child.render.parent
        let renderer = inputs.host.renderer
        let expansion = Attribute<CGFloat>(inputs.subgraph, isEqual: { $0 == $1 }) { source.value.expansion }
        expansion.onChange = { value in
            node.actions.sheetDrag?.expansion = value
            node.needsContent = true
            renderer.update(node, frame: node.targetFrame, content: node.targetContent)
        }
        expansion.isEager = true
        return body(child)
    }
}

@MainActor private struct SheetStops {
    struct Stop {
        let detent: PresentationDetent
        let height: CGFloat
    }

    let stops: [Stop]
    let index: Int
    let maximum: CGFloat
    let backgroundEnabled: Bool

    init(size: CGSize, sheet: PhoneSheet, appearance: PresentationAppearance) {
        let top = sheet.insets.top
        maximum = max(0, size.height - top - sheet.bottomInset)
        let context = PresentationDetent.Context(maxDetentValue: maximum, environment: sheet.environment)
        let values = appearance.detents?.values ?? [.large]
        let available = values.compactMap { detent in
            detent.height(in: context, top: top).map { Stop(detent: detent, height: $0) }
        }.sorted { $0.height < $1.height }
        stops = available.isEmpty ? [Stop(detent: .large, height: maximum)] : available
        let chosen = appearance.detents?.selected ?? sheet.selected
        index = stops.firstIndex { $0.detent == chosen } ?? 0
        if let limit = appearance.interaction?.limit?.height(in: context, top: top) {
            backgroundEnabled = stops[index].height <= limit
        } else {
            backgroundEnabled = false
        }
    }

    var current: Stop { stops[index] }
    var largest: Stop { stops[stops.count - 1] }
}

extension PhoneSheet {
    var body: some View {
        GeometryReader { proxy in
            let appearance = entry.appearance
            let stops = SheetStops(size: proxy.size, sheet: self, appearance: appearance)
            let keyboard = insets.bottom > bottomInset
            let start = keyboard ? stops.maximum : stops.current.height
            let minimum = stops.stops[0].height
            let height = max(minimum, min(keyboard ? stops.maximum : stops.largest.height, start - (drag ?? 0)))
            let pull = max(0, minimum - start + (drag ?? 0))
            let full = height >= stops.maximum
            let radius = max(0, appearance.cornerRadius ?? 44)
            let surface = UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: full ? 0 : radius,
                                                 bottomTrailingRadius: full ? 0 : radius, topTrailingRadius: radius)
            let margin: CGFloat = full ? 0 : 8
            let indicator = appearance.indicator == .visible ||
                (appearance.indicator != .hidden && stops.stops.count > 1)
            ZStack(alignment: .bottom) {
                Color.black.opacity(stops.backgroundEnabled ? 0 : 0.2)
                    .contentShape(Rectangle())
                    .onTapGesture { entry.interactiveDismiss() }
                    .allowsHitTesting(!stops.backgroundEnabled)
                    .accessibilityHidden(true)
                _PhoneNavigationLevel(content: AnyView(_PresentationContent(entry: entry)), pop: nil, inlineByDefault: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(EdgeInsets(leading: insets.leading, bottom: insets.bottom, trailing: insets.trailing))
                    .background(alignment: appearance.backgroundAlignment) {
                        if let background = appearance.backgroundView { background }
                        else { Rectangle().fill(appearance.background ?? AnyShapeStyle(_PhoneNavigationLevel.sheetBackground)) }
                    }
                    .overlay(alignment: .top) {
                        if indicator {
                            Capsule().fill(Color.secondary.opacity(0.5))
                                .frame(width: 60, height: 4).padding(.top, 6)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .clipShape(surface)
                    .frame(maxWidth: Self.maximumWidth)
                    .frame(height: max(0, height + bottomInset - margin))
                    .modifier(SheetDragModifier(expansion: max(0, stops.largest.height - start)) { phase, translation, velocity in
                        move(phase, translation: translation, velocity: velocity, stops: stops, start: start)
                    })
                    .modifier(semantics(stops, onCard: true))
                    .padding(.horizontal, margin)
                    .padding(.bottom, margin)
                    .offset(y: pull)
                    .environment(\.isPhoneSheet, true)
                    .environment(\.hasCustomSheetBackground, appearance.backgroundView != nil || appearance.background != nil)
                    .transition(.move(edge: .bottom))
            }
            .opacity(1)
            .modifier(semantics(stops, onCard: false))
            .onChange(of: keyboard, initial: true) {
                if keyboard && stops.index < stops.stops.count - 1 { select(stops.largest) }
            }
            .onChange(of: stops.current.detent) { drag = nil }
        }
    }

    // A modal owns the backdrop too. With background interaction the
    // accessibility group must end at the card, leaving the page reachable.
    private func semantics(_ stops: SheetStops, onCard: Bool) -> SheetSemantics {
        SheetSemantics(enabled: onCard == stops.backgroundEnabled, modal: !onCard,
                       index: stops.index, count: stops.stops.count) { next in
            if next < 0 { entry.interactiveDismiss() }
            else if stops.stops.indices.contains(next) { select(stops.stops[next]) }
        }
    }

    private func select(_ stop: SheetStops.Stop) {
        withAnimation(.easeOut(duration: 0.22)) {
            drag = nil
            if let selection = entry.appearance.detents?.selection {
                if selection.wrappedValue != stop.detent { selection.wrappedValue = stop.detent }
            } else {
                selected = stop.detent
            }
        }
    }

    private func move(_ phase: PointerEvent.Phase, translation: CGFloat, velocity: CGFloat, stops: SheetStops, start: CGFloat) {
        switch phase {
        case .began: drag = 0
        case .moved:
            guard drag != nil else { return }
            drag = translation
        case .cancelled:
            withAnimation(.easeOut(duration: 0.22)) { drag = nil }
        case .ended:
            guard drag != nil else { return }
            let predicted = start - translation - velocity * 0.15
            if predicted < stops.stops[0].height / 2 {
                entry.interactiveDismiss()
                if entry.isPresented?() == true { select(stops.stops[0]) }
                else { drag = nil }
            } else if let closest = stops.stops.min(by: { abs($0.height - predicted) < abs($1.height - predicted) }) {
                select(closest)
            }
        }
    }
}

private struct SheetSemantics: ViewModifier {
    let enabled: Bool
    let modal: Bool
    let index: Int
    let count: Int
    let select: @MainActor (Int) -> Void

    func body(content: Content) -> some View {
        content
            ._accessibility { properties in
                guard enabled else { return }
                properties.children = .contain
                properties.label = "Sheet"
                properties.value = "\(index + 1) of \(count)"
                if modal { properties.addedTraits.insert(.isModal) }
            }
            ._accessibilityAction(.adjust(.increment), isEnabled: enabled) { select(index + 1) }
            ._accessibilityAction(.adjust(.decrement), isEnabled: enabled) { select(index - 1) }
    }
}
