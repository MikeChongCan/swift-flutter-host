import Testing
@testable import _SwiftUICore

@MainActor
struct ColorResolutionTests {
    @Test func accentTintResolvesToTheSystemAccent() {
        var environment = EnvironmentValues()
        environment.tint = .accentColor
        #expect(Color.accentColor.resolve(in: environment) == Color.blue.resolve(in: environment))
        environment.tint = .accentColor.opacity(0.5)
        #expect(Color.accentColor.resolve(in: environment).opacity == Color.blue.resolve(in: environment).opacity * 0.5)
    }

    /// Where the backend does not say otherwise.
    @Test func textColorsAreThoseOfMacOS() {
        var environment = EnvironmentValues()
        let styles: [HierarchicalShapeStyle] = [.primary, .secondary, .tertiary, .quaternary]
        func opacities() -> [Float] { styles.map { $0._resolveColor(in: environment).opacity } }
        #expect(opacities() == [0.85, 0.5, 0.26, 0.1])
        #expect(Color.primary.resolve(in: environment) == Color.Resolved(red: 0, green: 0, blue: 0, opacity: 0.85))
        #expect(Color.secondary.resolve(in: environment).opacity == 0.5)
        environment.colorScheme = .dark
        #expect(opacities() == [0.85, 0.55, 0.25, 0.1])
        #expect(Color.primary.resolve(in: environment) == Color.Resolved(red: 1, green: 1, blue: 1, opacity: 0.85))
        environment.colorScheme = .light
        environment.foregroundStyle = AnyShapeStyle(Color(red: 1, green: 0, blue: 0))
        #expect(opacities() == [1, 0.5 / 0.85, 0.26 / 0.85, 0.1 / 0.85])
    }

    @Test func aLevelIsOneOfTheStyleAroundIt() {
        var environment = EnvironmentValues()
        func set(_ style: some ShapeStyle) { environment.foregroundStyles.setForeground(style) }
        let red = Color(red: 1, green: 0, blue: 0)
        set(red)
        set(HierarchicalShapeStyle.secondary)
        #expect(ForegroundStyle()._resolveColor(in: environment) == Color.Resolved(red: 1, green: 0, blue: 0, opacity: 0.5 / 0.85))
        #expect(HierarchicalShapeStyle.primary._resolveColor(in: environment) == red.resolve(in: environment))
        set(HierarchicalShapeStyle.secondary)
        let half: Float = 0.5 / 0.85
        #expect(ForegroundStyle()._resolveColor(in: environment).opacity == half)
        environment.foregroundStyle = nil
        set(HierarchicalShapeStyle.secondary.opacity(0.5))
        #expect(ForegroundStyle()._resolveColor(in: environment).opacity == 0.25)
    }

    @Test func explicitTintReplacesTheAccent() {
        var environment = EnvironmentValues()
        environment.tint = .orange
        #expect(Color.accentColor.resolve(in: environment) == Color.orange.resolve(in: environment))
    }

    @Test func separatorColorFollowsLabelColors() {
        var environment = EnvironmentValues()
        #expect(Color.separator.resolve(in: environment) == Color.Resolved(red: 0, green: 0, blue: 0, opacity: 0.1))
        environment.colorScheme = .dark
        #expect(Color.separator.resolve(in: environment) == Color.Resolved(red: 1, green: 1, blue: 1, opacity: 0.1))
        environment.labelColors = .iOS
        #expect(Color.separator.resolve(in: environment) == Color.Resolved(red: 84 / 255, green: 84 / 255, blue: 88 / 255, opacity: 0.6))
        environment.colorScheme = .light
        #expect(Color.separator.resolve(in: environment) == Color.Resolved(red: 60 / 255, green: 60 / 255, blue: 67 / 255, opacity: 0.29))
    }
}
