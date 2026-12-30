import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

#if canImport(ObjectiveC)
import ObjectiveC
#endif

open class UIControl: UIView {
    public struct State: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let normal = Self([])
        public static let highlighted = Self(rawValue: 1 << 0)
        public static let disabled = Self(rawValue: 1 << 1)
        public static let selected = Self(rawValue: 1 << 2)
        public static let focused = Self(rawValue: 1 << 3)
    }

    public struct Event: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let touchUpInside = Self(rawValue: 1 << 6)
        public static let valueChanged = Self(rawValue: 1 << 12)
        public static let primaryActionTriggered = Self(rawValue: 1 << 13)
        public static let editingDidBegin = Self(rawValue: 1 << 16)
        public static let editingChanged = Self(rawValue: 1 << 17)
        public static let editingDidEnd = Self(rawValue: 1 << 18)
        public static let editingDidEndOnExit = Self(rawValue: 1 << 19)
        public static let allEditingEvents = Self(rawValue: 0xF0000)
        public static let allEvents = Self(rawValue: 0xFFFFFFFF)
    }

    open var isEnabled = true { didSet { if oldValue != isEnabled { looksChanged() } } }
    open var isSelected = false { didSet { if oldValue != isSelected { looksChanged() } } }
    open var isHighlighted = false { didSet { if oldValue != isHighlighted { looksChanged() } } }
    open var state: State {
        var state: State = []
        if !isEnabled { state.insert(.disabled) }
        if isHighlighted { state.insert(.highlighted) }
        if isSelected { state.insert(.selected) }
        if isFirstResponder { state.insert(.focused) }
        return state
    }

    private var actions: [(action: UIAction, events: Event)] = []

    open func addAction(_ action: UIAction, for controlEvents: Event) { actions.append((action, controlEvents)) }

    #if canImport(ObjectiveC)
    private struct Target {
        weak var object: NSObject?
        let action: Selector
        var events: Event
    }
    private var targets: [Target] = []

    open func addTarget(_ target: Any?, action: Selector, for controlEvents: Event) {
        guard let target = target as? NSObject else { note("UIControl.addTarget: responder chain targets"); return }
        targets.append(Target(object: target, action: action, events: controlEvents))
    }

    open func removeTarget(_ target: Any?, action: Selector?, for controlEvents: Event) {
        for index in targets.indices {
            if (target == nil || targets[index].object === target as AnyObject?),
               (action == nil || targets[index].action == action) {
                targets[index].events.subtract(controlEvents)
            }
        }
        targets.removeAll { $0.events.isEmpty || $0.object == nil }
    }
    #endif

    open func sendActions(for controlEvents: Event) {
        for entry in actions where !entry.events.intersection(controlEvents).isEmpty {
            entry.action.perform(sender: self)
        }
        #if canImport(ObjectiveC)
        for target in targets where !target.events.intersection(controlEvents).isEmpty {
            guard let object = target.object, object.responds(to: target.action) else { continue }
            _ = object.perform(target.action, with: self)
        }
        #endif
    }
}

public enum NSTextAlignment: Int, Sendable { case left, center, right, justified, natural }
public enum NSLineBreakMode: Int, Sendable {
    case byWordWrapping, byCharWrapping, byClipping, byTruncatingHead, byTruncatingTail, byTruncatingMiddle
}

extension NSTextAlignment {
    func swiftUI(_ direction: LayoutDirection) -> TextAlignment {
        switch self {
        case .left: direction == .leftToRight ? .leading : .trailing
        case .right: direction == .leftToRight ? .trailing : .leading
        case .center: .center
        case .natural, .justified: .leading
        }
    }
}

open class UILabel: UIView {
    private var plainText: String?
    private var styledText: NSAttributedString?
    open var text: String? {
        get { styledText?.string ?? plainText }
        set {
            guard styledText != nil || plainText != newValue else { return }
            styledText = nil
            plainText = newValue
            invalidateIntrinsicContentSize()
        }
    }

