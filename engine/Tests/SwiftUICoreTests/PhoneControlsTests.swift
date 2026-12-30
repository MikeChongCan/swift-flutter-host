import Foundation
import Observation
import SwiftUIHeadless
import Testing
import _SwiftUICore

@MainActor
@Suite(.serialized)
struct PhoneControlsTests {
    @Observable final class Volume {
        var value = 0.5
        var editing: [Bool] = []
        var disabled = false
    }

    private func shapes(_ host: TestHost) -> [HeadlessView] {
        host.allViews.filter { if case .shape = $0.content { return true }; return false }
    }

    private func element(_ label: String, in host: TestHost) throws -> AccessibilityProperties {
        let matches = host.allViews.compactMap(\.accessibility).filter { $0.label == label }
        try #require(matches.count == 1)
        return matches[0]
    }

    @Test func switchUsesOneActivationForLabelAndTrack() throws {
        let model = FormModel()
        let host = TestHost(Form {
            Toggle("Due", isOn: Binding(get: { model.enabled }, set: { model.enabled = $0 }))
                .tint(.red)
        }, interfaceFamily: .phone)
        let off = try element("Due", in: host)
        #expect(off.isOn == false && off.traits.contains(.isToggle))
        #expect(off.actions.map(\.kind) == [.standard(.default)])
        let before = try #require(shapes(host).first { $0.frame.width == 37 }).absoluteFrame
        host.tap("Due")
        #expect(model.enabled)
        let on = try element("Due", in: host)
        #expect(on.isOn == true)
        let after = try #require(shapes(host).first { $0.frame.width == 37 }).absoluteFrame
        #expect(after.minX > before.minX)
        let track = try #require(shapes(host).first { $0.frame.width == 63 })
        guard case .shape(let shape) = track.content else { Issue.record("Missing switch"); return }
        #expect(shape.fill == Color.red.resolve(in: EnvironmentValues()))
        on.actions.first?.perform()
        host.flush()
        #expect(!model.enabled)
    }

