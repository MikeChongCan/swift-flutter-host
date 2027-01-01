import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

private enum SheetGlassKey: EnvironmentKey {
    static let defaultValue = false
}

private enum DisplayCornerKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// Logical radius of the display edge behind the sheet. A square edge is zero.
    public var phoneDisplayCornerRadius: CGFloat? {
        get { self[DisplayCornerKey.self] }
        set { self[DisplayCornerKey.self] = newValue }
    }

    var phoneSheetGlass: Bool {
        get { self[SheetGlassKey.self] }
        set { self[SheetGlassKey.self] = newValue }
    }
}

public struct SheetDragAction {
    public internal(set) var expansion: CGFloat = 0
    public internal(set) var glassRadius: CGFloat? = nil
    public internal(set) var glassBottomRadius: CGFloat = 0
    public internal(set) var scrollsFirst = false
    let perform: @MainActor (PointerEvent.Phase, CGFloat, CGFloat) -> Void

    @MainActor public func handle(_ phase: PointerEvent.Phase, translation: CGFloat, velocity: CGFloat) {
        perform(phase, translation, velocity)
    }
}

/// A sheet has one surface even while it changes height. Its content and any
/// fields in it keep their identity across selection changes and drags.
private struct SheetDragModifier: ViewModifier {
    private enum Slide { case opening, idle, closing }

