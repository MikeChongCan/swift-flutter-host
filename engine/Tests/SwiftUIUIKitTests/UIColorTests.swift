import Foundation
import SwiftUIUIKit
import Testing
import _SwiftUICore

@Suite struct UIColorTests {
    private func parts(_ color: Color, _ scheme: ColorScheme) -> [Int] {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let value = color.resolve(in: environment)
        return [value.red * 255, value.green * 255, value.blue * 255, value.opacity * 100].map { Int($0.rounded()) }
    }

    @Test func systemColoursHaveALightAndADarkValue() {
        #expect(parts(Color(uiColor: .secondarySystemGroupedBackground), .light) == [255, 255, 255, 100])
        #expect(parts(Color(uiColor: .secondarySystemGroupedBackground), .dark) == [28, 28, 30, 100])
        // Without the label, as with Apple's.
        #expect(parts(Color(.separator), .light) == [60, 60, 67, 12])
        #expect(parts(Color(.separator).opacity(0.5), .dark) == [84, 84, 88, 25])
        #expect(parts(Color(.clear), .dark) == [0, 0, 0, 0])
    }

    @Test func fixedColoursAndTintInNestedProviders() {
        for scheme in [ColorScheme.light, .dark] {
            #expect(parts(Color(UIColor.white), scheme) == [255, 255, 255, 100])
            #expect(parts(Color(UIColor.black), scheme) == [0, 0, 0, 100])
            #expect(parts(Color(UIColor.lightText), scheme) == [255, 255, 255, 60])
            #expect(parts(Color(UIColor.red), scheme) == [255, 0, 0, 100])
        }
        let dynamic = UIColor { $0.userInterfaceStyle == .dark ? .tintColor : .systemFill }
        #expect(parts(Color(dynamic), .dark) == [0, 145, 255, 100])
        #expect(parts(Color(dynamic), .light) == [120, 120, 128, 20])
    }

    @Test func aProviderGivesAColourForEachStyle() {
        let color = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0, blue: 0, alpha: 1) : .systemGray6 })
        #expect(parts(color, .light) == [242, 242, 247, 100])
        #expect(parts(color, .dark) == [255, 0, 0, 100])
    }

    @Test func aResolvedColourNoLongerChanges() {
        let dark = UIColor.systemBackground.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        #expect(parts(Color(dark), .light) == [0, 0, 0, 100])
        #expect(UIColor(red: 2, green: -1, blue: 0, alpha: 1) == UIColor(red: 1, green: 0, blue: 0, alpha: 1))
        #expect(UIColor.systemBackground != UIColor.label)
    }

    /// In the places of a view where an app uses them: the compiler must find `UIColor` from the point alone.
    @MainActor private struct Card: View {
        let selected: Bool
        var body: some View {
            Text("a").background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(selected ? Color.accentColor : Color(.separator), lineWidth: 1))
                .foregroundStyle(Color(uiColor: .systemBackground))
        }
    }

    @MainActor @Test func aCardCompiles() { _ = Card(selected: true).body }
}
