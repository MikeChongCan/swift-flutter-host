#if os(Windows)
import FoundationNetworking

/// What Foundation's configuration has and this module uses. What it cannot do is left out, so code that needs it does not compile.
open class URLSessionConfiguration: NSObject, NSCopying, @unchecked Sendable {
    open var identifier: String? { nil }
    open var requestCachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy
    /// The longest time in which nothing moves.
    open var timeoutIntervalForRequest: TimeInterval = 60
    /// The longest time for the whole request.
    open var timeoutIntervalForResource: TimeInterval = 604_800
    open var networkServiceType: URLRequest.NetworkServiceType = .default
    open var allowsCellularAccess = true
    open var isDiscretionary = false
    open var waitsForConnectivity = false
    open var httpShouldUsePipelining = false
    open var httpShouldSetCookies = true
    open var httpCookieAcceptPolicy: HTTPCookie.AcceptPolicy = .onlyFromMainDocumentDomain
    open var httpAdditionalHeaders: [AnyHashable: Any]?
    /// For HTTP/1. HTTP/2 uses one connection for all.
    open var httpMaximumConnectionsPerHost = 6
    open var httpCookieStorage: HTTPCookieStorage? = .shared
    open var protocolClasses: [AnyClass]?

    /// Nothing is cached: each request goes to the server.
    open var urlCache: URLCache?
    open var urlCredentialStorage: URLCredentialStorage?

    public override init() {}

    open class var `default`: URLSessionConfiguration { URLSessionConfiguration() }

    open class var ephemeral: URLSessionConfiguration {
        let configuration = URLSessionConfiguration()
        // Only Foundation can make a cookie storage that lives in memory.
        configuration.httpCookieStorage = FoundationNetworking.URLSessionConfiguration.ephemeral.httpCookieStorage
        return configuration
    }

    open override func copy() -> Any { copy(with: nil) }

    open func copy(with zone: NSZone?) -> Any {
        let copy = URLSessionConfiguration()
        copy.requestCachePolicy = requestCachePolicy
        copy.timeoutIntervalForRequest = timeoutIntervalForRequest
        copy.timeoutIntervalForResource = timeoutIntervalForResource
        copy.networkServiceType = networkServiceType
        copy.allowsCellularAccess = allowsCellularAccess
        copy.isDiscretionary = isDiscretionary
        copy.waitsForConnectivity = waitsForConnectivity
        copy.httpShouldUsePipelining = httpShouldUsePipelining
        copy.httpShouldSetCookies = httpShouldSetCookies
        copy.httpCookieAcceptPolicy = httpCookieAcceptPolicy
        copy.httpAdditionalHeaders = httpAdditionalHeaders
        copy.httpMaximumConnectionsPerHost = httpMaximumConnectionsPerHost
        copy.httpCookieStorage = httpCookieStorage
        copy.protocolClasses = protocolClasses
        copy.urlCache = urlCache
        copy.urlCredentialStorage = urlCredentialStorage
        return copy
    }
}
#elseif canImport(FoundationNetworking)
import FoundationNetworking

extension FoundationNetworking.URLSessionConfiguration {
    /// Foreground requests cannot wait: without a network a request fails at once. Setting true is written to the log, once.
    public var waitsForConnectivity: Bool {
        get { identifier != nil }
        set { if newValue && identifier == nil { _ = Self.sayThatNothingWaits } }
    }

    private static let sayThatNothingWaits: Void = NSLog("not supported here: URLSessionConfiguration.waitsForConnectivity = true")
}
#endif

#if os(Android)
/// Android adds a durable WorkManager configuration to Foundation's foreground settings.
public final class URLSessionConfiguration: FoundationNetworking.URLSessionConfiguration, @unchecked Sendable {
    private init(copying source: FoundationNetworking.URLSessionConfiguration, identifier: String? = nil) {
        super.init()
        self.identifier = identifier
        requestCachePolicy = source.requestCachePolicy
        timeoutIntervalForRequest = source.timeoutIntervalForRequest
        timeoutIntervalForResource = source.timeoutIntervalForResource
        networkServiceType = source.networkServiceType
        allowsCellularAccess = source.allowsCellularAccess
        isDiscretionary = source.isDiscretionary
        httpShouldUsePipelining = source.httpShouldUsePipelining
        httpShouldSetCookies = source.httpShouldSetCookies
        httpCookieAcceptPolicy = source.httpCookieAcceptPolicy
        httpAdditionalHeaders = source.httpAdditionalHeaders
        httpMaximumConnectionsPerHost = source.httpMaximumConnectionsPerHost
        httpCookieStorage = source.httpCookieStorage
        protocolClasses = source.protocolClasses
        urlCache = source.urlCache
        urlCredentialStorage = source.urlCredentialStorage
        connectionProxyDictionary = source.connectionProxyDictionary
    }

    public override class var `default`: URLSessionConfiguration { URLSessionConfiguration(copying: .default) }
    public override class var ephemeral: URLSessionConfiguration { URLSessionConfiguration(copying: .ephemeral) }
    public class func background(withIdentifier identifier: String) -> URLSessionConfiguration {
        URLSessionConfiguration(copying: .default, identifier: identifier)
    }

    public override func copy() -> Any { copy(with: nil) }
    public override func copy(with zone: NSZone? = nil) -> Any {
        URLSessionConfiguration(copying: self, identifier: identifier)
    }
}
#endif
