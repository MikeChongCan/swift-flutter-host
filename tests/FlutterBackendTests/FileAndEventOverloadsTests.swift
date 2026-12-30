import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func inAppLinkUsesTheExistingWebActivityWithoutACallback() async throws {
        let url = URL(string: "https://example.com/guide")!
        let host = session(Link("Guide", destination: url).onOpenURL(prefersInApp: true))
        defer { host.tearDown() }
        var sent: (id: Int32, options: [String: [String]])?
        host.backend.system.startActivity = { id, data, size in
            guard data.count == size, let options = try? JSONDecoder().decode([String: [String]].self, from: data) else { return false }
            sent = (id, options)
            return true
        }
        let output = frame(host, 100)
        let button = try #require(output.buttons.first)
        host.handle(.primary, node: button, a: 0)
        let request = try #require(sent)
        #expect(request.options == ["action": ["web"], "url": [url.absoluteString], "scheme": [""], "host": [""], "path": [""]])
        let answer = Array("[]".utf8)
        activityResult(request.id, answer, Int32(answer.count))
        await withCheckedContinuation { waiting in DispatchQueue.main.async { waiting.resume() } }
        #expect(frame(host, 101).reports.isEmpty)
    }
}
