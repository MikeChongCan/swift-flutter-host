import Foundation

/// Translucent overlays for controls and other shapes over an existing surface.
public struct FillShapeStyle: ShapeStyle, Hashable {
    public init() {}

    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        paint(at: 0, in: environment)
    }

    func paint(at level: Int, in environment: EnvironmentValues) -> ResolvedPaint {
        let dark = environment.colorScheme == .dark
        let lightOpacities: [Float] = [0.20, 0.16, 0.12, 0.08, 0.04]
        let darkOpacities: [Float] = [0.36, 0.32, 0.24, 0.18, 0.09]
        let alpha = (dark ? darkOpacities : lightOpacities)[min(level, lightOpacities.count - 1)]
        if environment.interfaceFamily == .phone {
            return .color(Color.Resolved(red: 120 / 255, green: 120 / 255, blue: 128 / 255, opacity: alpha))
        }
        let ink: Float = dark ? 1 : 0
        return .color(Color.Resolved(red: ink, green: ink, blue: ink, opacity: alpha))
    }
}

public struct LinkShapeStyle: ShapeStyle, Hashable {
    public init() {}
    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        .color(Color.link.resolve(in: environment))
    }
}

public struct SelectionShapeStyle: ShapeStyle, Hashable {
    public init() {}
    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        let emphasized = environment.interfaceFamily == .phone || (environment.appearsActive && environment.isFocused)
        return .color((emphasized ? Color.accentColor : Color.listSelection).resolve(in: environment))
    }
}

public struct WindowBackgroundShapeStyle: ShapeStyle, Hashable {
    public init() {}
    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        if environment.interfaceFamily == .phone {
            return .color((environment.colorScheme == .dark ? Color.black : Color.white).resolve(in: environment))
        }
        UnsupportedNotes.shared.add("windowBackground: desktop wallpaper tint is unavailable")
        return .color(Color.classicSidebar.resolve(in: environment))
    }
}

extension ShapeStyle where Self == FillShapeStyle { public static var fill: Self { Self() } }
extension ShapeStyle where Self == LinkShapeStyle { public static var link: Self { Self() } }
extension ShapeStyle where Self == SelectionShapeStyle { public static var selection: Self { Self() } }
extension ShapeStyle where Self == WindowBackgroundShapeStyle { public static var windowBackground: Self { Self() } }
