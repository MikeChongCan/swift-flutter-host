#if canImport(FoundationNetworking) && !os(Windows)
import Foundation
import FoundationNetworking

extension URLSession {
    func foregroundRequest<Body: Sendable>(
        _ delegate: URLSessionTaskDelegate?,
        make: (@escaping @Sendable (Body?, URLResponse?, Error?) -> Void) -> URLSessionTask
    ) async throws -> (Body, URLResponse) {
        let result = Later<(Body, URLResponse)>()
        let task = make { data, response, error in
            if let error { result.set(.failure(error)) }
            else if let data, let response { result.set(.success((data, response))) }
            else { result.set(.failure(URLError(.badServerResponse))) }
        }
        if let delegate { forwarder.register(task, policy: delegate) }
        defer { if delegate != nil { forwarder.remove(task) } }
        return try await result.get(from: task)
    }
}

func foregroundUploadFileSize(_ file: URL) throws -> Int64 {
    guard file.isFileURL, let attributes = try? FileManager.default.attributesOfItem(atPath: file.path) else {
        throw URLError(.fileDoesNotExist)
    }
    guard attributes[.type] as? FileAttributeType == .typeRegular, let size = attributes[.size] as? NSNumber else {
        throw URLError(.cannotOpenFile)
    }
    return size.int64Value
}

func fileUploadRequest(_ source: URLRequest) -> URLRequest {
    var request = source
    if request.value(forHTTPHeaderField: "Content-Type") == nil {
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    }
    return request
}
#endif
