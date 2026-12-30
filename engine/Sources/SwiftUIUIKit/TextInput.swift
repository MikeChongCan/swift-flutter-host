import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@_spi(UIKit) import _SwiftUICore

@MainActor public protocol UITextInput: AnyObject {}

private func editingName(_ name: String) -> Notification.Name {
    _ = UIWindow.observeFocus
    return Notification.Name(name)
}

public enum UIReturnKeyType: Int, Sendable {
    case `default`, go, google, join, next, route, search, send, yahoo, done, emergencyCall, `continue`

    var submitLabel: SubmitLabel {
        switch self {
        case .default: .return
        case .go: .go
        case .google, .search, .yahoo: .search
        case .join: .join
        case .next: .next
        case .route: .route
        case .send: .send
        case .done, .emergencyCall: .done
        case .continue: .continue
        }
    }
}

@MainActor
public protocol UITextFieldDelegate: AnyObject {
    func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool
    func textFieldDidBeginEditing(_ textField: UITextField)
    func textFieldShouldEndEditing(_ textField: UITextField) -> Bool
    func textFieldDidEndEditing(_ textField: UITextField)
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool
    func textFieldShouldReturn(_ textField: UITextField) -> Bool
}

extension UITextFieldDelegate {
    public func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool { true }
    public func textFieldDidBeginEditing(_ textField: UITextField) {}
    public func textFieldShouldEndEditing(_ textField: UITextField) -> Bool { true }
    public func textFieldDidEndEditing(_ textField: UITextField) {}
    public func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool { true }
    public func textFieldShouldReturn(_ textField: UITextField) -> Bool { true }
}

open class UITextField: UIControl, UITextInput {
    public enum BorderStyle: Int, Sendable { case none, line, bezel, roundedRect }

    public nonisolated static let textDidBeginEditingNotification = editingName("UITextFieldTextDidBeginEditingNotification")
    public nonisolated static let textDidEndEditingNotification = editingName("UITextFieldTextDidEndEditingNotification")
    public nonisolated static let textDidChangeNotification = Notification.Name("UITextFieldTextDidChangeNotification")

    open weak var delegate: (any UITextFieldDelegate)?
    open var text: String? { didSet { if oldValue != text { looksChanged() } } }
    open var placeholder: String? { didSet { if oldValue != placeholder { invalidateIntrinsicContentSize() } } }
    open var font: UIFont? { didSet { if oldValue != font { invalidateIntrinsicContentSize() } } }
    open var textColor: UIColor? { didSet { if oldValue != textColor { looksChanged() } } }
    open var textAlignment: NSTextAlignment = .natural {
        didSet {
            if textAlignment == .justified { note("UITextField.textAlignment: justified") }
            if oldValue != textAlignment { looksChanged() }
        }
    }
    open var isSecureTextEntry = false { didSet { if oldValue != isSecureTextEntry { looksChanged() } } }
    open var borderStyle: BorderStyle = .none {
        didSet { if oldValue != borderStyle { invalidateIntrinsicContentSize() } }
    }
    open var returnKeyType: UIReturnKeyType = .default { didSet { if oldValue != returnKeyType { looksChanged() } } }
    #if !canImport(ObjectiveC)
    open var keyboardType: UIKeyboardType = .default { didSet { if oldValue != keyboardType { looksChanged() } } }
    open var textContentType: UITextContentType? { didSet { if oldValue != textContentType { looksChanged() } } }
    #endif

    var displayFont: UIFont { font ?? .systemFont(ofSize: 17) }
    override var drawsItself: Bool { true }
    open override var intrinsicContentSize: CGSize {
        let measured = TextMeasurer.measure(Text(verbatim: placeholder ?? "").font(Font(displayFont)), in: environmentValues)
        return CGSize(width: max(80, (measured?.width ?? 0) + 16),
                      height: max(28, measured?.height ?? displayFont.lineHeight) + (borderStyle == .roundedRect ? 6 : 0))
    }

    public private(set) var isEditing = false
    open override var canBecomeFirstResponder: Bool { isEnabled && isUserInteractionEnabled }
    open override var isFirstResponder: Bool { isEditing }

    @discardableResult
    open override func becomeFirstResponder() -> Bool { window != nil && changeFocus(true) }
    @discardableResult
    open override func resignFirstResponder() -> Bool { changeFocus(false) }

    @discardableResult
    func changeFocus(_ editing: Bool, force: Bool = false) -> Bool {
        guard isEditing != editing else { return true }
        if editing {
            guard canBecomeFirstResponder, delegate?.textFieldShouldBeginEditing(self) != false else { return false }
            guard window?.takeFirstResponder(self) != false else { return false }
        } else {
            guard force || delegate?.textFieldShouldEndEditing(self) != false else { return false }
            window?.releaseFirstResponder(self)
        }
        isEditing = editing
        if editing { delegate?.textFieldDidBeginEditing(self) } else { delegate?.textFieldDidEndEditing(self) }
        NotificationCenter.default.post(name: editing ? Self.textDidBeginEditingNotification : Self.textDidEndEditingNotification, object: self)
        sendActions(for: editing ? .editingDidBegin : .editingDidEnd)
        looksChanged()
        return true
    }

