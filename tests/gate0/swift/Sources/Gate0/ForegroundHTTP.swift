#if os(Android) || os(Linux) || os(macOS)
import CHost
import Foundation
#if os(Android)
import Android
#elseif os(Linux)
import Glibc
#endif

#if os(Android) || os(Linux)
import HostNet
private typealias ForegroundHTTPSession = HostNet.URLSession
private typealias ForegroundHTTPDownloadDelegate = HostNet.URLSessionDownloadDelegate
#else
private typealias ForegroundHTTPSession = URLSession
private typealias ForegroundHTTPDownloadDelegate = URLSessionDownloadDelegate
#endif

final class ForegroundHTTPState<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func withValue<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.withLock { body(&value) }
    }
}

private struct ForegroundHTTPFailure: Error {
    let detail: String
    init(_ detail: String) { self.detail = detail }
}

func foregroundHTTPError(_ error: Error) -> String {
    if let failure = error as? ForegroundHTTPFailure { return failure.detail }
    let error = error as NSError
    if let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError, cause.domain == NSPOSIXErrorDomain {
        let step = cause.userInfo[NSDebugDescriptionErrorKey] as? String ?? "unknown"
        return "\(error.domain) \(error.code) step=\(step) errno=\(cause.code)"
    }
    return "\(error.domain) \(error.code)"
}

private struct ForegroundHTTPEvents: Sendable {
    struct TaskEvents: Sendable {
        var received: Int64 = 0
        var download: Result<(Data, URL), ForegroundHTTPFailure>?
        var redirect: Result<Void, ForegroundHTTPFailure>?
        var completion: Result<Void, Error>?
    }

    var tasks: [Int: TaskEvents] = [:]
    var invalidation: Result<Void, Error>?
    var released = false
}

private final class ForegroundHTTPDelegate: NSObject, ForegroundHTTPDownloadDelegate, Sendable {
    let events: ForegroundHTTPState<ForegroundHTTPEvents>
    let redirectSource: URL
    let redirectTarget: URL

    init(events: ForegroundHTTPState<ForegroundHTTPEvents>, redirectSource: URL, redirectTarget: URL) {
        self.events = events
        self.redirectSource = redirectSource
        self.redirectTarget = redirectTarget
    }

    func urlSession(_ session: ForegroundHTTPSession, downloadTask: URLSessionDownloadTask,
                    didWriteData count: Int64, totalBytesWritten written: Int64,
                    totalBytesExpectedToWrite expected: Int64) {
        events.withValue { $0.tasks[downloadTask.taskIdentifier, default: .init()].received = written }
    }

    func urlSession(_ session: ForegroundHTTPSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let body: Result<(Data, URL), ForegroundHTTPFailure>
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 {
            do {
                // The session lends this file for the duration of the callback.
                body = .success((try Data(contentsOf: location), location))
            } catch {
                body = .failure(ForegroundHTTPFailure("download file read returned \(foregroundHTTPError(error))"))
            }
        } else {
            body = .failure(ForegroundHTTPFailure("download returned HTTP \(status)"))
        }
        events.withValue { $0.tasks[downloadTask.taskIdentifier, default: .init()].download = body }
    }

    func urlSession(_ session: ForegroundHTTPSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let matches = response.statusCode == 302 && response.url == redirectSource && request.url == redirectTarget
        events.withValue {
            $0.tasks[task.taskIdentifier, default: .init()].redirect = matches
                ? .success(())
                : .failure(ForegroundHTTPFailure("unexpected redirect status or URL (HTTP \(response.statusCode))"))
        }
        task.cancel()
        // A valid approval arrives after cancellation. The target must see no request.
        completionHandler(matches ? request : nil)
    }

    func urlSession(_ session: ForegroundHTTPSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        events.withValue {
            $0.tasks[task.taskIdentifier, default: .init()].completion = error.map { .failure($0) } ?? .success(())
        }
    }

    func urlSession(_ session: ForegroundHTTPSession, didBecomeInvalidWithError error: Error?) {
        events.withValue { $0.invalidation = error.map { .failure($0) } ?? .success(()) }
    }

    deinit { events.withValue { $0.released = true } }
}

private enum ForegroundHTTPStage: Int32 {
    case download = 1, stream, redirect, lifetime, cancel, resume, files
}

private func waitForForegroundHTTPEvent<Value>(_ name: String, _ read: () -> Value?) async throws -> Value {
    let deadline = ContinuousClock.now + .seconds(6)
    while ContinuousClock.now < deadline {
        if let value = read() { return value }
        try await Task.sleep(for: .milliseconds(2))
    }
    throw ForegroundHTTPFailure("timed out waiting for \(name)")
}

