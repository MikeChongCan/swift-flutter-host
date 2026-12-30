import Foundation

public enum MaterialActiveAppearance: Equatable, Hashable, Sendable {
    case automatic, active, inactive, matchWindow
}

private struct MaterialActiveAppearanceKey: EnvironmentKey { static let defaultValue = MaterialActiveAppearance.automatic }
private struct WindowMaterialKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    public var materialActiveAppearance: MaterialActiveAppearance {
        get { self[MaterialActiveAppearanceKey.self] }
        set { self[MaterialActiveAppearanceKey.self] = newValue }
    }

    var _isWindowMaterial: Bool {
        get { self[WindowMaterialKey.self] }
        set { self[WindowMaterialKey.self] = newValue }
    }
}

extension View {
    public func materialActiveAppearance(_ appearance: MaterialActiveAppearance) -> some View {
        environment(\.materialActiveAppearance, appearance)
    }
}
