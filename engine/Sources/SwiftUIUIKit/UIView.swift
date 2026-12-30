import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

@MainActor
open class UIResponder: NSObject {
    public nonisolated static let keyboardWillChangeFrameNotification = Notification.Name("UIKeyboardWillChangeFrameNotification")
    public nonisolated static let keyboardFrameBeginUserInfoKey = "UIKeyboardFrameBeginUserInfoKey"
    public nonisolated static let keyboardFrameEndUserInfoKey = "UIKeyboardFrameEndUserInfoKey"

    public override init() { super.init() }

    /// Always false: a view of this module never has the keyboard.
    open var isFirstResponder: Bool { false }

    @discardableResult
    open func becomeFirstResponder() -> Bool {
        note("UIResponder.becomeFirstResponder")
        return false
    }
}

@MainActor open class CALayer: NSObject {
    public required override init() { super.init() }
}

/// A view that knows its place, its window and its size, and hears about them. It is never drawn.
@MainActor
open class UIView: UIResponder {
    open class var layerClass: AnyClass { CALayer.self }
    public private(set) lazy var layer: CALayer = {
        guard let type = type(of: self).layerClass as? CALayer.Type else {
            note("UIView.layerClass")
            return CALayer()
        }
        return type.init()
    }()
    var texture: (any _TextureLayer)? {
        type(of: self).layerClass == CALayer.self ? nil : layer as? any _TextureLayer
    }

    public static let noIntrinsicMetric: CGFloat = -1

    open var frame: CGRect {
        didSet { if frame.size != oldValue.size { layoutSubviews() } }
    }
    open var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    open var backgroundColor: UIColor? { didSet { looksChanged() } }
    open var alpha: CGFloat = 1 { didSet { looksChanged() } }
    open var isUserInteractionEnabled = true
    open var accessibilityIdentifier: String?
    open var accessibilityLabel: String?
    open private(set) var interactions: [any UIInteraction] = []

    open func addInteraction(_ interaction: any UIInteraction) {
        guard !interactions.contains(where: { $0 === interaction }) else { return }
        interaction.view?.removeInteraction(interaction)
        interaction.willMove(to: self)
        interactions.append(interaction)
        interaction.didMove(to: self)
    }

    open func removeInteraction(_ interaction: any UIInteraction) {
        guard let index = interactions.firstIndex(where: { $0 === interaction }) else { return }
        interaction.willMove(to: nil)
        interactions.remove(at: index)
        interaction.didMove(to: nil)
    }

    open private(set) weak var superview: UIView?
    open private(set) var subviews: [UIView] = []
    open var window: UIWindow? { superview?.window }

    public init(frame: CGRect) {
        self.frame = frame
        super.init()
    }
    public convenience override init() { self.init(frame: .zero) }

    open func addSubview(_ view: UIView) { view.move(to: self) }
    open func removeFromSuperview() { move(to: nil) }

    private func move(to parent: UIView?) {
        guard parent !== superview else { return }
        let before = window
        willMove(toSuperview: parent)
        superview?.subviews.removeAll { $0 === self }
        superview = parent
        parent?.subviews.append(self)
        parent?.looksChanged()
        didMoveToSuperview()
        if window !== before { windowChanged() }
    }

    private func windowChanged() {
        didMoveToWindow()
        for view in subviews { view.windowChanged() }
    }

    /// For the representable around the view: something in it may now show.
    var onLooksChange: (() -> Void)?
    private func looksChanged() {
        onLooksChange?()
        superview?.looksChanged()
    }

    open func willMove(toSuperview newSuperview: UIView?) {}
    open func didMoveToSuperview() {}
    open func didMoveToWindow() {}
    /// Called when the size changes.
    open func layoutSubviews() {}
    open var intrinsicContentSize: CGSize { CGSize(width: Self.noIntrinsicMetric, height: Self.noIntrinsicMetric) }
    open var traitCollection: UITraitCollection { window?.traitCollection ?? UITraitCollection(userInterfaceStyle: .light) }

    /// Views of UIKit that would show something of their own.
    var drawsItself: Bool { false }

    var isInvisible: Bool {
        if alpha == 0 { return true }
        return !drawsItself && (backgroundColor == nil || backgroundColor == .clear) && subviews.allSatisfy(\.isInvisible)
    }
}

/// Only so that code can ask for it: text is entered in SwiftUI's `TextField` and `TextEditor`.
@MainActor
public protocol UITextInput: AnyObject {}

/// `UITextField` and `UITextView` are here for these names. SwiftUI's text fields do not post them: reported when an app asks for one.
open class UITextField: UIView, UITextInput {
    public nonisolated static var textDidBeginEditingNotification: Notification.Name { neverPosted("UITextFieldTextDidBeginEditingNotification") }
    public nonisolated static var textDidEndEditingNotification: Notification.Name { neverPosted("UITextFieldTextDidEndEditingNotification") }
    override var drawsItself: Bool { true }
}

open class UITextView: UIView, UITextInput {
    public nonisolated static var textDidBeginEditingNotification: Notification.Name { neverPosted("UITextViewTextDidBeginEditingNotification") }
    public nonisolated static var textDidEndEditingNotification: Notification.Name { neverPosted("UITextViewTextDidEndEditingNotification") }
    override var drawsItself: Bool { true }
}

func neverPosted(_ name: String) -> Notification.Name {
    note(name)
    return Notification.Name(name)
}
