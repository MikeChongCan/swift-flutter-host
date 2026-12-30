#if canImport(FoundationNetworking) && !os(Windows)
import FoundationNetworking

extension URLSession {
    /// Snapshot the live tasks returned by FoundationNetworking's callback API.
    @available(*, deprecated, message: "FoundationNetworking omits suspended tasks. Retain them separately for cancellation.")
    public var allTasks: [URLSessionTask] {
        get async {
            await withCheckedContinuation { continuation in
                getAllTasks { continuation.resume(returning: $0) }
            }
        }
    }
}
#endif