    let entry: PresentationEntry
    let openingDistance: CGFloat
    let pull: CGFloat
    let beginClosing: @MainActor () -> Void
    let reopen: @MainActor () -> Void
    let expansion: CGFloat
    let glassRadius: CGFloat?
    let glassBottomRadius: CGFloat
    let scrollsFirst: Bool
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
        let entry = AnyAttribute.withoutDependencies { source.value.entry }
        // The gesture node carries the sheet wire data. A separate surface can also carry a moving clip.
        let hasCustomTransition = AnyAttribute.withoutDependencies { entry.sheetNavigationTransition?.style() != nil }
        var surface: RenderNode?
        if hasCustomTransition {
            child.render = child.makePlatformNode(content: child.constant(.effect(.group)))
            surface = child.render.parent
        }
        child.render = child.makePlatformNode(content: child.constant(.effect(.group)), actions: actions)
        let gestureNode = child.render.parent
        let node = surface ?? gestureNode
        let renderer = inputs.host.renderer
        // The outer presentation is inserted as a unit, so a nested
        // .transition would be suppressed. Move the actual drag surface.
        // Fit to iOS 27.3 presentation-layer positions at both detents.
        let spring = Animation(curve: .spring(response: 2 * .pi / 18.26, dampingFraction: 1), duration: 0.505)
        let path = inputs.path
        let geometry = inputs.geometry
        func motion(for entry: PresentationEntry, backend: any RenderBackend, pull: CGFloat = 0) -> SheetNavigationTransition.Motion? {
            let frame = geometry.value.frame.offsetBy(dx: 0, dy: pull)
            let motion = entry.sheetNavigationTransition?.motion(in: frame)
            if motion?.sourceMissing == true {
                backend.reportUnsupported("navigationTransition sheet zoom without a unique visible source", path: path)
            }
            return motion
        }
        func mark(_ motion: SheetNavigationTransition.Motion?, in entry: PresentationEntry) {
            entry.sheetNavigationTransition?.registry.setSource(motion?.source, from: motion?.presenter, forSheet: entry.id)
        }
        let fade = Animation.easeInOut(duration: 0.25)
        // iOS completes the current trip before starting the opposite one.
        // More binding changes while moving replace the queued destination.
        var slide: Slide = entry.animatesOpening ? .opening : .idle
        var pending: (@MainActor () -> Void)?
        let open: @MainActor () -> Void = { [weak renderer, weak node, weak source, weak entry] in
            guard let renderer, let node, !node.isRemoved, let entry else { return }
            slide = .opening
            let matched = motion(for: entry, backend: renderer.backend)
            let initialPose = matched.map { RenderPresentation(effect: $0.effect, size: node.frame.size) }
            if matched?.source != nil { mark(matched, in: entry) }
            renderer.animateSurface(node, animation: matched != nil && matched?.source == nil ? fade : spring,
                                    clip: matched?.effect.clip, onArrival: { [weak entry] in
                slide = .idle
                if let entry, matched?.source != nil { mark(nil, in: entry) }
                if let finish = pending, entry?.slideSheet?(false, finish) != true { finish() }
            }) { [weak source] in
                guard let source, !source.isDestroyed else { return .identity }
                if let initialPose { return initialPose }
                var start = RenderPresentation.identity
                start.offset.height = source.value.openingDistance
                return start
            }
        }
        entry.slideSheet = { [weak renderer, weak node, weak source] showing, completion in
            guard let renderer, let node, !node.isRemoved, node.handle != nil,
                  let source, !source.isDestroyed else { return false }
            if showing {
                // A new visit can cancel a queued dismissal before the card
                // starts leaving. In that case there is no exit to wait for.
                if slide == .opening, pending != nil { source.value.reopen() }
                pending = nil
                return true
            }
            pending = completion
            guard slide == .idle else { return true }
            slide = .closing
            let card = source.value
            let matched = motion(for: card.entry, backend: renderer.backend, pull: card.pull)
            if matched?.source != nil { mark(matched, in: card.entry) }
            card.entry.holdingSheetContent?.setValue(true)
            card.beginClosing()
            var target = RenderPresentation.identity
            if let matched {
                target = RenderPresentation(effect: matched.effect, size: node.frame.size)
            } else {
                target.offset.height = max(0, card.openingDistance - card.pull)
            }
            renderer.animateSurface(node, animation: matched != nil && matched?.source == nil ? fade : spring,
                                    to: target, clip: matched?.effect.clip, reversesClip: true, onArrival: { [weak source] in
                guard let source, !source.isDestroyed else { return }
                slide = .idle
                let sheet = source.value
                if matched?.source != nil { mark(nil, in: sheet.entry) }
                sheet.entry.holdingSheetContent?.setValue(false)
                if let finish = pending {
                    pending = nil
                    finish()
                } else {
                    sheet.reopen()
                    open()
                }
            }) { .identity }
            return true
        }
        if entry.animatesOpening { inputs.host.enqueueAfterUpdate(open) }
        let expansion = Attribute<(CGFloat, CGFloat?, CGFloat, Bool)>(inputs.subgraph, isEqual: { $0 == $1 }) {
            (source.value.expansion, source.value.glassRadius, source.value.glassBottomRadius, source.value.scrollsFirst)
        }
        expansion.onChange = { value in
            gestureNode.actions.sheetDrag?.expansion = value.0
            gestureNode.actions.sheetDrag?.glassRadius = value.1
            gestureNode.actions.sheetDrag?.glassBottomRadius = value.2
            gestureNode.actions.sheetDrag?.scrollsFirst = value.3
            gestureNode.needsContent = true
            renderer.update(gestureNode, frame: gestureNode.targetFrame, content: gestureNode.targetContent)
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
    let width: CGFloat
    let inset: CGFloat

    // Stop heights include the bottom exclusion and floating margin in
    // scene points. Drag deltas and the scroll handoff use this same space.
    func floatingAmount(at height: CGFloat) -> CGFloat {
        guard let last = stops.last(where: { $0.height < maximum }) else { return 0 }
        return min(1, max(0, (maximum - height) / (maximum - last.height)))
    }

    init(size: CGSize, sheet: PhoneSheet, appearance: PresentationAppearance) {
        let top = sheet.insets.top
        let bottom = sheet.bottomInset
        let limit = max(0, size.height - top)
        let contentLimit = max(0, limit - bottom)
        let preferredSize = sheet.entry.phonePreferredSize.value
        maximum = limit
        width = min(size.width, PhoneSheet.maximumWidth, preferredSize?.width ?? size.width)
        inset = min(8, width / 4, limit / 2)
        let margin = inset
        let scale = 1 - 2 * inset / max(1, width)
        let context = PresentationDetent.Context(maxDetentValue: contentLimit, environment: sheet.environment)
        func extent(_ height: CGFloat) -> CGFloat {
            height >= contentLimit ? limit : min(limit, margin + (height + bottom) * scale)
        }
        let values = appearance.detents?.values ?? [preferredSize?.height.map { .height($0) } ?? .large]
        let available = values.compactMap { detent in
            detent.height(in: context).map { Stop(detent: detent, height: extent($0)) }
        }.sorted { $0.height < $1.height }
        stops = available.isEmpty ? [Stop(detent: .large, height: maximum)] : available
        let chosen = sheet.selected ?? appearance.detents?.selected
        index = stops.firstIndex { $0.detent == chosen } ?? 0
        if let limit = appearance.interaction?.limit?.height(in: context) {
            backgroundEnabled = stops[index].height <= extent(limit)
        } else {
            backgroundEnabled = false
        }
    }

    var current: Stop { stops[index] }
    var largest: Stop { stops[stops.count - 1] }
}

private struct SheetRim: View {
    let surface: UnevenRoundedRectangle

