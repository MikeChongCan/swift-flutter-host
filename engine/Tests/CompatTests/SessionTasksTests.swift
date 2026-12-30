#if canImport(FoundationNetworking) && !os(Windows)
import Foundation
import FoundationNetworking
import SwiftUIPortability
import Testing

/// Keep a transfer open until its owner cancels it, without opening a network socket.
private final class HeldRequest: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}

struct SessionTasksTests {
    @Test func activeTransfersBelongToTheirSession() async throws {
        let url = try #require(URL(string: "fixture://transfer/file"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldRequest.self]
        let first = URLSession(configuration: configuration)
        let second = URLSession(configuration: configuration)
        defer {
            first.invalidateAndCancel()
            second.invalidateAndCancel()
        }
        let empty = await first.allTasks
        #expect(empty.isEmpty)
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        let upload = first.uploadTask(with: request, from: Data([1, 2, 3]))
        let download = first.downloadTask(with: url)
        let other = second.dataTask(with: url)
        // FoundationNetworking omits tasks which have not started from its callback API.
        let suspended = await withCheckedContinuation { continuation in
            first.getAllTasks { continuation.resume(returning: $0) }
        }
        #expect(suspended.isEmpty)
        upload.resume()
        download.resume()
        other.resume()
        let snapshot = await first.allTasks
        #expect(snapshot.count == 2)
        #expect(snapshot.contains { $0 === upload })
        #expect(snapshot.contains { $0 === download })
        #expect(!snapshot.contains { $0 === other })

        // A caller may keep its own upload and cancel an unclaimed download.
        for task in snapshot where task !== upload { task.cancel() }
        // FoundationNetworking completes cancellation on the session queue.
        let deadline = ContinuousClock.now + .seconds(2)
        while download.state == .running && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect([.canceling, .completed].contains(download.state))
        #expect(upload.state == .running)
        #expect(other.state == .running)
    }
}
#endif
