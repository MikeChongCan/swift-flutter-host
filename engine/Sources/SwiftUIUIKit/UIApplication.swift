import Foundation
import _SwiftUICore

@MainActor
public final class UIApplication: NSObject {
    public static let shared = UIApplication()

    public struct OpenExternalURLOptionsKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
    }

    /// The address of the app's own page in the system's settings, for `open`.
    public nonisolated static let openSettingsURLString = "app-settings:"

    /// `completion`: false if there is no window yet, else true, also if the system knows no app for the link.
    public func open(_ url: URL, options: [OpenExternalURLOptionsKey: Any] = [:], completionHandler completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        let hasWindow = !ViewGraph._live.isEmpty
        if hasWindow, url.absoluteString == Self.openSettingsURLString {
            // No backend knows this address.
            note("UIApplication.openSettingsURLString")
            completion?(false)
            return
        }
        withBackend("UIApplication.open") { $0.openURL(url) }
        completion?(hasWindow)
    }
}
