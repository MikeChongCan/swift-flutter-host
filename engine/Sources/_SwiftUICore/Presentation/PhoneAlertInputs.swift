// A field in an alert belongs between the message and the actions. Keep the
// original controls, including their bindings, focus and accessibility modifiers.
private protocol AlertInput {}
extension TextField: AlertInput {}
extension SecureField: AlertInput {}
extension ModifiedContent: AlertInput where Content: AlertInput, Modifier: ViewModifier {}

// A presenting: or item: alert wraps the supplied actions in a conditional Group.
@MainActor private protocol AlertBranch {
    var alertContent: (any View)? { get }
}

extension Group: AlertBranch where Content: View {
    var alertContent: (any View)? { content }
}

extension Optional: AlertBranch where Wrapped: View {
    var alertContent: (any View)? { if let self { self } else { nil } }
}

extension _ConditionalContent: AlertBranch where TrueContent: View, FalseContent: View {
    var alertContent: (any View)? {
        switch storage {
        case .trueContent(let child): child
        case .falseContent(let child): child
        }
    }
}

struct PhoneAlertInputs: View {
    private let fields: [AnyView]
    private let buttons: [AnyView]

    init?(_ actions: AnyView) {
        var fields: [AnyView] = [], buttons: [AnyView] = []
        func collect(_ view: any View) {
            if let erased = view as? AnyView {
                collect(erased.storage.anyView)
            } else if let branch = view as? any AlertBranch {
                if let child = branch.alertContent { collect(child) }
            } else if let list = view as? any _ChildrenReadable {
                for child in list._children { collect(child) }
            } else if view is any AlertInput {
                fields.append(AnyView(view))
            } else if !(view is EmptyView) {
                buttons.append(AnyView(view))
            }
        }
        collect(actions)
        guard !fields.isEmpty else { return nil }
        self.fields = fields
        self.buttons = buttons
    }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(fields.indices, id: \.self) { index in
                fields[index].textFieldStyle(.roundedBorder).frame(maxWidth: .infinity)
            }
            if !buttons.isEmpty {
                if buttons.count <= 2 {
                    HStack(spacing: 8) { choices }
                } else {
                    VStack(spacing: 4) { choices }
                }
            }
        }
    }

    private var choices: some View {
        ForEach(buttons.indices, id: \.self) { index in
            buttons[index].buttonStyle(AlertInputButtonStyle())
        }
    }
}

private struct AlertInputButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .multilineTextAlignment(.center)
            .foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(Color.red) : AnyShapeStyle(.tint))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}