private func checkForegroundHTTPRound(port: Int32, round: Int32) async -> Int32 {
    func url(_ operation: String) -> URL {
        URL(string: "http://127.0.0.1:\(port)/foreground-\(operation)?round=\(round)")!
    }

    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 5
    configuration.timeoutIntervalForResource = 5
    let events = ForegroundHTTPState(ForegroundHTTPEvents())
    let redirectURL = url("redirect")
    let session = ForegroundHTTPSession(configuration: configuration,
        delegate: ForegroundHTTPDelegate(events: events, redirectSource: redirectURL, redirectTarget: url("target")),
        delegateQueue: nil)
    var invalidating = false
    defer { if !invalidating { session.invalidateAndCancel() } }

    func completed(_ task: URLSessionTask) async throws -> Result<Void, Error> {
        try await waitForForegroundHTTPEvent("task completion") {
            events.withValue { $0.tasks[task.taskIdentifier]?.completion }
        }
    }

    func checkCancelled(_ completion: Result<Void, Error>) throws {
        guard case .failure(let error) = completion, (error as? URLError)?.code == .cancelled else {
            try completion.get()
            throw ForegroundHTTPFailure("task completed successfully after cancellation")
        }
    }

    func receivedFile(_ task: URLSessionDownloadTask, matching expected: Data) async throws -> URL {
        try await completed(task).get()
        guard let file = events.withValue({ $0.tasks[task.taskIdentifier]?.download }) else {
            throw ForegroundHTTPFailure("download completed without a file callback")
        }
        let (contents, location) = try file.get()
        guard contents == expected else {
            throw ForegroundHTTPFailure("download contents differed (\(contents.count) bytes)")
        }
        return location
    }

    // The server withholds the second half until the client has actually
    // cancelled or resumed. A fast loopback connection cannot win the race.
    let half = 16_384
    func startPartial(_ name: String) async throws -> URLSessionDownloadTask {
        let task = session.downloadTask(with: url(name))
        task.resume()
        let first = try await waitForForegroundHTTPEvent("download prefix") {
            events.withValue { events -> ForegroundHTTPEvents.TaskEvents? in
                guard let record = events.tasks[task.taskIdentifier],
                      record.received >= half || record.completion != nil else { return nil }
                return record
            }
        }
        try first.completion?.get()
        guard first.received == half, first.completion == nil, first.download == nil else {
            throw ForegroundHTTPFailure("expected an unfinished download with \(half) bytes, got \(first.received)")
        }
        return task
    }

    var stage = ForegroundHTTPStage.download
    do {
        let download = session.downloadTask(with: url("download"))
        download.resume()
        let location = try await receivedFile(download, matching: Data("gate0 download \(round)\n".utf8))

        stage = .stream
        let (bytes, response) = try await session.bytes(from: url("stream"))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ForegroundHTTPFailure("stream returned HTTP \(status)") }
        let expected = Data("gate0 stream \(round) first\ngate0 stream \(round) second\n".utf8)
        var actual = Data()
        for try await byte in bytes {
            guard actual.count < expected.count else { throw ForegroundHTTPFailure("stream had extra bytes") }
            actual.append(byte)
        }
        guard actual == expected else {
            throw ForegroundHTTPFailure("stream contents differed (\(actual.count) bytes)")
        }

        stage = .redirect
        let redirect = session.dataTask(with: redirectURL)
        redirect.resume()
        let redirectCompletion = try await completed(redirect)
        guard let decision = events.withValue({ $0.tasks[redirect.taskIdentifier]?.redirect }) else {
            throw ForegroundHTTPFailure("task completed without a redirect callback")
        }
        try decision.get()
        try checkCancelled(redirectCompletion)

        stage = .cancel
        let cancelled = try await startPartial("cancel")
        cancelled.cancel()
        try checkCancelled(try await completed(cancelled))
        foregroundHTTPRun.withValue { $0.released = round * 2 - 1 }
        guard events.withValue({ $0.tasks[cancelled.taskIdentifier]?.download == nil }) else {
            throw ForegroundHTTPFailure("cancelled download delivered a file")
        }

        stage = .resume
        let resumed = try await startPartial("resume")
        resumed.suspend()
        _ = try await waitForForegroundHTTPEvent("suspension") { resumed.state == .suspended ? true : nil }
        resumed.resume()
        foregroundHTTPRun.withValue { $0.released = round * 2 }
        let body = Data(repeating: UInt8(round), count: half) + Data(repeating: UInt8(round + 100), count: half)
        let resumedLocation = try await receivedFile(resumed, matching: body)

        stage = .lifetime
        invalidating = true
        session.finishTasksAndInvalidate()
        let invalidation = try await waitForForegroundHTTPEvent("session invalidation") {
            events.withValue { $0.invalidation }
        }
        try invalidation.get()
        _ = try await waitForForegroundHTTPEvent("delegate release") {
            events.withValue { $0.released ? true : nil }
        }
        // The callback copied the bytes and left the temporary file to the
        // session. Some implementations clean it up just after invalidation.
        _ = try await waitForForegroundHTTPEvent("temporary file removal") {
            [location, resumedLocation].allSatisfy { !FileManager.default.fileExists(atPath: $0.path) } ? true : nil
        }
        withExtendedLifetime(session) {}
        return 0
    } catch {
        sf_log("GATE foreground-http info round \(round) \(stage) \(foregroundHTTPError(error))")
        return -(round * 10 + stage.rawValue)
    }
}