    func userChangedText(_ value: String) {
        let old = text ?? ""
        guard old != value else { return }
        let (range, replacement) = textChange(from: old, to: value)
        guard delegate?.textField(self, shouldChangeCharactersIn: range, replacementString: replacement) != false else {
            looksChanged()
            return
        }
        text = value
        NotificationCenter.default.post(name: Self.textDidChangeNotification, object: self)
        sendActions(for: .editingChanged)
    }

    func submit() {
        guard delegate?.textFieldShouldReturn(self) != false else { return }
        sendActions(for: .editingDidEndOnExit)
        _ = resignFirstResponder()
    }
}

@MainActor
public protocol UITextViewDelegate: UIScrollViewDelegate {
    func textViewShouldBeginEditing(_ textView: UITextView) -> Bool
    func textViewShouldEndEditing(_ textView: UITextView) -> Bool
    func textViewDidBeginEditing(_ textView: UITextView)
    func textViewDidEndEditing(_ textView: UITextView)
    func textViewDidChange(_ textView: UITextView)
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool
}

extension UITextViewDelegate {
    public func textViewShouldBeginEditing(_ textView: UITextView) -> Bool { true }
    public func textViewShouldEndEditing(_ textView: UITextView) -> Bool { true }
    public func textViewDidBeginEditing(_ textView: UITextView) {}
    public func textViewDidEndEditing(_ textView: UITextView) {}
    public func textViewDidChange(_ textView: UITextView) {}
    public func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool { true }
}

open class UITextView: UIScrollView, UITextInput {
    public nonisolated static let textDidBeginEditingNotification = editingName("UITextViewTextDidBeginEditingNotification")
    public nonisolated static let textDidEndEditingNotification = editingName("UITextViewTextDidEndEditingNotification")
    public nonisolated static let textDidChangeNotification = Notification.Name("UITextViewTextDidChangeNotification")

    open var text: String! = "" { didSet { if oldValue != text { invalidateIntrinsicContentSize() } } }
    open var font: UIFont? { didSet { if oldValue != font { invalidateIntrinsicContentSize() } } }
    open var textColor: UIColor? { didSet { if oldValue != textColor { looksChanged() } } }
    open var textAlignment: NSTextAlignment = .natural {
        didSet {
            if textAlignment == .justified { note("UITextView.textAlignment: justified") }
            if oldValue != textAlignment { looksChanged() }
        }
    }
    open var isEditable = true { didSet { if oldValue != isEditable { looksChanged() } } }
    open var isSelectable = true {
        didSet { if !isSelectable && isEditable { note("UITextView.isSelectable: editing requires selection") } }
    }
    open var textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0) {
        didSet { if oldValue != textContainerInset { invalidateIntrinsicContentSize() } }
    }
    #if !canImport(ObjectiveC)
    open var keyboardType: UIKeyboardType = .default { didSet { if oldValue != keyboardType { looksChanged() } } }
    open var textContentType: UITextContentType? { didSet { if oldValue != textContentType { looksChanged() } } }
    #endif

    private var textDelegate: (any UITextViewDelegate)? { delegate as? any UITextViewDelegate }
    var displayFont: UIFont { font ?? .systemFont(ofSize: 17) }
    override var drawsItself: Bool { true }

    open override var intrinsicContentSize: CGSize {
        CGSize(width: Self.noIntrinsicMetric, height: isScrollEnabled ? Self.noIntrinsicMetric : sizeThatFits(bounds.size).height)
    }

    open override func sizeThatFits(_ size: CGSize) -> CGSize {
        let width = size.width.isFinite && size.width > 0 ? size.width : nil
        let inset = textContainerInset
        let resolved = Text(verbatim: text ?? "").font(Font(displayFont)).resolve(in: environmentValues)
        let proposed = ProposedViewSize(width: width.map { max(0, $0 - inset.left - inset.right) }, height: nil)
        let measured = (window?.graph?._backend ?? ViewGraph._live.last?._backend)?.measureText(resolved, proposal: proposed)
            ?? CGSize(width: width ?? 0, height: displayFont.lineHeight)
        return CGSize(width: max(0, measured.width + inset.left + inset.right),
                      height: max(displayFont.lineHeight, measured.height) + inset.top + inset.bottom)
    }

    private var isEditing = false
    open override var canBecomeFirstResponder: Bool { isEditable && isUserInteractionEnabled }
    open override var isFirstResponder: Bool { isEditing }

    @discardableResult
    open override func becomeFirstResponder() -> Bool { window != nil && changeFocus(true) }
    @discardableResult
    open override func resignFirstResponder() -> Bool { changeFocus(false) }

    @discardableResult
    func changeFocus(_ editing: Bool, force: Bool = false) -> Bool {
        guard isEditing != editing else { return true }
        if editing {
            guard canBecomeFirstResponder, textDelegate?.textViewShouldBeginEditing(self) != false else { return false }
            guard window?.takeFirstResponder(self) != false else { return false }
        } else {
            guard force || textDelegate?.textViewShouldEndEditing(self) != false else { return false }
            window?.releaseFirstResponder(self)
        }
        isEditing = editing
        if editing { textDelegate?.textViewDidBeginEditing(self) } else { textDelegate?.textViewDidEndEditing(self) }
        NotificationCenter.default.post(name: editing ? Self.textDidBeginEditingNotification : Self.textDidEndEditingNotification, object: self)
        looksChanged()
        return true
    }

    func userChangedText(_ value: String) {
        let old = text ?? ""
        guard isEditable, old != value else { return }
        let (range, replacement) = textChange(from: old, to: value)
        guard textDelegate?.textView(self, shouldChangeTextIn: range, replacementText: replacement) != false else {
            looksChanged()
            return
        }
        text = value
        textDelegate?.textViewDidChange(self)
        NotificationCenter.default.post(name: Self.textDidChangeNotification, object: self)
    }
}

