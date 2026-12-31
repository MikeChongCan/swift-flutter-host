#if canImport(FoundationNetworking) && !os(Windows)
import Foundation
import FoundationNetworking
import CHostNet
#if os(Android)
import Android
#else
import Glibc
#endif

/// On a fast link FoundationNetworking can queue the entire body before
/// its delegate has written it. Slow the producer on our own serial queue.
/// Never wait on the main thread or the receiver. A callback may need the
/// transport itself, so a full queue must also let it through after a timeout.
final class SessionQueue: OperationQueue, @unchecked Sendable {
    private let slots = DispatchSemaphore(value: 64)
    private weak var receiver: Forwarder?
    private let target: OperationQueue?
    private let lock = NSLock()
    private var waiting: [@Sendable () -> Void] = []
    private var started = false

    init(_ receiver: Forwarder, _ target: OperationQueue? = nil) {
        self.receiver = receiver
        self.target = target
        super.init()
        maxConcurrentOperationCount = 1
        if target != nil {
            NSLog("HostNet delivers callbacks on the supplied queue. URLSession.delegateQueue returns the serial forwarding queue.")
        }
    }

    override func addOperation(_ block: @escaping @Sendable () -> Void) {
        let limited = !Thread.isMainThread && OperationQueue.current !== self &&
            (target == nil || OperationQueue.current !== target) && receiver?.hasDownloads == true &&
            slots.wait(timeout: .now() + .milliseconds(2)) == .success
        let run: @Sendable () -> Void = { [slots] in
            defer { if limited { slots.signal() } }
            block()
        }
        guard let target else { return super.addOperation(run) }
        // Order at submission. A lock in didReceive cannot recover the wire
        // order once concurrent operations have started on the app's queue.
        let first = lock.withLock {
            waiting.append(run)
            return waiting.count == 1
        }
        if first { deliver(on: target) }
    }

    private func deliver(on queue: OperationQueue) {
        let operation = BlockOperation { [self] in
            let run = lock.withLock {
                started = true
                return waiting[0]
            }
            run()
        }
        operation.completionBlock = { [self] in
            let more = lock.withLock {
                // The app can cancel queued operations before they start.
                // Don't skip a chunk or replay a callback that already ran.
                if started { waiting.removeFirst() }
                started = false
                return !waiting.isEmpty
            }
            if more { deliver(on: queue) }
        }
        queue.addOperation(operation)
    }
}

/// FoundationNetworking leaves a partial file behind on failure and never
/// reports its URL. Keep the transport on the session, but own the file.
final class ForegroundDownload: URLSessionDownloadTask, @unchecked Sendable {
    typealias Completion = @Sendable (URL?, URLResponse?, Error?) -> Void
    private let transport: URLSessionDataTask
    private let lock = NSLock()
    private let controls = NSLock()
    private var cancelled = false
    private var file: DownloadFile?
    private var failure: Error?
    private var received: Int64 = 0
    private var finished = false
    private var handler: Completion?

    init(_ transport: URLSessionDataTask, handler: Completion?) {
        self.transport = transport
        self.handler = handler
        super.init()
    }

    override var taskIdentifier: Int { transport.taskIdentifier }
    override var originalRequest: URLRequest? { transport.originalRequest }
    override var currentRequest: URLRequest? { transport.currentRequest }
    override var response: URLResponse? { transport.response }
    override var state: State { transport.state }
    override var error: Error? { lock.withLock { failure } ?? transport.error }
    override var countOfBytesReceived: Int64 { lock.withLock { received } }
    override var countOfBytesSent: Int64 { transport.countOfBytesSent }
    override var countOfBytesExpectedToReceive: Int64 { transport.countOfBytesExpectedToReceive }
    override var countOfBytesExpectedToSend: Int64 { transport.countOfBytesExpectedToSend }
    override var progress: Progress { transport.progress }
    override var priority: Float {
        get { transport.priority }
        set { transport.priority = newValue }
    }
    override var taskDescription: String? {
        get { transport.taskDescription }
        set { transport.taskDescription = newValue }
    }
    // Corelibs suspend synchronously schedules a later stopLoading. A
    // concurrent cancel must not queue its state change between those two
    // steps. Keep the controls separate from file and callback state.
    override func resume() {
        controls.withLock { if !cancelled { transport.resume() } }
    }
    override func suspend() {
        controls.withLock { if !cancelled { transport.suspend() } }
    }
    override func cancel() {
        controls.withLock {
            guard !cancelled else { return }
            cancelled = true
            transport.cancel()
        }
    }
    override func cancel(byProducingResumeData completionHandler: @escaping (Data?) -> Void) {
        cancel()
        NSLog("FoundationNetworking does not supply download resume data")
        completionHandler(nil)
    }

    // After suspend/resume FoundationNetworking can send a fresh response
    // from byte zero. Never append it to the prefix of the previous body.
    func beginResponse() {
        lock.withLock {
            file = nil
            received = 0
        }
    }