    var body: some View {
        let pixel = PhoneMetrics.Bar.hairline
        ZStack {
            surface.strokeBorder(Color.black.opacity(0.18), lineWidth: 2 * pixel).padding(-2 * pixel)
            surface.strokeBorder(PhoneMetrics.Bar.reflection(0.8), lineWidth: pixel)
            surface.strokeBorder(PhoneMetrics.Bar.reflection(0.34), lineWidth: 2 * pixel).padding(pixel)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Sample the visible extent before layout so the sheet, scroll viewport and
/// lazy rows all use the same geometry throughout a detent animation.
private struct SheetExtent<Content: View>: View, Animatable {
    var extent: CGFloat
    let content: (CGFloat) -> Content

    var animatableData: CGFloat {
        get { extent }
        set { extent = newValue }
    }

    var body: some View { content(extent) }
}

extension PhoneSheet {
    // Fit to flat black, gray and white regions behind the dimming layer.
    private static let glassTint = Color.dynamic(Color.rgb(1, 1, 1, 0.52), Color.rgb(0.63, 0.63, 0.63, 0.2))
    private static let glassGrabber = Color.dynamic(Color.rgb(0, 0, 0.04, 0.27), Color.rgb(0.93, 0.93, 0.97, 0.34))

    var body: some View {
        GeometryReader { proxy in
            let appearance = entry.appearance
            let stops = SheetStops(size: proxy.size, sheet: self, appearance: appearance)
            let sizingLimit = CGSize(width: min(proxy.size.width, Self.maximumWidth),
                                     height: max(0, proxy.size.height - insets.top - bottomInset))
            let keyboard = insets.bottom > bottomInset
            let start = keyboard ? stops.maximum : stops.current.height
            let minimum = stops.stops[0].height
            let extent = min(keyboard ? stops.maximum : stops.largest.height, start - (drag ?? 0))
            SheetExtent(extent: extent) { extent in
                let height = max(minimum, extent)
                let pull = max(0, minimum - extent)
                let full = height >= stops.maximum
                let floating = stops.floatingAmount(at: height)
                let margin = stops.inset * floating
                let scale = 1 - 2 * margin / max(1, stops.width)
                let radius = max(0, appearance.cornerRadius ?? (44 - 4 * floating))
                // The floating lower edge follows the display with an 8 pt gutter.
                // Square displays still have a small corner. Keep the ordinary
                // rounded card when the platform supplies no display geometry.
                let display = stops.width == proxy.size.width ? environment.phoneDisplayCornerRadius : nil
                let lower = display.map { max(22, $0 - stops.inset) } ?? 40
                let bottomRadius = full ? 0 : max(0, appearance.cornerRadius ?? lower * floating)
                let surface = UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: bottomRadius,
                                                     bottomTrailingRadius: bottomRadius, topTrailingRadius: radius)
                let custom = appearance.backgroundView != nil || appearance.background != nil
                // Native switches material near the midpoint of the final drag,
                // while the transform continues all the way to large.
                let glass = !custom && !environment.accessibilityReduceTransparency && floating > 0.5
                let cardHeight = max(0, height - margin)
                let indicator = appearance.indicator == .visible ||
                    (appearance.indicator != .hidden && stops.stops.count > 1)
                let placement = appearance.placement
                let trailing = environment.layoutDirection == .rightToLeft ? Alignment.bottomLeading : .bottomTrailing
                let leading = environment.layoutDirection == .rightToLeft ? Alignment.bottomTrailing : .bottomLeading
                let alignment: Alignment = switch placement {
                case .center: .center
                case .leading: leading
                case .trailing: trailing
                case .automatic: .bottom
                }
                let entranceTravel = placement == .center ? (proxy.size.height + cardHeight) / 2 : cardHeight / scale
                // The sliding surface survives a queued reopening. The editor
                // and its toolbar belong to just one visit.
                let page = _PhoneNavigationLevel(content: AnyView(_PresentationContent(entry: entry)),
                                                 pop: nil, inlineByDefault: false).id(visit)
                return ZStack(alignment: alignment) {
                    Color.black.opacity(stops.backgroundEnabled ? 0 : (environment.colorScheme == .dark ? 0.48 : 0.2))
                        .contentShape(Rectangle())
                        .onTapGesture { entry.interactiveDismiss() }
                        .allowsHitTesting(!stops.backgroundEnabled)
                        .accessibilityHidden(true)
                    PhoneSheetSizingContent(entry: entry, content: AnyView(page), limit: sizingLimit)
                        // SheetExtent already sampled the motion. Keep the clip,
                        // scale and hit target in the same geometry on this frame.
                        .animation(nil) { content in
                            content
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .padding(EdgeInsets(leading: insets.leading, bottom: insets.bottom, trailing: insets.trailing))
                                .background(alignment: appearance.backgroundAlignment) {
                                    if let background = appearance.backgroundView {
                                        background.modifier(_RestoreAnimationScope())
                                    }
                                }
                                .overlay(alignment: .top) {
                                    if indicator {
                                        Capsule().fill(glass ? Self.glassGrabber : Color.secondary.opacity(0.5))
                                            .frame(width: 60, height: 4).padding(.top, 6)
                                            .allowsHitTesting(false).accessibilityHidden(true)
                                    }
                                }
                                .clipShape(surface)
                                .background {
                                    if appearance.backgroundView == nil {
                                        // The same surface draws both materials, so
                                        // switching cannot leave a transparent frame.
                                        let style = appearance.background ??
                                            AnyShapeStyle(glass ? Self.glassTint : _PhoneNavigationLevel.sheetBackground)
                                        surface.fill(style).allowsHitTesting(false)
                                    }
                                }
                                .overlay {
                                    if glass { SheetRim(surface: surface) }
                                }
                                .frame(width: stops.width, height: cardHeight / scale)
                                .scaleEffect(scale, anchor: .bottom)
                                .frame(width: stops.width * scale, height: cardHeight, alignment: .bottom)
                                .modifier(SheetDragModifier(entry: entry, openingDistance: entranceTravel, pull: pull,
                                                            beginClosing: { closing = true },
                                                            reopen: {
                                                                closing = false
                                                                drag = nil
                                                                visit += 1
                                                            },
                                                            expansion: max(0, stops.largest.height - start),
                                                            glassRadius: glass ? radius * scale : nil,
                                                            glassBottomRadius: glass ? bottomRadius * scale : 0,
                                                            scrollsFirst: appearance.contentInteraction == .scrolls) { phase, translation, velocity in
                                    move(phase, translation: translation, velocity: velocity, stops: stops, start: start)
                                })
                                .modifier(semantics(stops, onCard: true))
                                .padding(.bottom, margin)
                                .offset(y: pull)
                        }
                        .allowsHitTesting(!closing)
                        .accessibilityHidden(closing)
                        .environment(\.isPhoneSheet, true)
                        .environment(\.hasCustomSheetBackground, custom)
                        .environment(\.phoneSheetGlass, glass)
                }
                .opacity(1)
                .modifier(semantics(stops, onCard: false))
            }
            .onChange(of: stops.backgroundEnabled, initial: true) { _, enabled in
                entry.dimsPhoneBackground?.setValue(!enabled)
            }
            .onChange(of: keyboard, initial: true) {
                if keyboard && stops.index < stops.stops.count - 1 { select(stops.largest) }
            }
            .onChange(of: appearance.detents?.selected) { selected = nil }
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
            if let detents = entry.appearance.detents, let selection = detents.selection {
                if selection.wrappedValue != stop.detent { selection.wrappedValue = stop.detent }
                // The sheet preference arrives after commit. Start the motion now
                // if the binding accepted the new selection.
                let accepted = selection.wrappedValue
                if accepted != detents.selected { selected = accepted }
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
                // On dismissal, keep the last dragged position until the card leaves.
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
