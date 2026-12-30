import Foundation

private struct AccessibilitySpellingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var accessibilitySpelling: Bool {
        get { self[AccessibilitySpellingKey.self] }
        set { self[AccessibilitySpellingKey.self] = newValue }
    }
}

extension View {
    public func accessibilityIgnoresInvertColors(_ active: Bool = true) -> some View {
        _unsupported(active, "accessibilityIgnoresInvertColors: display inversion applies to the entire surface")
    }

    public func speechSpellsOutCharacters(_ value: Bool = true) -> some View {
        environment(\.accessibilitySpelling, value)._accessibility { $0.spellsOutCharacters = value }
    }

    public func speechAdjustedPitch(_ value: Double) -> some View {
        _unsupported(value != 0)
    }

    public func speechAlwaysIncludesPunctuation(_ value: Bool = true) -> some View { _unsupported(value) }

    public func speechAnnouncementsQueued(_ value: Bool = true) -> some View { _unsupported() }
}

extension Text {
    public func speechSpellsOutCharacters(_ value: Bool = true) -> Text { adding(.spellsOutCharacters(value)) }
    public func speechAdjustedPitch(_ value: Double) -> Text { _noteUnsupported(self, value != 0) }
    public func speechAlwaysIncludesPunctuation(_ value: Bool = true) -> Text { _noteUnsupported(self, value) }
    public func speechAnnouncementsQueued(_ value: Bool = true) -> Text { _noteUnsupported(self) }
}
