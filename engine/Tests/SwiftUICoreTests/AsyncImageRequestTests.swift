import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct AsyncImageRequestTests {
    private final class ImageProtocol: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { request.url?.scheme == "example" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let data = Data((request.value(forHTTPHeaderField: "X-Variant") ?? "").utf8)
            let response = URLResponse(url: request.url!, mimeType: nil, expectedContentLength: data.count, textEncodingName: nil)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    @Test func requestsDeliverHeadersAndScaleToTheConfiguredSessionAndDecoder() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ImageProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: URL(string: "example://image/asset")!)
        request.setValue("day", forHTTPHeaderField: "X-Variant")
        let original = _AsyncImageKey(request: request, scale: 2, session: ObjectIdentifier(session))
        request.setValue("night", forHTTPHeaderField: "X-Variant")
        #expect(original != _AsyncImageKey(request: request, scale: 2, session: ObjectIdentifier(session)))
        #expect(AsyncImage(request: request, scale: 2).request?.value(forHTTPHeaderField: "X-Variant") == "night")
        let host = TestHost(AsyncImage(request: request, scale: 2) { _ in Text("Ready") } placeholder: { Text("Pending") }
            .asyncImageURLSession(session)
            .environment(\._imageDecoder, ImageDecoder { data, scale in
                data == Data("night".utf8) && scale == 2 ? Image(systemName: "moon") : nil
            }))
        #expect(host.texts == ["Pending"])
        for _ in 0..<100 where host.texts != ["Ready"] {
            try await Task.sleep(for: .milliseconds(10))
            host.flush()
        }
        #expect(host.texts == ["Ready"])
        let empty = TestHost(AsyncImage(request: nil) { phase in Text(phase.image == nil ? "Empty" : "Unexpected") })
        #expect(empty.texts == ["Empty"])
    }
}