private struct ForegroundHTTPRun: Sendable {
    var running = false
    var result: Int32 = 0
    var released: Int32 = 0
    var filesLeft: Int32 = -1
}

private let foregroundHTTPRun = ForegroundHTTPState(ForegroundHTTPRun())

// Count the top-level files too. A partial lives in HostNet's private
// subdirectory but a successfully delivered temporary file lives outside it.
struct ForegroundHTTPFiles {
    let total: Int
    let deliveries: Set<String>
    let partials: Set<String>

    init() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory
        let files = try manager.contentsOfDirectory(atPath: root.path).filter { name in
            var directory: ObjCBool = false
            return manager.fileExists(atPath: root.appendingPathComponent(name).path, isDirectory: &directory)
                && !directory.boolValue
        }
        total = files.count
        deliveries = Set(files.filter { $0.hasSuffix(".tmp") && UUID(uuidString: String($0.dropLast(4))) != nil })
        let folder = root.appendingPathComponent("swift-host-downloads-\(getuid())", isDirectory: true)
        partials = manager.fileExists(atPath: folder.path)
            ? Set(try manager.contentsOfDirectory(atPath: folder.path).filter {
                $0.hasPrefix("download-") && $0.hasSuffix(".partial")
            }) : []
    }
}

/// A positive port starts the run. Zero polls for 1 (pass), 0 (pending),
/// or a negative code for the failed round and stage. The server reads -1
/// for the last released response half and -2 for leftover download files.
@_cdecl("gate0_foreground_http")
public func gate0ForegroundHTTP(_ port: Int32) -> Int32 {
    switch port {
    case 0: return foregroundHTTPRun.withValue { $0.result }
    case -1: return foregroundHTTPRun.withValue { $0.released }
    case -2: return foregroundHTTPRun.withValue { $0.filesLeft }
    default: break
    }
    guard (1...65_535).contains(port) else { return -1 }
    let started = foregroundHTTPRun.withValue {
        guard !$0.running else { return false }
        $0 = ForegroundHTTPRun(running: true)
        return true
    }
    guard started else { return -2 }
    Task.detached {
        var result: Int32 = 1
        var filesLeft: Int32 = -1
        do {
            let before = try ForegroundHTTPFiles()
            for round in Int32(1)...100 {
                let code = await checkForegroundHTTPRound(port: port, round: round)
                if code != 0 { result = code; break }
            }
            let after = try ForegroundHTTPFiles()
            let partials = after.partials.subtracting(before.partials).count
            let deliveries = after.deliveries.subtracting(before.deliveries).count
            filesLeft = Int32(clamping: partials + deliveries)
            sf_log("GATE foreground-http info tempBefore=\(before.total) tempAfter=\(after.total) partials=\(partials) deliveries=\(deliveries) filesLeft=\(filesLeft)")
            if filesLeft != 0 && result == 1 { result = -(1000 + ForegroundHTTPStage.files.rawValue) }
        } catch {
            sf_log("GATE foreground-http info cannot count temporary files \(foregroundHTTPError(error))")
            if result == 1 { result = -(10 + ForegroundHTTPStage.files.rawValue) }
        }
        foregroundHTTPRun.withValue {
            $0.filesLeft = filesLeft
            $0.result = result
            $0.running = false
        }
    }
    return 0
}
#endif
