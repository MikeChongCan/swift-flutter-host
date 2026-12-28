import Foundation
import SwiftUIHeadless
import SwiftUIUIKit
import Testing
import _SwiftUICore

extension Shared {
    @MainActor @Suite struct UIFontTests {
        @Test func systemFontsKeepContinuousWeightAndDistinguishTabularDigitsFromMonospace() {
            let font = UIFont.monospacedSystemFont(ofSize: 15, weight: .init(rawValue: 0.375))
            let resolved = Font(font).resolve()
            #expect(resolved.size == 15)
            #expect(resolved.weight.value == 0.375)
            #expect(resolved.design == .monospaced)
            #expect(!resolved.monospacedDigit)
            let digits = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold)
            #expect(Font(digits) == Font.system(size: 13, weight: .bold).monospacedDigit())
            #expect(Font(UIFont.italicSystemFont(ofSize: 19)).resolve().italic)
            #expect(UIFont(descriptor: font.fontDescriptor, size: 0) == font)
            #expect(font.withSize(11).fontDescriptor.pointSize == 11)
            #expect(font.withSize(11).withSize(15) == font)
        }

        @Test func metricsDoNotRequireAWindowOrRoundToPixels() {
            let font = UIFont.systemFont(ofSize: 17)
            #expect(font.lineHeight == 20.287109375)
            #expect(font.ascender == 16.1865234375)
            #expect(font.descender == -4.1005859375)
            #expect(font.leading == 0)
            #expect(font.capHeight == 11.97802734375)
            #expect(font.xHeight == 8.9482421875)
            #expect(UIFont.monospacedSystemFont(ofSize: 17, weight: .regular).xHeight == 8.98974609375)
            #expect(UIFont.boldSystemFont(ofSize: 24).xHeight == 12.4921875)
            #expect(UIFont.systemFont(ofSize: 72).xHeight == 36.5625)
        }

        @Test func aDescriptorChangesOnlyTheRequestedFeature() {
            let font = UIFont.monospacedDigitSystemFont(ofSize: 16, weight: .medium)
            let descriptor = font.fontDescriptor.addingAttributes([
                .featureSettings: [[UIFontDescriptor.FeatureKey.type: kStylisticAlternativesType,
                                    .selector: kStylisticAltOneOnSelector]]
            ])
            let alternate = UIFont(descriptor: descriptor, size: 0)
            let resolved = Font(alternate.withSize(24)).resolve()
            #expect(resolved.usesStylisticSetOne && resolved.monospacedDigit && resolved.weight == .medium)
            #expect(!Font(font).resolve().usesStylisticSetOne)
            let notes = Shared.notes {
                let unsupported = descriptor.addingAttributes([.featureSettings: [[UIFontDescriptor.FeatureKey.type: 999, .selector: 7]]])
                #expect(Font(UIFont(descriptor: unsupported, size: 0)) == Font(font))
            }
            #expect(notes == ["UIFontDescriptor.featureSettings"])
        }

        @Test func preferredFontsAndScalingUseDifferentStyleTables() {
            let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraLarge)
            #expect(traits.preferredContentSizeCategory.isAccessibilityCategory)
            #expect(UIContentSizeCategory(.accessibility4) == traits.preferredContentSizeCategory)
            let headline = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traits)
            #expect(headline.pointSize == 47)
            #expect(Font(headline).resolve(.accessibility4).weight == .semibold)
            #expect(Font(headline).resolve(.accessibility4).size == 47)
            #expect(UIFont.preferredFont(forTextStyle: .title1, compatibleWith: traits).pointSize == 53)
            let base = UIFont.monospacedDigitSystemFont(ofSize: 13.25, weight: .medium)
            let metrics = UIFontMetrics(forTextStyle: .headline)
            #expect(metrics.scaledFont(for: base, compatibleWith: traits).pointSize == 31)
            #expect(UIFontMetrics.default.scaledFont(for: base, compatibleWith: traits).pointSize == 34)
            let capped = metrics.scaledFont(for: base, maximumPointSize: 24, compatibleWith: traits)
            #expect(capped == base.withSize(24))
        }

        @Test func scaledDistancesRoundToTheRequestedPixelScale() {
            let category = UITraitCollection(preferredContentSizeCategory: .extraExtraLarge)
            let two = UITraitCollection(traitsFrom: [category, UITraitCollection(displayScale: 2)])
            let three = UITraitCollection(traitsFrom: [UITraitCollection(displayScale: 3), category])
            #expect(UIFontMetrics.default.scaledValue(for: 1, compatibleWith: two) == 1)
            #expect(UIFontMetrics.default.scaledValue(for: 1, compatibleWith: three) == CGFloat(4) / 3)
            #expect(UIFontMetrics.default.scaledValue(for: 24, compatibleWith: two) == 28.5)
            #expect(UIFontMetrics.default.scaledValue(for: 24, compatibleWith: three) == CGFloat(85) / 3)
        }

        @Test(.enabled(if: Shared.canShowViews)) func currentWindowSuppliesTheSizeAndPixelScale() {
            let host = TestHost(Text("A"))
            defer { withExtendedLifetime(host) {} }
            host.graph.setEnvironment { $0.dynamicTypeSize = .xxLarge; $0.displayScale = 3 }
            #expect(UIApplication.shared.preferredContentSizeCategory == .extraExtraLarge)
            #expect(UIFont.preferredFont(forTextStyle: .subheadline).pointSize == 19)
            #expect(UIFontMetrics.default.scaledValue(for: 24) == CGFloat(85) / 3)
            #expect(UIFontMetrics.default.scaledValue(for: 24, compatibleWith: UITraitCollection(displayScale: 2)) == 28.5)
            let small = UITraitCollection(preferredContentSizeCategory: .extraSmall)
            #expect(UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: small).pointSize == 11)
        }
    }
}
