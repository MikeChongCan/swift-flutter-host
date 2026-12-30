import Foundation
import Observation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@Observable
@MainActor
private final class PhonePickerModel {
    var mode = 0
    var flavor = "Vanilla"
}

@MainActor @Suite(.serialized)
struct PhonePickerTests {
    @Test(arguments: [CGFloat(320), 375])
    func formSegmentsCaptureACompactSingleLineBeforeLayout(width: CGFloat) throws {
        struct Example: View {
            @State private var choice = 1
            var body: some View {
                Form {
                    Picker("Scale", selection: $choice) {
                        Text("Tiny").tag(0)
                        Text("Small").tag(1)
                        Text("Medium").tag(2)
                        Text("Large").tag(3)
                    }
                    .pickerStyle(.segmented)
                }
            }
        }

        let host = TestHost(Example(), size: CGSize(width: width, height: 420), interfaceFamily: .phone)
        let first = try #require(host.view(withText: "Tiny")).absoluteFrame
        for option in ["Tiny", "Small", "Medium", "Large"] {
            let label = try #require(host.view(withText: option))
            guard case .text(let text) = label.content else { Issue.record("Missing segment text"); return }
            #expect(text.font.textStyle == .footnote)
            #expect(text.lineLimit == 1)
            #expect(label.absoluteFrame.midY == first.midY)
            #expect(label.absoluteFrame.height == first.height)
            #expect(label.absoluteFrame.minX >= 0 && label.absoluteFrame.maxX <= width)
        }
    }

    @Test func segmentedPickerHidesItsVisualLabelAndKeepsAccessibleSelection() throws {
        struct Screen: View {
            @Bindable var model: PhonePickerModel
            var body: some View {
                Picker("Mode", selection: $model.mode) {
                    Text("One").tag(0)
                    Text("Two").tag(1)
                }
                .pickerStyle(.segmented)
            }
        }

        let model = PhonePickerModel()
        let host = TestHost(Screen(model: model), size: CGSize(width: 320, height: 100), interfaceFamily: .phone)
        #expect(!host.texts.contains("Mode"))
        #expect(host.view(withText: "One") != nil && host.view(withText: "Two") != nil)
        #expect(host.allViews.contains { $0.accessibility?.label == "Mode" })
        #expect(host.allViews.contains { $0.accessibility?.traits.contains(.isSelected) == true })

        host.tap("Two")
        #expect(model.mode == 1)
        #expect(host.allViews.contains { $0.accessibility?.traits.contains(.isSelected) == true })
    }