private func textChange(from old: String, to new: String) -> (NSRange, String) {
    let before = Array(old), after = Array(new)
    let prefix = zip(before, after).prefix { $0 == $1 }.count
    let suffix = zip(before.dropFirst(prefix).reversed(), after.dropFirst(prefix).reversed()).prefix { $0 == $1 }.count
    let leading = String(before.prefix(prefix)).utf16.count
    let removed = String(before[prefix..<(before.count - suffix)]).utf16.count
    return (NSRange(location: leading, length: removed), String(after[prefix..<(after.count - suffix)]))
}

struct UIKitTextFieldContent: View {
    let field: UITextField
    let revision: Int
    @FocusState private var focused: Bool
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let binding = Binding(get: { field.text ?? "" }, set: { field.userChangedText($0) })
        Group {
            if field.isSecureTextEntry {
                SecureField(field.placeholder ?? "", text: binding)
            } else {
                TextField(field.placeholder ?? "", text: binding)
            }
        }
        .modifier(UIKitFieldStyle(style: field.borderStyle))
        .font(Font(field.displayFont))
        .foregroundColor(field.textColor.map(Color.init(uiColor:)))
        .multilineTextAlignment(field.textAlignment.swiftUI(direction))
        .submitLabel(field.returnKeyType.submitLabel)
        #if !canImport(ObjectiveC)
        .keyboardType(field.keyboardType)
        .textContentType(field.textContentType)
        #endif
        .disabled(!field.isEnabled)
        .accessibilityLabel(Text(verbatim: field.accessibilityLabel ?? ""), isEnabled: field.accessibilityLabel != nil)
        .environment(\._hasUIKitTextInput, true)
        .focused($focused)
        .onChange(of: field.isFirstResponder, initial: true) { focused = field.isFirstResponder }
        .onChange(of: focused) { _, value in
            if !field.changeFocus(value) { focused = field.isFirstResponder }
        }
        .onSubmit { field.submit() }
    }
}

private struct UIKitFieldStyle: ViewModifier {
    let style: UITextField.BorderStyle

    @ViewBuilder
    func body(content: Content) -> some View {
        switch style {
        case .none: content.textFieldStyle(.plain)
        case .roundedRect: content.textFieldStyle(.roundedBorder)
        case .line, .bezel:
            content.textFieldStyle(.plain).padding(.horizontal, 4).border(Color(uiColor: .separator))
        }
    }
}

struct UIKitTextViewContent: View {
    let view: UITextView
    let revision: Int
    @FocusState private var focused: Bool
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let insets = view.textContainerInset
        let binding = Binding(get: { view.text ?? "" }, set: { view.userChangedText($0) })
        Group {
            if view.isEditable {
                TextEditor(text: binding)
                    .environment(\._hasUIKitTextInput, true)
                    .focused($focused)
                    .onChange(of: view.isFirstResponder, initial: true) { focused = view.isFirstResponder }
                    .onChange(of: focused) { _, value in
                        if !view.changeFocus(value) { focused = view.isFirstResponder }
                    }
            } else {
                ScrollView {
                    if view.isSelectable {
                        Text(verbatim: view.text ?? "").frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    } else {
                        Text(verbatim: view.text ?? "").frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .scrollDisabled(!view.isScrollEnabled)
            }
        }
        .font(Font(view.displayFont))
        .foregroundColor(view.textColor.map(Color.init(uiColor:)))
        .multilineTextAlignment(view.textAlignment.swiftUI(direction))
        .accessibilityLabel(Text(verbatim: view.accessibilityLabel ?? ""), isEnabled: view.accessibilityLabel != nil)
        #if !canImport(ObjectiveC)
        .keyboardType(view.keyboardType)
        .textContentType(view.textContentType)
        #endif
        .padding(EdgeInsets(top: insets.top, leading: direction == .leftToRight ? insets.left : insets.right,
                            bottom: insets.bottom, trailing: direction == .leftToRight ? insets.right : insets.left))
    }
}
