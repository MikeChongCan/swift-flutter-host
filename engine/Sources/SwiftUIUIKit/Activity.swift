import Foundation
import _SwiftUICore

@MainActor protocol SystemController: AnyObject {
    func show(using backend: any RenderBackend)
}

open class UIActivity: NSObject {
    public struct ActivityType: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ value: String) { rawValue = value }
        public static let mail = Self("com.apple.UIKit.activity.Mail")
        public static let message = Self("com.apple.UIKit.activity.Message")
        public static let copyToPasteboard = Self("com.apple.UIKit.activity.CopyToPasteboard")
        public static let airDrop = Self("com.apple.UIKit.activity.AirDrop")
        public static let print = Self("com.apple.UIKit.activity.Print")
        public static let saveToCameraRoll = Self("com.apple.UIKit.activity.SaveToCameraRoll")
        public static let assignToContact = Self("com.apple.UIKit.activity.AssignToContact")
        public static let addToReadingList = Self("com.apple.UIKit.activity.AddToReadingList")
    }
}

open class UIActivityViewController: UIViewController, SystemController {
    public typealias CompletionWithItemsHandler = (UIActivity.ActivityType?, Bool, [Any]?, (any Error)?) -> Void
    open var completionWithItemsHandler: CompletionWithItemsHandler?
    open var excludedActivityTypes: [UIActivity.ActivityType]?
    private let items: [Any]
    private var showing = false
    private var subject: String?

    #if !canImport(ObjectiveC)
    open func setValue(_ value: Any?, forKey key: String) {
        if key == "subject", value == nil || value is String { subject = value as? String }
        else { note("UIActivityViewController.setValue") }
    }
    #endif

    public init(activityItems: [Any], applicationActivities: [UIActivity]?) {
        items = activityItems
        super.init(nibName: nil, bundle: nil)
        if applicationActivities?.isEmpty == false { note("UIActivityViewController applicationActivities") }
    }

    @available(*, unavailable, message: "Use the programmatic initializer")
    public required init?(coder: NSCoder) { return nil }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let backend = view.window?.graph?._backend { show(using: backend) }
    }

    func show(using backend: any RenderBackend) {
        guard !showing else { return }
        showing = true
        if excludedActivityTypes?.isEmpty == false { note("UIActivityViewController excludedActivityTypes") }
        backend._presentShare(items, subject: subject) { [self] result in
            showing = false
            let target = result?.first.map { UIActivity.ActivityType($0) }
            completionWithItemsHandler?(target, target != nil, nil, result == nil ? CocoaError(.featureUnsupported) : nil)
            closeSheet?()
        }
    }
}
