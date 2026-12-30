#if canImport(FoundationNetworking) && !os(Windows)
import Foundation
import FoundationNetworking

extension URLSession {
    func foregroundUpload(
        _ request: URLRequest, delegate: URLSessionTaskDelegate?,
        make: (URLSession, URLRequest, @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionUploadTask
    ) async throws -> (Data, URLResponse) {
        let session = delegate.map {
            URLSession(configuration: configuration, delegate: $0, delegateQueue: delegateQueue,
                       stream: nil, reportsInvalidation: false)
        } ?? self
        defer { if session !== self { session.finishTasksAndInvalidate() } }
        let result = Later<(Data, URLResponse)>()
        let task = make(session, initial(request)) { data, response, error in
            if let error { result.set(.failure(error)) }
            else if let data, let response { result.set(.success((data, response))) }
            else { result.set(.failure(URLError(.badServerResponse))) }
        }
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
