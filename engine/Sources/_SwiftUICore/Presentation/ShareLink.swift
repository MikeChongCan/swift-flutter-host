import Foundation
#if canImport(CoreTransferable)
import CoreTransferable
#endif

/// Environment hook to the backend's share sheet.
public struct ShareAction: @unchecked Sendable {
    let share: @MainActor ([Any]) -> Void
}

private struct ShareActionKey: EnvironmentKey {
    static let defaultValue = ShareAction { _ in }
}

extension EnvironmentValues {
    public var _share: ShareAction {
        get { self[ShareActionKey.self] }
        set { self[ShareActionKey.self] = newValue }
    }
}

/// Title and images for the share sheet's preview (the AppKit picker shows the items themselves).
public struct SharePreview<Image, Icon> {
    public let title: String
    let image: Image?
    let icon: Icon?
    var hasArtwork: Bool { image != nil || icon != nil }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: Image, icon: Icon) {
        self.title = String(title)
        self.image = image
        self.icon = icon
    }
}

extension SharePreview where Image == Never, Icon == Never {
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S) {
        self.title = String(title)
        image = nil
        icon = nil
    }
}

extension SharePreview where Icon == Never {
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: Image) {
        self.title = String(title)
        self.image = image
        icon = nil
    }
}

extension SharePreview where Image == Never {
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, icon: Icon) {
        self.title = String(title)
        image = nil
        self.icon = icon
    }
}

/// URLs and strings are shared as-is; other `Transferable` values through an item provider.
func _shareItem(_ item: Any) -> Any {
    if let image = item as? Image, case .platform(let platform) = image.source { return platform.object }
    switch item {
    case is URL, is String, is NSAttributedString: return item
    default:
        #if canImport(CoreTransferable) && canImport(ObjectiveC)
        if let transferable = item as? any Transferable {
            let provider = NSItemProvider()
            func register<T: Transferable>(_ value: T) { provider.register(value) }
            register(transferable)
            return provider
        }
        #endif
        return item
    }
}

/// A button that presents the platform share sheet for its items. Items are shared as their
/// platform representation: URLs, strings and attributed strings are passed through.
public struct ShareLink<Label: View>: View {
    let items: [Any]
    let label: Label
    let subject: String?, message: String?
    @Environment(\._share) private var share

    public var body: some View {
        let items = self.items
        let share = self.share
        Button {
            var values = items.map(_shareItem)
            if let message { values.insert(message, at: 0) }
            if let subject { values.append(_ShareSubject(text: subject)) }
            share.share(values)
        } label: { label }
    }
}

extension ShareLink {
    public init<Data: RandomAccessCollection>(items: Data, subject: Text? = nil, message: Text? = nil, @ViewBuilder label: () -> Label) {
        self.items = items.map { $0 as Any }
        self.subject = subject?.plainString
        self.message = message?.plainString
        self.label = label()
    }

    public init<Item>(item: Item, subject: Text? = nil, message: Text? = nil, @ViewBuilder label: () -> Label) {
        self.items = [item]
        self.subject = subject?.plainString
        self.message = message?.plainString
        self.label = label()
    }

    public init<Item, I, C>(item: Item, subject: Text? = nil, message: Text? = nil, preview: SharePreview<I, C>, @ViewBuilder label: () -> Label) {
        UnsupportedNotes.shared.add("ShareLink preview")
        self.items = [item]
        self.subject = subject?.plainString
        self.message = message?.plainString
        self.label = label()
    }

    public init<Data: RandomAccessCollection, I, C>(items: Data, subject: Text? = nil, message: Text? = nil, preview: (Data.Element) -> SharePreview<I, C>, @ViewBuilder label: () -> Label) {
        UnsupportedNotes.shared.add("ShareLink preview")
        self.items = items.map { $0 as Any }
        self.subject = subject?.plainString
        self.message = message?.plainString
        self.label = label()
    }
}

extension ShareLink where Label == _SwiftUICore.Label<Text, Image> {
    public init<Item, I, C>(item: Item, subject: Text? = nil, message: Text? = nil, preview: SharePreview<I, C>) {
        self.init(item: item, subject: subject, message: message, preview: preview) { _SwiftUICore.Label("Share", systemImage: "square.and.arrow.up") }
    }

    @_disfavoredOverload public init<S: StringProtocol, Item, I, C>(_ title: S, item: Item, subject: Text? = nil, message: Text? = nil, preview: SharePreview<I, C>) {
        self.init(item: item, subject: subject, message: message, preview: preview) { _SwiftUICore.Label(title, systemImage: "square.and.arrow.up") }
    }

    public init<Item, I, C>(_ title: LocalizedStringKey, item: Item, subject: Text? = nil, message: Text? = nil, preview: SharePreview<I, C>) {
        self.init(item: item, subject: subject, message: message, preview: preview) { _SwiftUICore.Label(title, systemImage: "square.and.arrow.up") }
    }

    public init<Data: RandomAccessCollection, I, C>(items: Data, subject: Text? = nil, message: Text? = nil, preview: (Data.Element) -> SharePreview<I, C>) {
        self.init(items: items, subject: subject, message: message, preview: preview) { _SwiftUICore.Label("Share", systemImage: "square.and.arrow.up") }
    }

    public init<Data: RandomAccessCollection>(items: Data, subject: Text? = nil, message: Text? = nil) {
        self.init(items: items, subject: subject, message: message) { _SwiftUICore.Label("Share", systemImage: "square.and.arrow.up") }
    }

    public init<Item>(item: Item, subject: Text? = nil, message: Text? = nil) {
        self.init(item: item, subject: subject, message: message) { _SwiftUICore.Label("Share", systemImage: "square.and.arrow.up") }
    }

    @_disfavoredOverload public init<S: StringProtocol, Item>(_ title: S, item: Item, subject: Text? = nil, message: Text? = nil) {
        self.init(item: item, subject: subject, message: message) { _SwiftUICore.Label(title, systemImage: "square.and.arrow.up") }
    }

    public init<Item>(_ titleKey: LocalizedStringKey, item: Item, subject: Text? = nil, message: Text? = nil) {
        self.init(item: item, subject: subject, message: message) { _SwiftUICore.Label(titleKey, systemImage: "square.and.arrow.up") }
    }
}

struct _ShareSubject { let text: String }
public protocol _ShareImage { var _shareImage: _EncodedImage? { get } }

extension RenderBackend {
    @MainActor public func _presentShare(_ items: [Any], subject: String? = nil, completion: @escaping @MainActor ([String]?) -> Void) {
        var options: [String: [String]] = [:]
        if let subject { options["subject"] = [subject] }
        for item in items {
            switch item {
            case let subject as _ShareSubject: options["subject"] = [subject.text]
            case let url as URL where url.isFileURL: options["files", default: []].append(url.path)
            case let url as URL: options["text", default: []].append(url.absoluteString)
            case let text as String: options["text", default: []].append(text)
            case let text as NSAttributedString: options["text", default: []].append(text.string)
            case let text as AttributedString: options["text", default: []].append(String(text.characters))
            default:
                guard let image = (item as? _EncodedImage) ?? (item as? any _ShareImage)?._shareImage else {
                    UnsupportedNotes.shared.add("share item")
                    return completion(nil)
                }
                options["images", default: []].append(image.data.base64EncodedString())
            }
        }
        if !systemActivity("share", options: options, completion: completion) {
            UnsupportedNotes.shared.add("share")
            completion(nil)
        }
    }
}