    open var attributedText: NSAttributedString? {
        get { styledText }
        set {
            guard styledText != newValue else { return }
            plainText = nil
            styledText = newValue
            if let newValue, newValue.length > 0 {
                newValue.enumerateAttributes(in: NSRange(location: 0, length: newValue.length)) { attributes, _, stop in
                    if !attributes.isEmpty {
                        note("UILabel.attributedText: attributes")
                        stop.pointee = true
                    }
                }
            }
            invalidateIntrinsicContentSize()
        }
    }
    open var font: UIFont! = .systemFont(ofSize: 17) { didSet { if oldValue != font { invalidateIntrinsicContentSize() } } }
    open var textColor: UIColor! = .label { didSet { if oldValue != textColor { looksChanged() } } }
    open var textAlignment: NSTextAlignment = .natural {
        didSet {
            if textAlignment == .justified { note("UILabel.textAlignment: justified") }
            if oldValue != textAlignment { looksChanged() }
        }
    }
    open var lineBreakMode: NSLineBreakMode = .byTruncatingTail {
        didSet {
            if lineBreakMode == .byCharWrapping || lineBreakMode == .byClipping { note("UILabel.lineBreakMode: \(lineBreakMode)") }
            if oldValue != lineBreakMode { invalidateIntrinsicContentSize() }
        }
    }
    open var numberOfLines = 1 { didSet { if oldValue != numberOfLines { invalidateIntrinsicContentSize() } } }
    open var preferredMaxLayoutWidth: CGFloat = 0 {
        didSet { if oldValue != preferredMaxLayoutWidth { invalidateIntrinsicContentSize() } }
    }
    open var adjustsFontSizeToFitWidth = false { didSet { if oldValue != adjustsFontSizeToFitWidth { looksChanged() } } }
    open var minimumScaleFactor: CGFloat = 0 { didSet { if oldValue != minimumScaleFactor { looksChanged() } } }
    open var adjustsFontForContentSizeCategory = false {
        didSet { if oldValue != adjustsFontForContentSizeCategory { invalidateIntrinsicContentSize() } }
    }

    public override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false }
    public required init?(coder: NSCoder) { super.init(coder: coder); isUserInteractionEnabled = false }

    var displayFont: UIFont {
        let font = font ?? .systemFont(ofSize: 17)
        return adjustsFontForContentSizeCategory ? UIFontMetrics.default.scaledFont(for: font, compatibleWith: traitCollection) : font
    }

    var displayText: Text {
        Text(verbatim: text ?? "").font(Font(displayFont)).foregroundColor(textColor.map(Color.init(uiColor:)))
    }

    override var drawsItself: Bool { !(text ?? "").isEmpty }

    open override var intrinsicContentSize: CGSize {
        sizeThatFits(CGSize(width: preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : .infinity, height: .infinity))
    }

    open override func sizeThatFits(_ size: CGSize) -> CGSize {
        guard drawsItself else { return .zero }
        let environment = environmentValues
        let backend = window?.graph?._backend ?? ViewGraph._live.last?._backend
        var text = displayText.resolve(in: environment)
        text.lineLimit = numberOfLines > 0 ? numberOfLines : nil
        text.alignment = textAlignment.swiftUI(environment.layoutDirection)
        return backend?.measureText(text, proposal: ProposedViewSize(width: size.width.isFinite ? max(0, size.width) : nil, height: nil))
            ?? CGSize(width: TextMeasurer.measure(displayText, in: environment)?.width ?? 0, height: displayFont.lineHeight)
    }
}

open class UIImageView: UIView {
    open var image: UIImage? { didSet { if oldValue !== image { invalidateIntrinsicContentSize() } } }
    open var highlightedImage: UIImage? { didSet { if oldValue !== highlightedImage { invalidateIntrinsicContentSize() } } }
    open var isHighlighted = false { didSet { if oldValue != isHighlighted { invalidateIntrinsicContentSize() } } }

    public override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false }
    public required init?(coder: NSCoder) { super.init(coder: coder); isUserInteractionEnabled = false }

    public convenience init(image: UIImage?) { self.init(image: image, highlightedImage: nil) }

    public convenience init(image: UIImage?, highlightedImage: UIImage?) {
        self.init(frame: CGRect(origin: .zero, size: image?.size ?? .zero))
        self.image = image
        self.highlightedImage = highlightedImage
    }

    var displayedImage: UIImage? { isHighlighted ? (highlightedImage ?? image) : image }
    override var drawsItself: Bool { displayedImage != nil }
    open override var intrinsicContentSize: CGSize {
        guard let displayedImage else { return CGSize(width: Self.noIntrinsicMetric, height: Self.noIntrinsicMetric) }
        return displayedImage.size == .zero ? CGSize(width: 17, height: 17) : displayedImage.size
    }
}