    @Test func menuPickerUsesAnAccessibleValueAndPhoneSizedOptions() throws {
        struct Screen: View {
            @Bindable var model: PhonePickerModel
            var body: some View {
                Form {
                    Picker("Flavor", selection: $model.flavor) {
                        Text("Vanilla").tag("Vanilla")
                        Text("Chocolate").tag("Chocolate")
                        Text("Strawberry").tag("Strawberry")
                    }
                    .pickerStyle(.menu)
                }
            }
        }

        let model = PhonePickerModel()
        let host = TestHost(Screen(model: model), size: CGSize(width: 320, height: 120), interfaceFamily: .phone)
        let button = try #require(host.allViews.first { $0.accessibility?.label == "Flavor" })
        #expect(button.accessibility?.value == "Vanilla")
        #expect(textColor("Vanilla", in: host) == Color.accentColor.resolve(in: EnvironmentValues()))
        let rightLabel = try #require(host.view(withText: "Flavor")).absoluteFrame
        let rightValue = try #require(host.view(withText: "Vanilla")).absoluteFrame
        #expect(rightLabel.midX < rightValue.midX)

        let rtl = TestHost(Screen(model: PhonePickerModel()).environment(\.layoutDirection, .rightToLeft),
                           size: CGSize(width: 320, height: 120), interfaceFamily: .phone)
        let leftLabel = try #require(rtl.view(withText: "Flavor")).absoluteFrame
        let leftValue = try #require(rtl.view(withText: "Vanilla")).absoluteFrame
        #expect(leftValue.midX < leftLabel.midX)

        host.tap("Vanilla")
        let option = try #require(host.allViews.first { view in
            view.accessibility?.traits.contains(.isButton) == true && view.allDescendants.contains { $0.text == "Chocolate" }
        })
        #expect(option.frame.height >= 44)
        #expect(host.allViews.contains { view in
            view.accessibility?.traits.contains(.isSelected) == true && view.allDescendants.contains { $0.text == "Vanilla" }
        })

        host.tap("Chocolate")
        host.finishAnimations()
        #expect(model.flavor == "Chocolate")
        #expect(host.allViews.first { $0.accessibility?.label == "Flavor" }?.accessibility?.value == "Chocolate")
        #expect(!host.texts.contains("Strawberry"))
    }

    @Test func explicitMenuUsesFormTintAndAutomaticUsesSecondary() throws {
        let reference = TestHost(Form { Text("Reference").foregroundStyle(Color.secondary) }, interfaceFamily: .phone)
        let secondary = try #require(textColor("Reference", in: reference))
        for style in [PickerStyleKind.automatic, .menu] {
            let host = TestHost(Form {
                Picker("Tone", selection: Binding.constant(1)) {
                    Text("Pine").tag(1)
                }
                .environment(\.pickerStyle, style)
            }.tint(.red), size: CGSize(width: 393, height: 200), interfaceFamily: .phone)
            let color = style == .menu ? Color.red.resolve(in: EnvironmentValues()) : secondary
            #expect(textColor("Pine", in: host) == color)
            let marks = host.allViews.compactMap { view -> CGRect? in
                guard case .image(let image) = view.content else { return nil }
                #expect(image.tint == color)
                return view.absoluteFrame
            }.sorted { $0.minY < $1.minY }
            try #require(marks.count == 2)
            let value = try #require(host.view(withText: "Pine"))
            #expect(abs(value.absoluteFrame.maxX - (357 - 38.0 / 3 - 4)) < 0.001)
            for mark in marks {
                #expect(abs(mark.width - 26.0 / 3) < 0.001)
                #expect(mark.height == 5)
                #expect(abs(mark.midX - 1052.0 / 3) < 0.001)
            }
            #expect(abs(marks[1].maxY - marks[0].minY - 38.0 / 3) < 0.001)
        }
    }

    @Test func desktopMenuPickerRetainsItsExistingDisclosure() {
        struct Screen: View {
            @State var choice = "A"
            var body: some View {
                Picker("Choice", selection: $choice) {
                    Text("A").tag("A")
                    Text("B").tag("B")
                }
            }
        }

        let desktop = TestHost(Screen())
        #expect(hasSymbol("chevron.up.chevron.down", in: desktop))
        #expect(!hasSymbol("chevron.down", in: desktop))
    }

    @Test func segmentedPickerScalesAndKeepsSelectionInDarkRightToLeft() throws {
        struct Screen: View {
            @Bindable var model: PhonePickerModel
            let size: DynamicTypeSize
            var body: some View {
                Picker("Mode", selection: $model.mode) {
                    Text("First option").tag(0)
                    Text("Second option").tag(1)
                }
                .pickerStyle(.segmented)
                .dynamicTypeSize(size)
            }
        }

        let normalModel = PhonePickerModel()
        let normal = TestHost(Screen(model: normalModel, size: .large), interfaceFamily: .phone)
        let normalHeight = try #require(normal.view(withText: "First option")).frame.height

        let rtlModel = PhonePickerModel()
        let rtlScreen = Screen(model: rtlModel, size: .accessibility2)
            .environment(\.layoutDirection, .rightToLeft)
            .environment(\.colorScheme, .dark)
        let rtl = TestHost(rtlScreen, interfaceFamily: .phone)
        let largeHeight = try #require(rtl.view(withText: "First option")).frame.height
        #expect(largeHeight > normalHeight)
        #expect(trackFill(in: rtl) != trackFill(in: normal))

        let first = try #require(rtl.view(withText: "First option"))
        let second = try #require(rtl.view(withText: "Second option"))
        #expect(first.absoluteFrame.midX > second.absoluteFrame.midX)
        rtl.tap("Second option")
        #expect(rtlModel.mode == 1)
    }

    @Test func disabledMenuPickerCannotPresentItsOptions() throws {
        struct Screen: View {
            @Bindable var model: PhonePickerModel
            var body: some View {
                Form {
                    Picker("Flavor", selection: $model.flavor) {
                        Text("Vanilla").tag("Vanilla")
                        Text("Chocolate").tag("Chocolate")
                    }
                    .pickerStyle(.menu)
                    .disabled(true)
                }
            }
        }

        let host = TestHost(Screen(model: PhonePickerModel()), interfaceFamily: .phone)
        let button = try #require(host.allViews.first { $0.accessibility?.label == "Flavor" })
        #expect(button.accessibility?.label == "Flavor")
        #expect(host.allViews.contains { view in
            if case .button(let resolved) = view.content { !resolved.isEnabled } else { false }
        })
        host.tap("Vanilla")
        #expect(!host.texts.contains("Chocolate"))
    }

    private func hasSymbol(_ name: String, in host: TestHost) -> Bool {
        host.allViews.contains {
            if case .image(let image) = $0.content { image.source == .system(name) } else { false }
        }
    }

    private func trackFill(in host: TestHost) -> Color.Resolved? {
        host.allViews.first { view in
            guard case .shape(let shape) = view.content else { return false }
            return shape.fill != nil && view.frame.width > 100 && view.frame.height > 30
        }.flatMap { view in
            if case .shape(let shape) = view.content { shape.fill } else { nil }
        }
    }

    private func textColor(_ name: String, in host: TestHost) -> Color.Resolved? {
        guard let view = host.view(withText: name), case .text(let text) = view.content else { return nil }
        return text.color
    }
}
