import Foundation
import Testing
@testable import SwiftUIAuthenticationServices

@MainActor struct WebSessionTests {
    @Test func browserOnly() {
        for address in ["file:///tmp/x", "javascript:alert(1)", "data:text/plain,test", "myapp://login", "http:/nohost"] {
            let session = ASWebAuthenticationSession(url: URL(string: address)!, callbackURLScheme: "demo") { _, _ in }
            #expect(!session.canStart)
        }
    }

    @Test func onlyRegisteredCallbacks() {
        let https = ASWebAuthenticationSession.Callback.https(host: "example.org", path: "/return")
        #expect(https.matches(URL(string: "https://EXAMPLE.org/return?q=1#part")!))
        for address in ["http://example.org/return", "https://example.org.evil/return", "https://example.org/return/",
                        "https://example.org:8443/return", "https://example.org/%72eturn", "https://user@example.org/return"] {
            #expect(!https.matches(URL(string: address)!))
        }
        let custom = ASWebAuthenticationSession.Callback.customScheme("demo")
        #expect(custom.matches(URL(string: "demo://return")!))
        #expect(!custom.matches(URL(string: "other://return")!))
    }
}