    func append(_ data: Data, session: URLSession, observer: URLSessionTaskDelegate?) {
        do {
            let total = try lock.withLock { () throws -> Int64? in
                guard !finished, failure == nil else { return nil }
                let output = try file ?? DownloadFile()
                file = output
                try output.handle.write(contentsOf: data)
                received += Int64(data.count)
                return handler == nil ? received : nil
            }
            if let total {
                (observer as? URLSessionDownloadDelegate)?.urlSession(session, downloadTask: self,
                    didWriteData: Int64(data.count), totalBytesWritten: total, totalBytesExpectedToWrite: countOfBytesExpectedToReceive)
            }
        } catch {
            // The transport will report cancellation. Keep the actual disk error.
            lock.withLock {
                failure = error as? URLError ?? URLError(.cannotWriteToFile, userInfo: [NSUnderlyingErrorKey: error])
            }
            cancel()
        }
    }

    func finish(_ session: URLSession, observer: URLSessionTaskDelegate?, error: Error?) {
        var location: URL?
        var completion: Completion?
        let notify = lock.withLock {
            guard !finished else { return false }
            finished = true
            completion = handler
            handler = nil
            failure = failure ?? error
            if failure == nil {
                do {
                    guard response != nil else { throw URLError(.badServerResponse) }
                    // A successful empty reply has no data callback.
                    location = try (file ?? DownloadFile()).publish()
                } catch { failure = error }
            }
            file = nil
            return true
        }
        guard notify else { return }
        URLSession.deliverDownload(location) {
            if let completion { completion(location, response, self.error) }
            else if let location {
                (observer as? URLSessionDownloadDelegate)?.urlSession(session, downloadTask: self, didFinishDownloadingTo: location)
            }
        }
        if completion == nil { observer?.urlSession(session, task: self, didCompleteWithError: self.error) }
    }
}

/// Create and lock under the directory lock. A second process can never
/// observe a live partial between those two operations. The file lock lasts
/// through the rename. Only unfinished files ever have a managed name.
@_spi(HostNetTesting) public final class DownloadFile {
    private static let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("swift-host-downloads-\(getuid())", isDirectory: true)
    private static let prefix = "download-", suffix = ".partial"
    private let partial = root.appendingPathComponent(prefix + UUID().uuidString + suffix)
    public let handle: FileHandle

    private static func descriptor(_ result: hostnet_download_result) throws -> Int32 {
        guard result.descriptor < 0 else { return result.descriptor }
        let step = String(cString: result.step)
        let cause = NSError(domain: NSPOSIXErrorDomain, code: Int(result.error),
                            userInfo: [NSDebugDescriptionErrorKey: step])
        NSLog("HostNet download cannot create file step=\(step) errno=\(result.error)")
        throw URLError(.cannotCreateFile, userInfo: [NSUnderlyingErrorKey: cause])
    }

    public init() throws {
        let folder = try Self.descriptor(hostnet_download_directory(Self.root.path))
        defer { _ = close(folder) }
        _ = Self.recover
        let fd = try Self.descriptor(hostnet_download_create(folder, partial.lastPathComponent))
        // The only owner of a successfully locked file is its FileHandle.
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    deinit {
        if handle.fileDescriptor >= 0 { Self.discard(partial, descriptor: handle.fileDescriptor) }
    }

    public func publish() throws -> URL {
        let final = Self.root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".tmp")
        do {
            try FileManager.default.moveItem(at: partial, to: final)
            do { try handle.close() }
            catch {
                try? FileManager.default.removeItem(at: final)
                throw error
            }
            return final
        } catch { throw URLError(.cannotWriteToFile, userInfo: [NSUnderlyingErrorKey: error]) }
    }

    private static func discard(_ path: URL, descriptor: Int32) {
        var file = stat(), entry = stat()
        guard fstat(descriptor, &file) == 0, file.st_uid == getuid(),
              file.st_mode & UInt32(S_IFMT) == UInt32(S_IFREG),
              lstat(path.path, &entry) == 0, entry.st_dev == file.st_dev, entry.st_ino == file.st_ino else { return }
        if unlink(path.path) != 0 { NSLog("Cannot discard an interrupted HostNet download") }
    }

    // Once per process, on first use. A crash releases the writer's lock.
    private static let recover: Void = {
        do {
            for name in try FileManager.default.contentsOfDirectory(atPath: root.path) {
                guard name.hasPrefix(prefix), name.hasSuffix(suffix),
                      let id = UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(suffix.count))),
                      name == prefix + id.uuidString + suffix else { continue }
                let url = root.appendingPathComponent(name)
                let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                guard fd >= 0 else { continue }
                defer { _ = close(fd) }
                if flock(fd, LOCK_EX | LOCK_NB) == 0 { discard(url, descriptor: fd) }
            }
        } catch { NSLog("Cannot inspect interrupted HostNet downloads") }
    }()
}
#endif
