import Foundation
import Testing
import SwiftUIHeadless
@_spi(FlutterBackend) @testable import _SwiftUICore

@MainActor
struct InputEnvironmentTests {
    struct Probe: View {
        @Environment(\.self) var environment
        var body: some View {
            let e = environment
            if e.buttonRepeatBehavior == .disabled && e.buttonSizing == .flexible &&
                e.menuOrder == .fixed && e.menuIndicatorVisibility == .hidden &&
                e.labelIconToTitleSpacing == 7 && e.labelReservedIconWidth == 23 &&
                e.keyboardShortcut != nil && e.symbolColorRenderingMode == .gradient &&
                e.symbolVariableValueMode == .draw && e.allowedDynamicRange == .standard &&
                e.scrollDismissesKeyboardMode == .interactively && !e.isScrollEnabled {
                Text("Matched")
            }
        }
    }

    @Test func existingModifiersWritePublicEnvironmentValues() {
        let host = TestHost(Probe().buttonRepeatBehavior(.disabled).buttonSizing(.flexible)
            .menuOrder(.fixed).menuIndicator(.hidden).labelIconToTitleSpacing(7).labelReservedIconWidth(23)
            .keyboardShortcut("a").symbolColorRenderingMode(.gradient).symbolVariableValueMode(.draw)
            .allowedDynamicRange(.standard).scrollDismissesKeyboard(.interactively).scrollDisabled(true))
        #expect(host.texts.contains("Matched"))
        var environment = EnvironmentValues()
        #expect(environment.buttonRepeatBehavior == .automatic)
        environment.displayScale = 4
        #expect(environment.pixelLength == 0.25)
        let button = TestHost(Button("Press") {}.environment(\.buttonRepeatBehavior, .enabled))
        #expect(button.allViews.contains { if case .button(let b) = $0.content { b.repeats } else { false } })
    }

    @Test func scrollConfigurationReachesTheRenderer() throws {
        let host = TestHost(ScrollView { Text("Row") }.environment(\.isScrollEnabled, false)
            .environment(\.scrollDismissesKeyboardMode, .immediately))
        let scroll = try #require(host.allViews.compactMap { node -> ResolvedScrollView? in
            if case .scrollView(let scroll) = node.content { return scroll }
            return nil
        }.first)
        #expect(scroll.dismissesKeyboard && !scroll.isScrollEnabled && scroll.showsIndicators)
        let geometry = ScrollGeometry(contentOffset: .init(x: 1, y: 2), contentSize: .init(width: 20, height: 500),
                                      contentInsets: .init(top: 4), containerSize: .init(width: 20, height: 50))
        #expect(geometry.visibleRect.origin.y == 2 && geometry.debugDescription.contains("500"))
        #expect(ScrollPhase.decelerating.debugDescription == "decelerating")
        #expect(ViewAlignedScrollTargetBehavior.viewAligned(anchor: .bottom).anchor == .bottom)
        #expect(ViewAlignedScrollTargetBehavior.viewAligned(limitBehavior: .alwaysByOne).limit == .alwaysByOne)
    }

    @Test func unavailableInputsAreReportedAndDoNotDisableTouch() {
        #expect(ScrollInputKind.look != .look(axes: .vertical))
        let host = TestHost(ScrollView { Text("Row") }.scrollInputBehavior(.disabled, for: .look)
            .scrollInputBehavior(.enabled, for: .handGestureShortcut).handGestureShortcut(.primaryAction)
            .assistiveAccessNavigationIcon(systemImage: "star"))
        #expect(host.allViews.contains { if case .scrollView(let s) = $0.content { s.isScrollEnabled } else { false } })
        #expect(Set(host.backend.unsupported) == ["scrollInputBehavior", "handGestureShortcut", "assistiveAccessNavigationIcon"])
        let disabled = TestHost(Text("Row").handGestureShortcut(.primaryAction, isEnabled: false)
            .scrollInputBehavior(.automatic, for: .look).scrollInputBehavior(.disabled, for: .handGestureShortcut))
        #expect(disabled.backend.unsupported.isEmpty)
        #expect(TestHost(Text("Row").assistiveAccessNavigationIcon(Image(systemName: "star"))).backend.unsupported == ["assistiveAccessNavigationIcon"])
    }

    @Test func imageConfigurationAndDynamicRange() {
        var e = EnvironmentValues()
        e.allowedDynamicRange = .high
        let image = Image("progress", variableValue: 0.7, label: Text("Progress"))
        _ = UnsupportedNotes.shared.take()
        let resolved = image.allowedDynamicRange(.standard).resolve(in: e)
        #expect(resolved.variableValue == 0.7 && resolved.accessibilityLabel == "Progress")
        #expect(!UnsupportedNotes.shared.take().contains("allowedDynamicRange: HDR image output"))
        _ = image.resolve(in: e)
        #expect(UnsupportedNotes.shared.take().contains("allowedDynamicRange: HDR image output"))
        let decoration = Image(decorative: "progress", variableValue: 0.2).allowedDynamicRange(.constrainedHigh).resolve(in: .init())
        #expect(decoration.isDecorative && decoration.variableValue == 0.2)
        #expect(UnsupportedNotes.shared.take().contains("allowedDynamicRange: HDR image output"))
    }

    @Test func shortcutsKeepLocalizationAndAdditionalModifierFlags() {
        let shortcut = KeyboardShortcut("k", modifiers: [.capsLock, .numericPad], localization: .custom)
        #expect(EventModifiers.all.contains(shortcut.modifiers))
        #expect(shortcut.modifiers.intersection(.command).isEmpty)
        let host = TestHost(Button("Key") {}.keyboardShortcut(shortcut))
        #expect(host.allViews.contains { $0.node?.actions.keyboardShortcut?() == shortcut })
        #expect(Set(host.backend.unsupported) == ["keyboardShortcut: localization", "keyboardShortcut: capsLock or numericPad"])
    }

    @Test func customControlHapticsAreDistinctAndReportTheirFallbackOnDelivery() {
        struct Screen: View {
            @State var count = 0
            var body: some View {
                Button("Change") { count += 1 }.sensoryFeedback(.press(.tab), trigger: count)
            }
        }
        #expect(SensoryFeedback.impact == .impact(weight: .medium))
        let patterns: [SensoryFeedback] = [.press(.tab), .press(.slider), .press(.buttonIconOnly),
                                          .press(.toggle), .press(.button), .release(.slider),
                                          .selection(.on), .selection(.off), .selection(.minimum), .selection(.maximum)]
        #expect(Set(patterns).count == patterns.count)
        #expect(patterns[5].flexibility == .soft && patterns[8].kind == .decrease && patterns[9].kind == .increase)
        var played = [SensoryFeedback]()
        let host = TestHost(Screen().environment(\._haptics, HapticPerformer { played.append($0) }))
        _ = UnsupportedNotes.shared.take()
        host.tap("Change")
        #expect(played == [.press(.tab)] && played.first?.kind == .impact)
        #expect(UnsupportedNotes.shared.take().contains("SensoryFeedback: control-specific haptic pattern"))
    }
}

