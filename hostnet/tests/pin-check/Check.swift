import Foundation
import PinnedHTTPS

private final class Policy: NSObject, URLSessionTaskDelegate, Sendable {
    let expected: Data
    init(_ expected: Data) { self.expected = expected }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              SecCertificateCopyData(leaf) == expected else { return (.cancelAuthenticationChallenge, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        print("veto")
        return nil
    }
}

@main struct Check {
    static func main() async throws {
        let args = CommandLine.arguments
        let der = try Data(contentsOf: URL(fileURLWithPath: args[2]))
        let session = URLSession(configuration: .ephemeral, delegate: Policy(der), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: URL(string: args[1])!, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.httpBody = Data("sample".utf8)
        request.setValue("test-only", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            precondition(response.statusCode == 302 || data == request.httpBody)
            print(response.statusCode)
        } catch let error as URLError {
            print(error.code == .badURL ? "invalid" : error.code == .serverCertificateUntrusted ? "rejected" : "other")
        }
    }
}
