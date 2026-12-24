import _SwiftUICore

/// The text of the focused field (plan, rules 19 to 21). The binding is the truth.
///
/// `observed` is what Swift last read from the binding. It is not what Flutter shows: while the user composes, a value that the
/// binding changed is kept from Flutter. So an app write is a binding that differs from `observed`, not from Flutter's text.
@MainActor
struct FocusedField {
    enum Answer: Equatable {
        /// The app has set the field. Replaces the text and ends a composition.
        case write(TextFieldValue)
        /// The binding has changed the edit, for example cut it to a length.
        case transform(TextFieldValue)
    }

    struct Edit {
        var text: String
        /// Nil: Flutter has none.
        var selection: Range<Int>?
        var isComposing = false
    }

    let id: Int32
    private weak var node: RenderNode?
    private(set) var observed: TextFieldValue

    init?(id: Int32, node: RenderNode) {
        guard let value = node.actions.currentText?() else { return nil }
        self.id = id
        self.node = node
        observed = value
    }

    private func read() -> TextFieldValue? { node?.actions.currentText?() }

    /// The app has written since the last call.
    var hasUnseenWrite: Bool { read().map { $0 != observed } ?? false }

    private static func isSame(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }

    /// After any call.
    mutating func appWrite() -> Answer? {
        guard let value = read(), value != observed else { return nil }
        observed = value
        return .write(value)
    }

    /// One edit by the user. `refused`: the app wrote first and Flutter does not show that yet, so the edit was made on old text.
    mutating func apply(_ edit: Edit, refused: inout Bool, suppressed: inout Bool) -> Answer? {
        if let write = appWrite() {
            refused = true
            return write
        }
        guard let actions = node?.actions else { return nil }
        if !Self.isSame(edit.text, observed.text) { actions.setText?(edit.text) }
        // The binding's setter may have moved the selection itself. That one counts.
        let written = read(), count = written?.text.utf16.count ?? 0
        let isMoved = written?.selection.map { $0 != observed.selection?.clamped(to: 0..<count) } ?? false
        if !isMoved, let selection = edit.selection { actions.setSelection?(selection) }
        guard let value = read() else { return nil }
        observed = value
        let isKept = Self.isSame(value.text, edit.text) && (value.selection == nil || edit.selection == nil || value.selection == edit.selection)
        if isKept { return nil }
        if edit.isComposing {
            suppressed = true
            return nil
        }
        return .transform(value)
    }
}