    @Test func switchExtendsTwoPointsPastTheTrailingRowInset() throws {
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let host = TestHost(Form {
                Toggle("Beacon", isOn: .constant(true))
            }.environment(\.layoutDirection, direction),
            size: CGSize(width: 393, height: 200), interfaceFamily: .phone)
            let track = try #require(shapes(host).first { $0.frame.width == 63 }).absoluteFrame
            #expect(track.height == 28)
            #expect(direction == .leftToRight ? track.maxX == 359 : track.minX == 34)
        }
    }

    @Test func linkChevronFitsTheTrailingAccessory() throws {
        let host = TestHost(List {
            NavigationLink("Beacon") { Text("Details") }
        }, size: CGSize(width: 393, height: 200), interfaceFamily: .phone)
        let chevron = try #require(host.allViews.first { view in
            if case .shape(let mark) = view.content, mark.path.elements.count == 3 {
                #expect(mark.lineWidth == 1.92)
                #expect(mark.strokeStyle?.lineCap == .round && mark.strokeStyle?.lineJoin == .round)
                return true
            }
            return false
        }).absoluteFrame
        #expect(chevron.size == CGSize(width: 7, height: 12))
        #expect(abs(chevron.midX - 1053.5 / 3) < 0.001)
    }

    @Test func disabledSwitchMirrorsAtLargeTextSize() throws {
        let model = FormModel()
        let host = TestHost(Toggle("Due", isOn: Binding(get: { model.enabled }, set: { model.enabled = $0 }))
            .toggleStyle(.switch)
            .disabled(true)
            .dynamicTypeSize(.accessibility2)
            .environment(\.colorScheme, .dark)
            .environment(\.layoutDirection, .rightToLeft), interfaceFamily: .phone)
        let label = try #require(host.view(withText: "Due")).absoluteFrame
        let track = try #require(shapes(host).first { $0.frame.width == 63 }).absoluteFrame
        let thumb = try #require(shapes(host).first { $0.frame.width == 37 }).absoluteFrame
        #expect(label.minX > track.maxX)
        #expect(thumb.midX > track.midX)
        let disabled = try element("Due", in: host)
        #expect(disabled.isDisabled && disabled.actions.isEmpty)
        let light = TestHost(Toggle("Due", isOn: .constant(false)), interfaceFamily: .phone)
        let normal = try #require(light.view(withText: "Due")).absoluteFrame
        #expect(label.height > normal.height * 1.5)
        let lightTrack = try #require(shapes(light).first { $0.frame.width == 63 })
        let darkTrack = try #require(shapes(host).first { $0.frame.width == 63 })
        #expect(lightTrack.content != darkTrack.content)
        host.tap("Due")
        #expect(!model.enabled)
    }

    @Test func mixedSourcesAndHiddenLabel() throws {
        let first = FormModel()
        let second = FormModel()
        first.enabled = true
        let sources = [first, second].map { model in
            Binding(get: { model.enabled }, set: { model.enabled = $0 })
        }
        let host = TestHost(Toggle("All", sources: sources, isOn: \.self).labelsHidden(), interfaceFamily: .phone)
        #expect(host.texts.isEmpty)
        let mixed = try element("All", in: host)
        #expect(mixed.value == "Mixed")
        mixed.actions.first?.perform()
        host.flush()
        #expect(first.enabled && second.enabled)
        #expect(try element("All", in: host).isOn == true)
    }

    @Test func sliderSnapsAndReversesInRTL() throws {
        let model = Volume()
        let host = TestHost(Slider(value: Binding(get: { model.value }, set: { model.value = $0 }),
                                   in: 0...1, step: 0.25) { Text("Level") } onEditingChanged: {
            model.editing.append($0)
        }
        .frame(width: 200)
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.colorScheme, .dark), interfaceFamily: .phone)
        let target = try #require(host.allViews.first { $0.node?.actions.pointer != nil })
        let pointer = try #require(target.node?.actions.pointer)
        pointer(PointerEvent(phase: .began, location: CGPoint(x: 100, y: 22), timestamp: 0))
        pointer(PointerEvent(phase: .moved, location: CGPoint(x: 60, y: 22), timestamp: 0.1))
        host.flush()
        #expect(model.value == 0.75)
        pointer(PointerEvent(phase: .ended, location: CGPoint(x: 0, y: 22), timestamp: 0.2))
        host.flush()
        #expect(model.value == 1 && model.editing == [true, false])
        let end = try element("Level", in: host)
        #expect(end.actions.map(\.kind) == [.adjust(.decrement)])
        end.actions.first?.perform()
        host.flush()
        #expect(model.value == 0.75)
        #expect(model.editing == [true, false, true, false])
        let thumb = try #require(shapes(host).first { $0.frame.height == 24 })
        #expect(thumb.absoluteFrame.midX < target.absoluteFrame.midX)
    }

    @Test func sliderTapFallbackAndDisabledState() throws {
        let model = Volume()
        let slider = Slider(value: Binding(get: { model.value }, set: { model.value = $0 }), step: 0.1) {
            Text("Level")
        }.sliderThumbVisibility(.hidden)
        let host = TestHost(slider, interfaceFamily: .phone)
        let targets = host.allViews.filter { $0.node?.actions.primary != nil }
        try #require(targets.count == 2)
        #expect(shapes(host).count == 2)
        targets[1].node?.actions.primary?()
        host.flush()
        #expect(abs(model.value - 0.6) < 0.0001)
        let disabled = TestHost(slider.disabled(true), interfaceFamily: .phone)
        let element = try element("Level", in: disabled)
        #expect(element.isDisabled && element.actions.isEmpty)
        for view in disabled.allViews { view.node?.actions.primary?() }
        #expect(abs(model.value - 0.6) < 0.0001)
    }

    @Test func sliderKeepsTheGrabPointAndStopsOnCancellation() throws {
        let model = Volume()
        let host = TestHost(Slider(value: Binding(get: { model.value }, set: { model.value = $0 }),
                                   in: -2...3, onEditingChanged: { model.editing.append($0) })
            .frame(width: 237), interfaceFamily: .phone)
        let target = try #require(host.allViews.first { $0.node?.actions.isSliderDrag == true })
        let pointer = try #require(target.node?.actions.pointer)
        // The 37-point thumb has 200 points of travel. Grab it 10 points off center.
        pointer(PointerEvent(phase: .began, location: CGPoint(x: 128.5, y: 22), timestamp: 0))
        pointer(PointerEvent(phase: .moved, location: CGPoint(x: 168.5, y: 22), timestamp: 0.1))
        host.flush()
        #expect(model.value == 1.5 && model.editing == [true])
        let thumb = try #require(shapes(host).first { $0.frame.height == 24 })
        #expect(thumb.absoluteFrame.midX - target.absoluteFrame.minX == 158.5)
        pointer(PointerEvent(phase: .cancelled, location: .zero, timestamp: 0.2))
        pointer(PointerEvent(phase: .ended, location: .zero, timestamp: 0.3))
        host.flush()
        #expect(model.value == 1.5 && model.editing == [true, false])
        #expect(!host.graph.needsUpdate && !host.graph.hasActiveAnimations)
    }

    @Test func disablingSliderEndsEditingAndIgnoresFurtherMovement() throws {
        struct Screen: View {
            @Bindable var model: Volume
            var body: some View {
                Slider(value: $model.value, onEditingChanged: { model.editing.append($0) })
                    .disabled(model.disabled)
                    .frame(width: 200)
            }
        }
        let model = Volume()
        let host = TestHost(Screen(model: model), interfaceFamily: .phone)
        let target = try #require(host.allViews.first { $0.node?.actions.isSliderDrag == true })
        let pointer = try #require(target.node?.actions.pointer)
        pointer(PointerEvent(phase: .began, location: CGPoint(x: 100, y: 22), timestamp: 0))
        pointer(PointerEvent(phase: .moved, location: CGPoint(x: 200, y: 22), timestamp: 0.1))
        model.disabled = true
        host.flush()
        pointer(PointerEvent(phase: .ended, location: .zero, timestamp: 0.2))
        #expect(model.value == 1 && model.editing == [true, false])
        #expect(!host.graph.needsUpdate)
    }

    @Test func sliderKeepsLargeEndLabelsAndAName() throws {
        let slider = Slider(value: .constant(0.5)) { Text("Volume") }
            minimumValueLabel: { Text("1") } maximumValueLabel: { Text("2") }
            .environment(\.layoutDirection, .rightToLeft)
        let normal = TestHost(slider, interfaceFamily: .phone)
        let host = TestHost(slider.dynamicTypeSize(.accessibility2), interfaceFamily: .phone)
        let low = try #require(host.view(withText: "1")).absoluteFrame
        let high = try #require(host.view(withText: "2")).absoluteFrame
        let normalLow = try #require(normal.view(withText: "1")).absoluteFrame
        let normalHigh = try #require(normal.view(withText: "2")).absoluteFrame
        #expect(low.height > normalLow.height * 1.5)
        #expect(high.height > normalHigh.height * 1.5)
        #expect(low.minX > high.maxX)
        #expect(try element("Volume", in: host).value == 0.5.formatted(.percent))
    }

    @Test func stepperDisablesOnlyTheBoundedEnd() throws {
        let model = FormModel()
        let host = TestHost(Stepper("Count", value: Binding(get: { model.value }, set: { model.value = $0 }), in: 1...2)
            .dynamicTypeSize(.accessibility1)
            .environment(\.layoutDirection, .rightToLeft)
            .environment(\.colorScheme, .dark), interfaceFamily: .phone)
        let buttons = host.allViews.filter { if case .button = $0.content { return true }; return false }
        try #require(buttons.count == 2)
        let decrement = try #require(buttons.first { $0.accessibility?.label == "Count, Decrement" })
        let increment = try #require(buttons.first { $0.accessibility?.label == "Count, Increment" })
        let lower = try element("Count", in: host)
        #expect(lower.value == "1" && lower.actions.map(\.kind) == [.adjust(.increment)])
        #expect(increment.absoluteFrame.maxX <= decrement.absoluteFrame.minX)
        decrement.node?.actions.primary?()
        #expect(model.value == 1)
        increment.node?.actions.primary?()
        host.flush()
        #expect(model.value == 2)
        let upper = try element("Count", in: host)
        #expect(upper.value == "2" && upper.actions.map(\.kind) == [.adjust(.decrement)])
        upper.actions.first?.perform()
        host.flush()
        #expect(model.value == 1)
    }

    @Test func disabledStepperHasNoActions() throws {
        let model = FormModel()
        let host = TestHost(Stepper("Count", value: Binding(get: { model.value }, set: { model.value = $0 }))
            .disabled(true), interfaceFamily: .phone)
        let count = try element("Count", in: host)
        #expect(count.isDisabled && count.actions.isEmpty)
        for view in host.allViews { view.node?.actions.primary?() }
        #expect(model.value == 1)
    }

    @Test func progressFillsFromTheRightAndReportsItsValue() throws {
        let host = TestHost(ProgressView("Copy", value: 0.25)
            .frame(width: 200)
            .dynamicTypeSize(.accessibility2)
            .environment(\.colorScheme, .dark)
            .environment(\.layoutDirection, .rightToLeft), interfaceFamily: .phone)
        let bars = shapes(host).map(\.absoluteFrame)
        try #require(bars.count == 2)
        #expect(bars[0].width == 200 && bars[1].width == 50)
        #expect(bars[0].maxX == bars[1].maxX)
        let progress = try element("Copy", in: host)
        #expect(progress.value == 0.25.formatted(.percent) && progress.actions.isEmpty)
    }

    @Test func circularProgressDoesNotRequireATransform() {
        let host = TestHost(VStack {
            ProgressView(value: 0.5).progressViewStyle(.circular)
            ProgressView()
        }, interfaceFamily: .phone)
        #expect(shapes(host).count == 3)
        #expect(!host.allViews.contains { if case .effect(.transform) = $0.content { return true }; return false })
    }
}
