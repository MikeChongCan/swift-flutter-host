import Foundation

@MainActor
final class PhoneListButtonTarget {
    let appearance: Attribute<ResolvedButton>
    let automatic: Attribute<Bool>
    let actions: RenderActions
    let accessibility: Attribute<AccessibilityProperties>?

    init(appearance: Attribute<ResolvedButton>, automatic: Attribute<Bool>,
         actions: RenderActions, accessibility: Attribute<AccessibilityProperties>?) {
        self.appearance = appearance
        self.automatic = automatic
        self.actions = actions
        self.accessibility = accessibility
    }
}

@MainActor
struct PhoneListButtonScope {
    let target: Attribute<PhoneListButtonTarget?>
    let otherControls: Attribute<Int>

    func registerOtherControl(_ actions: RenderActions, in subgraph: Subgraph) {
        guard actions.primary != nil || actions.pointer != nil || actions.setBool != nil ||
                actions.setText != nil || actions.setDouble != nil || actions.setDate != nil ||
                actions.setColor != nil || actions.scrolled != nil else { return }
        let count = AnyAttribute.withoutDependencies { otherControls.value }
        otherControls.setSourceValueDuringUpdate(count + 1)
        subgraph.onDestroy { [weak otherControls] in
            guard let otherControls, !otherControls.isDestroyed else { return }
            let count = AnyAttribute.withoutDependencies { otherControls.value }
            otherControls.setSourceValueDuringUpdate(count - 1)
        }
    }
}

struct PhoneListButtons: PreferenceKey {
    enum Match {
        case single(PhoneListButtonTarget)
        case multiple
    }
    static var defaultValue: Match? { nil }

    static func reduce(value: inout Match?, nextValue: () -> Match?) {
        guard let next = nextValue() else { return }
        value = value == nil ? next : .multiple
    }
}

/// A row with one automatic button presents it at the cell boundary. Its descendants
/// still lay out normally, so captions and spacers stay where the app put them.
struct _PhoneListButtonRow: ViewModifier {
    typealias Body = Never
    static let highlight = Color.dynamic(Color.rgb(209 / 255, 209 / 255, 214 / 255),
                                         Color.rgb(58 / 255, 58 / 255, 60 / 255))
    var editSelection: (@MainActor () -> Void)?

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let subgraph = inputs.subgraph
        let target = Attribute<PhoneListButtonTarget?>(subgraph, isEqual: { $0 === $1 })
        let otherControls = Attribute(subgraph, equatable: 0)
        let pressed = Attribute(subgraph, equatable: false)
        let content = Attribute<RenderContent>(subgraph, isEqual: { $0 == $1 }) {
            guard let button = target.value else { return .empty }
            var appearance = button.appearance.value
            appearance.isListRow = true
            return .button(appearance)
        }
        var actions = RenderActions()
        actions.primary = { [weak target, weak row = modifier.attribute] in
            guard let button = AnyAttribute.withoutDependencies({ target?.value }) else { return }
            // The automatic button is the cell. In multiple selection mode
            // its tap selects the row, while embedded buttons stay independent.
            if let select = AnyAttribute.withoutDependencies({ row?.value.editSelection }) {
                if AnyAttribute.withoutDependencies({ button.appearance.value.isEnabled }) { select() }
            } else {
                button.actions.primary?()
            }
        }
        actions.keyboardShortcut = { [weak target] in
            AnyAttribute.withoutDependencies { target?.value?.actions.keyboardShortcut?() }
        }
        actions.pressed = { [weak target, weak pressed] held in
            let enabled = AnyAttribute.withoutDependencies { target?.value?.appearance.value.isEnabled == true }
            pressed?.setValue(held && enabled)
        }

        var wrapper = inputs.with(path: "RowButton")
        wrapper.phoneListButtonScope = nil
        wrapper.accessibility = AccessibilityAttachment(properties: Attribute(subgraph, isEqual: { $0 == $1 }) {
            target.value?.accessibility?.value ?? AccessibilityProperties()
        })
        var inactive = RenderActions()
        // Keep this closure so the backend can withdraw interest when a shortcut disappears.
        inactive.keyboardShortcut = actions.keyboardShortcut
        let render = wrapper.makePlatformNode(content: content, actions: inactive)
        let renderer = inputs.host.renderer
        let node = render.parent
        let active = wrapper.forwarding(actions, from: node)
        target.onChange = { button in
            pressed.setSourceValueDuringUpdate(false)
            renderer.setActions(node, button == nil ? inactive : active)
        }
        inputs.child(geometry: inputs.geometry, render: render, path: "Highlight").makeLeafPlatformNode {
            guard pressed.value, target.value?.appearance.value.isEnabled == true else { return .empty }
            return .color(highlight.resolve(in: inputs.environment.value))
        }

        var child = inputs.requesting(PhoneListButtons.self)
        child.render = render
        child.phoneListButtonScope = PhoneListButtonScope(target: target, otherControls: otherControls)
        var outputs = body(child)
        let buttons = outputs.preferences.attribute(for: PhoneListButtons.self, in: subgraph)
        target.setRule {
            guard case .single(let button)? = buttons?.value, otherControls.value == 0, button.automatic.value else { return nil }
            return button
        }
        outputs.preferences[PhoneListButtons.self] = nil
        return outputs
    }
}
