import Foundation
import SwiftUIUIKit
import _SwiftUICore

public typealias ASPresentationAnchor = UIWindow

@MainActor public protocol ASWebAuthenticationPresentationContextProviding: AnyObject {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor
}

public struct ASWebAuthenticationSessionError: Error, CustomNSError, Sendable {
    public enum Code: Int, Sendable { case canceledLogin = 1, presentationContextNotProvided, presentationContextInvalid }
    public static let canceledLogin = Code.canceledLogin
    public let code: Code
    public static var errorDomain: String { "com.apple.AuthenticationServices.WebAuthenticationSession" }
    public var errorCode: Int { code.rawValue }
}

@MainActor public final class ASWebAuthenticationSession: NSObject {
    public typealias CompletionHandler = (URL?, (any Error)?) -> Void

    public struct Callback: Sendable {
        let scheme: String
        let host: String?
        let path: String?
        public static func customScheme(_ scheme: String) -> Self {
            Self(scheme: scheme.lowercased(), host: nil, path: nil)
        }
        public static func https(host: String, path: String) -> Self {
            Self(scheme: "https", host: host.lowercased(), path: path)
        }
        func matches(_ url: URL) -> Bool {
            guard url.scheme?.lowercased() == scheme else { return false }
            guard let host else { return scheme != "http" && scheme != "https" }
            return url.host?.lowercased() == host && url.path(percentEncoded: true) == path &&
                url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
        }
    }

    private static var active: ASWebAuthenticationSession?
    private let url: URL
    private let callback: Callback?
    private let completion: CompletionHandler
    private weak var backend: (any RenderBackend)?
    private var started = false
    public weak var presentationContextProvider: (any ASWebAuthenticationPresentationContextProviding)?
    public var prefersEphemeralWebBrowserSession = false

    public convenience init(url: URL, callbackURLScheme: String?, completionHandler: @escaping CompletionHandler) {
        self.init(url: url, callback: callbackURLScheme.map(Callback.customScheme), completionHandler: completionHandler)
    }

    public init(url: URL, callback: Callback?, completionHandler: @escaping CompletionHandler) {
        self.url = url
        self.callback = callback
        completion = completionHandler
        super.init()
    }

    public var canStart: Bool {
        guard !started, Self.active == nil, ["https", "http"].contains(url.scheme?.lowercased()),
              url.host?.isEmpty == false else { return false }
        guard let callback else { return true }
        if let host = callback.host { return !host.isEmpty && callback.path?.hasPrefix("/") == true }
        return !["http", "https", "file", "content", "intent", "javascript", "data"].contains(callback.scheme) &&
            URL(string: callback.scheme + "://test")?.scheme == callback.scheme
    }

    @discardableResult public func start() -> Bool {
        guard canStart, let backend = ViewGraph._live.last?._backend else {
            UnsupportedNotes.shared.add("ASWebAuthenticationSession: invalid URL, busy session or missing window")
            return false
        }
        if prefersEphemeralWebBrowserSession { UnsupportedNotes.shared.add("ASWebAuthenticationSession: browser may keep cookies") }
        if presentationContextProvider != nil { UnsupportedNotes.shared.add("ASWebAuthenticationSession: system chooses the window") }
        let options = ["url": [url.absoluteString], "scheme": [callback?.scheme ?? ""],
                       "host": [callback?.host ?? ""], "path": [callback?.path ?? ""]]
        self.backend = backend
        Self.active = self
        started = true
        guard backend.systemActivity("web", options: options, completion: { [self] values in
            guard Self.active === self else { return }
            Self.active = nil
            if values?.isEmpty == true { completion(nil, ASWebAuthenticationSessionError(code: .canceledLogin)) }
            else if let link = values?.first.flatMap({ URL(string: $0) }), callback?.matches(link) == true { completion(link, nil) }
            else { completion(nil, ASWebAuthenticationSessionError(code: .presentationContextInvalid)) }
        }) else {
            Self.active = nil
            started = false
            UnsupportedNotes.shared.add("ASWebAuthenticationSession: no browser or host busy")
            return false
        }
        return true
    }

    public func cancel() {
        guard Self.active === self else { return }
        if backend?.systemActivity("cancelWeb", options: [:], completion: { _ in }) != true {
            Self.active = nil
            completion(nil, ASWebAuthenticationSessionError(code: .canceledLogin))
        }
    }
}
