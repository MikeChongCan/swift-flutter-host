#if os(Windows)
import CHostNet

extension URLError {
    init(_ code: Code, for url: URL?, _ reason: String) {
        var info: [String: Any] = [NSLocalizedDescriptionKey: reason]
        if let url {
            info[NSURLErrorFailingURLErrorKey] = url
            info[NSURLErrorFailingURLStringErrorKey] = url.absoluteString
        }
        self.init(_nsError: NSError(domain: NSURLErrorDomain, code: code.rawValue, userInfo: info))
    }

    static func noAnswer(for url: URL?) -> URLError { URLError(.badServerResponse, for: url, "the request has ended without an answer") }

    static func from(_ result: sf_http_result, _ reason: String, for url: URL?) -> URLError? {
        let code: Code
        switch result {
        case SF_HTTP_OK: return nil
        case SF_HTTP_CANCELLED: code = .cancelled
        case SF_HTTP_TIMED_OUT: code = .timedOut
        case SF_HTTP_BAD_URL: code = .badURL
        case SF_HTTP_HOST_NOT_FOUND: code = .cannotFindHost
        case SF_HTTP_CANNOT_CONNECT: code = .cannotConnectToHost
        case SF_HTTP_NO_NETWORK: code = .notConnectedToInternet
        case SF_HTTP_CONNECTION_LOST: code = .networkConnectionLost
        case SF_HTTP_TLS_FAILED: code = .secureConnectionFailed
        case SF_HTTP_CERTIFICATE_UNTRUSTED: code = .serverCertificateUntrusted
        case SF_HTTP_BAD_RESPONSE: code = .badServerResponse
        case SF_HTTP_CANNOT_DECODE: code = .cannotDecodeRawData
        case SF_HTTP_FILE_MISSING: code = .fileDoesNotExist
        case SF_HTTP_FILE_UNREADABLE: code = .noPermissionsToReadFile
        default: code = .unknown
        }
        return URLError(code, for: url, reason)
    }
}
#endif
