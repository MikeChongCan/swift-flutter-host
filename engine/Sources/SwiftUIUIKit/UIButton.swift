import Foundation
import _SwiftUICore

@MainActor
public class UIMenuElement: NSObject {
    public let title: String
    fileprivate init(title: String) { self.title = title }
}

public final class UIAction: UIMenuElement {
    private let handler: @MainActor (UIAction) -> Void
    public private(set) weak var sender: AnyObject?

    public init(title: String = "", handler: @escaping @MainActor (UIAction) -> Void) {
        self.handler = handler
        super.init(title: title)
    }

    func perform(sender: AnyObject? = nil) {
        let previous = self.sender
        self.sender = sender
        handler(self)
        self.sender = previous
    }
}

public final class UIMenu: UIMenuElement {
    public struct Options: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let displayInline = Self(rawValue: 1)
    }

    public let children: [UIMenuElement]
    public let options: Options

    public init(title: String = "", options: Options = [], children: [UIMenuElement]) {
        self.children = children
        self.options = options
        super.init(title: title)
    }
}

@MainActor
public protocol UIInteraction: AnyObject {
    var view: UIView? { get }
    func willMove(to view: UIView?)
    func didMove(to view: UIView?)
}

@MainActor
public final class UIContextMenuInteraction: NSObject, UIInteraction {
    public private(set) weak var view: UIView?
    public func willMove(to view: UIView?) {}
    public func didMove(to view: UIView?) { self.view = view }
}

public final class UIContextMenuConfiguration: NSObject {}

@MainActor
public protocol UIContextMenuInteractionAnimating: AnyObject {
    func addCompletion(_ completion: @escaping () -> Void)
}

private final class MenuAnimator: UIContextMenuInteractionAnimating {
    var completions: [() -> Void] = []
    func addCompletion(_ completion: @escaping () -> Void) { completions.append(completion) }
    func finish() { for completion in completions { completion() } }
}

open class UIButton: UIControl {
    public struct Configuration {
        public var title: String?
        fileprivate var filled = false
        public static func plain() -> Self { Self() }
        public static func filled() -> Self { Self(filled: true) }
    }

    public enum ButtonType: Int, Sendable { case custom, system }
    public enum MenuElementOrder { case automatic, fixed }

    open var configuration: Configuration? { didSet { invalidateIntrinsicContentSize() } }
    open var showsMenuAsPrimaryAction = false { didSet { if oldValue != showsMenuAsPrimaryAction { looksChanged() } } }
    open var preferredMenuElementOrder: MenuElementOrder = .automatic
    open var menu: UIMenu? { didSet { if oldValue !== menu { looksChanged() } } }
    open private(set) var buttonType = ButtonType.custom
    private var titles: [State: String] = [:]
    private var titleColors: [State: UIColor] = [:]
    private var images: [State: UIImage] = [:]
    private var primaryAction: UIAction?
    private let interaction = UIContextMenuInteraction()
    private var presented: UIContextMenuConfiguration?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        addInteraction(interaction)
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        addInteraction(interaction)
    }

    public convenience init(type: ButtonType) {
        self.init(frame: .zero)
        buttonType = type
    }

    public convenience init(configuration: Configuration, primaryAction: UIAction? = nil) {
        self.init(frame: .zero)
        self.configuration = configuration
        self.primaryAction = primaryAction
    }

    open func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                     animator: (any UIContextMenuInteractionAnimating)?) {}
    open func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
                                     animator: (any UIContextMenuInteractionAnimating)?) {}

    open func setTitle(_ title: String?, for state: State) { titles[state] = title; invalidateIntrinsicContentSize() }
    open func title(for state: State) -> String? { titles[state] }
    open func setTitleColor(_ color: UIColor?, for state: State) { titleColors[state] = color; looksChanged() }
    open func titleColor(for state: State) -> UIColor? { titleColors[state] }
    open func setImage(_ image: UIImage?, for state: State) { images[state] = image; invalidateIntrinsicContentSize() }
    open func image(for state: State) -> UIImage? { images[state] }
    open var currentTitle: String? { configuration?.title ?? titles[state] ?? titles[.normal] ?? primaryAction?.title }
    open var currentTitleColor: UIColor? { titleColors[state] ?? titleColors[.normal] }
    open var currentImage: UIImage? { images[state] ?? images[.normal] }
    override var drawsItself: Bool { true }

    open override var intrinsicContentSize: CGSize {
        guard currentTitle != nil || currentImage != nil else { return super.intrinsicContentSize }
        let measurement = currentTitle.flatMap { TextMeasurer.measure(Text(verbatim: $0), in: environmentValues) }
        let image = currentImage.map { $0.size == .zero ? CGSize(width: 17, height: 17) : $0.size } ?? .zero
        return CGSize(width: (measurement?.width ?? 0) + image.width + 16 + (currentTitle != nil && currentImage != nil ? 4 : 0),
                      height: max(measurement?.height ?? 0, image.height) + 16)
    }

    fileprivate func activate() -> UIMenu? {
        guard isEnabled, isUserInteractionEnabled, presented == nil else { return nil }
        guard showsMenuAsPrimaryAction, let menu else {
            if menu != nil { note("UIButton secondary menu") }
            primaryAction?.perform(sender: self)
            sendActions(for: [.touchUpInside, .primaryActionTriggered])
            return nil
        }
        guard !menu.children.isEmpty else { return nil }
        let configuration = UIContextMenuConfiguration(), animator = MenuAnimator()
        presented = configuration
        contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        animator.finish()
        return menu
    }

    func endMenu() {
        guard let configuration = presented else { return }
        presented = nil
        let animator = MenuAnimator()
        contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        animator.finish()
    }
}

struct ButtonContent: View {
    let button: UIButton
    // A representable mutates the same object on every update.
    let version: Int
    @State private var snapshot: UIMenu?
    @State private var presented = false

    var body: some View {
        Button {
            if let menu = button.activate() {
                snapshot = menu
                presented = true
            }
        } label: {
            if button.currentTitle != nil || button.currentImage != nil {
                HStack(spacing: 4) {
                    if let image = button.currentImage { Image(uiImage: image) }
                    if let title = button.currentTitle { Text(verbatim: title) }
                }
                .padding(8)
                .foregroundStyle(button.currentTitleColor.map(Color.init(uiColor:))
                    ?? (button.configuration?.filled == true ? .white : button.inheritedTintColor.map(Color.init(uiColor:)) ?? .accentColor))
                .background(button.configuration?.filled == true ? Color.accentColor : Color.clear)
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .disabled(!button.isEnabled || !button.isUserInteractionEnabled)
        .accessibilityLabel(button.accessibilityLabel ?? button.currentTitle ?? "")
        .onDisappear { button.endMenu() }
        ._presentMenu(isPresented: $presented, onDismiss: {
            snapshot = nil
            button.endMenu()
        }) {
            if let snapshot { MenuRows(menu: snapshot) }
        }
    }
}

private struct MenuRows: View {
    let menu: UIMenu

    var body: some View {
        ForEach(menu.children.indices, id: \.self) { index in
            let element = menu.children[index]
            if let action = element as? UIAction {
                Button(action.title) { action.perform() }
            } else if let group = element as? UIMenu {
                if group.options.contains(.displayInline) {
                    if index > 0 { Divider() }
                    if !group.title.isEmpty { Text(verbatim: group.title).font(.caption).padding(8) }
                    AnyView(MenuRows(menu: group))
                } else {
                    Menu(group.title) { AnyView(MenuRows(menu: group)) }
                }
            }
        }
    }
}
