import Foundation

public enum PaletteSelectionEffect: Equatable, Sendable {
    case automatic, custom
    case symbolVariant(SymbolVariants)
}

extension PaletteSelectionEffect {
    @MainActor func applyToPaletteLabel(_ environment: inout EnvironmentValues) {
        let iconOnly = IconOnlyLabelStyle()
        let identity = ObjectIdentifier(IconOnlyLabelStyle.self)
        if environment.labelStyleBox?.identity != identity {
            environment.labelStyleBox = AnyLabelStyleBox(make: { AnyView(iconOnly.makeBody(configuration: $0)) },
                                                          identity: identity, style: iconOnly)
        }
        environment.highlightsPaletteImage = self == .automatic
        if case .symbolVariant(let variant) = self {
            let names = environment.symbolVariants.names
            environment.symbolVariants = SymbolVariants(names: names + variant.names.filter { !names.contains($0) })
        }
    }
}

private enum PaletteSelectionEffectKey: EnvironmentKey {
    static let defaultValue = PaletteSelectionEffect.automatic
}

private enum PaletteGroupKey: EnvironmentKey { static let defaultValue = false }
private enum PaletteHighlightsImageKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var paletteSelectionEffect: PaletteSelectionEffect {
        get { self[PaletteSelectionEffectKey.self] }
        set { self[PaletteSelectionEffectKey.self] = newValue }
    }

    var isInPaletteGroup: Bool {
        get { self[PaletteGroupKey.self] }
        set { self[PaletteGroupKey.self] = newValue }
    }

    var highlightsPaletteImage: Bool {
        get { self[PaletteHighlightsImageKey.self] }
        set { self[PaletteHighlightsImageKey.self] = newValue }
    }
}

extension View {
    public func paletteSelectionEffect(_ effect: PaletteSelectionEffect) -> some View {
        environment(\.paletteSelectionEffect, effect)
    }
}

enum PaletteUsesCustomImageColor: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct PaletteOptionModifier: ViewModifier {
    let selected: Bool
    let select: @MainActor () -> Void

    func body(content: Content) -> some View {
        Button(action: select) { content.modifier(PaletteSelectionAppearance(selected: selected)) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PaletteSelectionAppearance: ViewModifier {
    let selected: Bool
    @Environment(\.paletteSelectionEffect) private var effect

    func body(content: Content) -> some View {
        let automatic = selected && effect == .automatic
        content
            .modifier(PaletteLabelEnvironment(effect: selected ? effect : .custom))
            .frame(minWidth: 40, minHeight: 40)
            .backgroundPreferenceValue(PaletteUsesCustomImageColor.self) { custom in
                if automatic && custom {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
    }
}

private struct PaletteLabelEnvironment: ViewModifier {
    let effect: PaletteSelectionEffect
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        var child = inputs
        let effect = modifier.project(inputs) { $0.effect }.attribute
        child.paletteLabelEffect = effect
        child.environment = inputs.environment.map(inputs.subgraph) { parent in
            var values = parent
            effect.value.applyToPaletteLabel(&values)
            return values
        }
        return body(child)
    }
}
