import Foundation

/// The links that open the app: `fieldnotes://entry/<id>` and `fieldnotes://new?title=…&activity=…`.
public enum DeepLink: Equatable, Sendable {
    case entry(UUID)
    case new(title: String, activity: Activity?)

    public static let scheme = "fieldnotes"
    private static let longestTitle = 200

    /// Nil for everything else. Links come from outside the app, so nothing is guessed.
    public init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme?.lowercased() == Self.scheme else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        switch parts.host?.lowercased() {
        case "entry":
            guard path.count == 1, let id = UUID(uuidString: path[0]) else { return nil }
            self = .entry(id)
        case "new":
            guard path.isEmpty else { return nil }
            func value(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
            let activity = value("activity")
            // A misspelled activity is an error, not a hike.
            if let activity, Activity(rawValue: activity) == nil { return nil }
            self = .new(title: String((value("title") ?? "").prefix(Self.longestTitle)), activity: activity.flatMap(Activity.init))
        default:
            return nil
        }
    }

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        switch self {
        case .entry(let id):
            parts.host = "entry"
            parts.path = "/\(id.uuidString)"
        case .new(let title, let activity):
            parts.host = "new"
            var items: [URLQueryItem] = []
            if !title.isEmpty { items.append(URLQueryItem(name: "title", value: title)) }
            if let activity { items.append(URLQueryItem(name: "activity", value: activity.rawValue)) }
            if !items.isEmpty { parts.queryItems = items }
        }
        // A scheme, a host and an escaped path always form a URL.
        return parts.url!
    }
}