extension InputEnvironmentTests {
    @Test func scrollingPreservesOnlyTheRequestedAxes() {
        var position = ScrollPosition(idType: Int.self, x: 15, y: 20)
        #expect(position.x == 15 && position.y == 20 && position.point == CGPoint(x: 15, y: 20))
        position.scrollTo(x: 2)
        #expect(position.x == 2 && position.y == nil)
        position.scrollTo(y: 8)
        #expect(position.x == nil && position.y == 8)
        position.scrollTo(x: 40, y: 30)
        #expect(position.point == CGPoint(x: 40, y: 30) && position.request == 3)
        position.isPositionedByUser = true
        #expect(position.x == nil && position.y == nil)
    }
}

extension InputEnvironmentTests {
    @Test func hostStylusActionsPreservePoseAndDisabledState() throws {
        let pose = PencilHoverPose(location: CGPoint(x: 5, y: 10), anchor: .top, zDistance: 0.2,
                                   altitude: .degrees(35), azimuth: .degrees(10), roll: .degrees(12))
        var taps = [PencilDoubleTapGestureValue]()
        var phases = [PencilSqueezeGesturePhase]()
        let host = TestHost(Text("Tools").onPencilDoubleTap { taps.append($0) }
            .onPencilSqueeze { phases.append($0) }.interactionActivityTrackingTag("drawing"))
        let actions = host.allViews.compactMap { $0.node?.actions }
        let tap = try #require(actions.compactMap(\.pencilDoubleTap).first)
        let squeeze = try #require(actions.compactMap(\.pencilSqueeze).first)
        #expect(actions.contains { $0.interactionActivityTag?() == "drawing" })
        tap(.init(hoverPose: pose))
        squeeze(.active(.init(hoverPose: pose)))
        squeeze(.ended(.init(hoverPose: nil)))
        squeeze(.failed)
        #expect(taps.first?.hoverPose == pose)
        #expect(phases == [.active(.init(hoverPose: pose)), .ended(.init(hoverPose: nil)), .failed])
        let disabled = TestHost(Text("Off").onPencilDoubleTap { taps.append($0) }.disabled(true))
        let disabledHandlers = disabled.allViews.compactMap { $0.node?.actions.pencilDoubleTap }
        let ignored = try #require(disabledHandlers.first)
        ignored(.init(hoverPose: nil))
        #expect(taps.count == 1)
        var values = EnvironmentValues()
        _ = UnsupportedNotes.shared.take()
        #expect(values.preferredPencilDoubleTapAction == .ignore && values.preferredPencilSqueezeAction == .ignore)
        #expect(Set(UnsupportedNotes.shared.take()) == ["preferredPencilDoubleTapAction", "preferredPencilSqueezeAction"])
        values.preferredPencilDoubleTapAction = .switchEraser
        values.preferredPencilSqueezeAction = .showContextualPalette
        #expect(values.preferredPencilDoubleTapAction == .switchEraser && values.preferredPencilSqueezeAction == .showContextualPalette)
    }
}
