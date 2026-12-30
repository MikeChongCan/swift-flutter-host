import Foundation

// The client can edit, move or delete its file before returning. Leave the
// ready file in the ledger until acknowledgement, even across process death.
func backgroundDeliveryFile(for file: URL) throws -> URL {
    let lease = file.deletingPathExtension().appendingPathExtension("delivery-" + UUID().uuidString)
    try FileManager.default.copyItem(at: file, to: lease)
    return lease
}

// The ledger assigns positive IDs. Tasks refused before insertion still
// need distinct IDs while their delegates are waiting for completion.
struct BackgroundTaskIDs {
    private var lastRefused = 0

    mutating func assign(_ ledgerID: Int?) -> Int {
        if let ledgerID { return ledgerID }
        lastRefused -= 1
        return lastRefused
    }
}

#if os(Android)
import CHostNet
import Dispatch
import FoundationNetworking

struct BackgroundSnapshot: Decodable, Sendable {
    enum Stage: Int, Decodable, Sendable {
        case suspended = 0, queued, running, prepared, complete
    }
    struct Request: Decodable, Sendable {
        let url: URL
        let method: String
        let headers: [String: String]

        var value: URLRequest {
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.allHTTPHeaderFields = headers
            return request
        }
    }

    struct Response: Decodable, Sendable {
        let url: URL
        let status: Int
        let headers: [String: String]
        var value: HTTPURLResponse? { HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) }
    }

    let id: Int
    let state: Stage
    let upload: Bool
    let request: Request?
    let response: Response?
    let count: Int64
    let expected: Int64
    let error: Int
    let file: String?

    var taskState: URLSessionTask.State {
        switch state {
        case .suspended: .suspended
        case .complete: .completed
        case .queued, .running, .prepared: .running
        }
    }
    var failure: URLError? { error == 0 ? nil : URLError(URLError.Code(rawValue: error) ?? .unknown) }
}

private struct BackgroundAnswer: Decodable {
    let generation: Int64?
    let task: BackgroundSnapshot?
    let tasks: [BackgroundSnapshot]?
    let error: Int?
}

private func backgroundExchange(_ command: [String: Any]) throws -> BackgroundAnswer {
    let request = try JSONSerialization.data(withJSONObject: command)
    guard request.count <= 1024 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
    var length = 0
    let response = request.withUnsafeBytes { bytes in
        sf_background_http_exchange(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &length)
    }
    guard let response else {
        NSLog("Background URLSession requires the Android WorkManager bridge")
        throw URLError(.unsupportedURL)
    }
    defer { free(response) }
    let answer = try JSONDecoder().decode(BackgroundAnswer.self, from: Data(bytes: response, count: length))
    if let code = answer.error { throw URLError(URLError.Code(rawValue: code) ?? .unknown) }
    return answer
}

private final class BackgroundNames: @unchecked Sendable {
    private let lock = NSLock()
    private var held: Set<String> = []
    func take(_ name: String) -> Bool { lock.withLock { held.insert(name).inserted } }
    func release(_ name: String) { _ = lock.withLock { held.remove(name) } }
}

enum BackgroundCompletion: Sendable {
    case delegate
    case file(@Sendable (URL?, URLResponse?, Error?) -> Void)
    case data(@Sendable (Data?, URLResponse?, Error?) -> Void)
}

final class BackgroundSession: @unchecked Sendable {
    private static let names = BackgroundNames()
    private let identifier: String
    private let queue = DispatchQueue(label: "hostnet.background")
    private let timer: DispatchSourceTimer
    private let generation: Int64?
    private var ownsName = false
    private var closing = false
    private var pollFailure = false
    private var delivering = false
    private weak var session: URLSession?

    private struct Entry: Sendable {
        let transfer: BackgroundTransfer
        let task: URLSessionTask
    }
    private var tasks: [Int: Entry] = [:]
    fileprivate var taskIDs = BackgroundTaskIDs() // Accessed only on the session queue.
    private var scheduled: Set<Int> = []
    private var acknowledgements: Set<Int> = []

    init(identifier: String) {
        self.identifier = identifier
        timer = DispatchSource.makeTimerSource(queue: queue)
        let acquired = Self.names.take(identifier)
        ownsName = acquired
        if acquired {
            generation = try? backgroundExchange(["op": "attach", "session": identifier]).generation
        } else {
            generation = nil
            NSLog("Background URLSession already attached to this identifier")
        }
    }

    func start(_ session: URLSession) {
        self.session = session
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.schedule(deadline: .now())
        timer.resume()
    }

    deinit {
        timer.cancel()
        if ownsName { Self.names.release(identifier) }
    }

    private func command(_ name: String, id: Int? = nil, request: [String: Any]? = nil) throws -> BackgroundAnswer {
        guard let generation else { throw URLError(.unsupportedURL) }
        var command: [String: Any] = ["op": name, "session": identifier, "generation": generation]
        command["id"] = id
        command["request"] = request
        return try backgroundExchange(command)
    }

    func make(_ request: URLRequest, file: URL?, uploading: Bool, completion: BackgroundCompletion,
              refusal: URLError? = nil) -> URLSessionTask {
        queue.sync {
            do {
                if let refusal { throw refusal }
                guard !closing, let session, let url = request.url, !uploading || file?.isFileURL == true,
                      uploading || (request.httpBody == nil && request.httpBodyStream == nil) else {
                    throw URLError(.unsupportedURL)
                }
                let config = session.configuration
                let interval = request.timeoutInterval == 60 ? config.timeoutIntervalForRequest : request.timeoutInterval
                let resourceTimeout = Int(socketMilliseconds(config.timeoutIntervalForResource))
                let limit = resourceTimeout > 0 ? min(9 * 60_000, resourceTimeout) : 9 * 60_000
                var headers = request.allHTTPHeaderFields ?? [:]
                if uploading && request.value(forHTTPHeaderField: "Content-Type") == nil {
                    headers["Content-Type"] = "application/octet-stream"
                }
                let defaultProtocols = FoundationNetworking.URLSessionConfiguration.default.protocolClasses ?? []
                let protocols = config.protocolClasses ?? []
                guard config.connectionProxyDictionary?.isEmpty != false,
                      defaultProtocols.map(ObjectIdentifier.init) == protocols.map(ObjectIdentifier.init) else {
                    throw URLError(.unsupportedURL)
                }
                var record: [String: Any] = [
                    "url": url.absoluteString, "method": request.httpMethod ?? "GET",
                    "headers": headers, "timeout": min(60_000, Int(socketMilliseconds(interval))),
                    "attemptTimeout": limit, "allowsCellular": request.allowsCellularAccess && config.allowsCellularAccess,
                    "discretionary": config.isDiscretionary,
                ]
                record["file"] = file?.path
                guard let snapshot = try command("create", request: record).task else { throw URLError(.cannotCreateFile) }
                return entry(snapshot, original: request, completion: completion).task
            } catch {
                NSLog("Background URLSession cannot create this transfer (%ld)", (error as NSError).code)
                let failed = BackgroundTransfer(owner: self, request: request, snapshot: nil, completion: completion, failure: error)
                return uploading ? BackgroundUpload(failed) : BackgroundDownload(failed)
            }
        }
    }

    private func entry(_ snapshot: BackgroundSnapshot, original: URLRequest? = nil,
                       completion: BackgroundCompletion = .delegate) -> Entry {
        if let existing = tasks[snapshot.id] { return existing }
        let transfer = BackgroundTransfer(owner: self, request: original ?? snapshot.request?.value,
                                          snapshot: snapshot, completion: completion)
        let task: URLSessionTask = snapshot.upload ? BackgroundUpload(transfer) : BackgroundDownload(transfer)
        let entry = Entry(transfer: transfer, task: task)
        tasks[snapshot.id] = entry
        return entry
    }

    func control(_ name: String, transfer: BackgroundTransfer, task: URLSessionTask) {
        if name == "cancel", transfer.failureAtCreation == nil {
            // Save the tombstone before a concurrent resume can finish staging.
            do { _ = try command(name, id: task.taskIdentifier) }
            catch { NSLog("Background URLSession could not persist cancellation (%ld)", (error as NSError).code) }
            queue.async { [self] in poll() }
            return
        }
        queue.async { [self] in
            do {
                if let failure = transfer.failureAtCreation {
                    if name != "suspend", transfer.finishFailed() {
                        session?.delegateQueue.addOperation { [self] in
                            finish(Entry(transfer: transfer, task: task), snapshot: nil,
                                   error: name == "cancel" ? URLError(.cancelled) : failure)
                        }
                    }
                    return
                }
                _ = try command(name, id: task.taskIdentifier)
                poll()
            } catch {
                NSLog("Background URLSession could not change the transfer state (%ld)", (error as NSError).code)
            }
        }
    }

    func enumerate(_ completion: @escaping @Sendable ([URLSessionTask]) -> Void) {
        queue.async { [self] in
            if let session {
                poll()
                let active = tasks.values.map(\.task).filter { $0.state != .completed }.sorted { $0.taskIdentifier < $1.taskIdentifier }
                session.delegateQueue.addOperation { completion(active) }
            } else { completion([]) }
        }
    }

    func invalidate(cancel: Bool) {
        if cancel {
            do { _ = try command("invalidate") }
            catch { NSLog("Background URLSession cannot retire this session generation (%ld)", (error as NSError).code) }
        }
        queue.async { [self] in
            if closing && !cancel { return }
            closing = true
            poll()
        }
    }

    private func poll() {
        guard let session else { return }
        guard generation != nil else {
            if closing { invalidateIfNeeded(session) }
            return
        }
        do {
            for id in acknowledgements {
                _ = try command("ack", id: id)
                acknowledgements.remove(id)
                tasks.removeValue(forKey: id)
                scheduled.remove(id)
            }
            let snapshots = try list()
            pollFailure = false
            var terminal: [Entry] = []
            var active = false
            var working = false
            for snapshot in snapshots {
                let entry = entry(snapshot)
                entry.transfer.update(snapshot)
                if snapshot.state != .complete {
                    active = true
                    working = working || snapshot.state != .suspended
                    progress(entry, snapshot: snapshot)
                } else if !delivering, canDeliver(entry), scheduled.insert(snapshot.id).inserted {
                    terminal.append(entry)
                }
            }
            if !terminal.isEmpty {
                delivering = true
                let entries = terminal
                session.delegateQueue.addOperation { [self] in
                    var delivered = false
                    for entry in entries { delivered = deliver(entry) || delivered }
                    if delivered { session.policy?.urlSessionDidFinishEvents(forBackgroundURLSession: session) }
                    queue.async { [self] in
                        delivering = false
                        poll()
                    }
                }
            }
            if closing && !active && !delivering && acknowledgements.isEmpty { invalidateIfNeeded(session) }
            else {
                timer.schedule(deadline: working || !acknowledgements.isEmpty ? .now() + .milliseconds(500) : .distantFuture,
                               leeway: .milliseconds(150))
            }
        } catch {
            if !pollFailure {
                pollFailure = true
                NSLog("Background URLSession cannot read the transfer ledger (%ld)", (error as NSError).code)
            }
            timer.schedule(deadline: .now() + .seconds(2), leeway: .milliseconds(250))
        }
    }

    private func list() throws -> [BackgroundSnapshot] {
        var results: [BackgroundSnapshot] = []
        var last: Int?
        while true {
            let page = try command("list", id: last).tasks ?? []
            results.append(contentsOf: page)
            if page.count < 64 { return results }
            last = page.last?.id
        }
    }

    private func invalidateIfNeeded(_ session: URLSession) {
        timer.cancel()
        if ownsName { ownsName = false; Self.names.release(identifier) }
        session.delegateQueue.addOperation {
            session.policy?.urlSession(session, didBecomeInvalidWithError: nil)
        }
        self.session = nil
    }

    private func progress(_ entry: Entry, snapshot: BackgroundSnapshot) {
        guard let session, snapshot.count > 0 else { return }
        let count = entry.transfer.takeProgress(snapshot.count)
        guard count > 0 else { return }
        session.delegateQueue.addOperation { [self] in
            let current = try? queue.sync { try command("snapshot", id: snapshot.id).task }
            if current?.error == 0 { Self.sendProgress(session, entry, snapshot: snapshot, delta: count) }
        }
    }

    private static func sendProgress(_ session: URLSession, _ entry: Entry, snapshot: BackgroundSnapshot, delta: Int64) {
        guard delta > 0 else { return }
        let delegate = (entry.task.delegate as? URLSessionTaskDelegate) ?? (session.policy as? URLSessionTaskDelegate)
        if let download = entry.task as? URLSessionDownloadTask, let policy = delegate as? URLSessionDownloadDelegate {
            policy.urlSession(session, downloadTask: download, didWriteData: delta,
                              totalBytesWritten: snapshot.count, totalBytesExpectedToWrite: snapshot.expected)
        } else if let policy = delegate {
            policy.urlSession(session, task: entry.task, didSendBodyData: delta,
                              totalBytesSent: snapshot.count, totalBytesExpectedToSend: snapshot.expected)
        }
    }

    private func canDeliver(_ entry: Entry) -> Bool {
        guard case .delegate = entry.transfer.completion else { return true }
        let delegate = (entry.task.delegate as? URLSessionTaskDelegate) ?? (session?.policy as? URLSessionTaskDelegate)
        if entry.task is URLSessionDownloadTask && entry.transfer.snapshot?.error == 0 {
            return delegate is URLSessionDownloadDelegate
        }
        return delegate != nil
    }

    private func deliver(_ entry: Entry) -> Bool {
        // Re-read at callback time. Sign-out may retire a result queued on the delegate queue.
        let snapshot: BackgroundSnapshot?
        do { snapshot = try command("snapshot", id: entry.task.taskIdentifier).task }
        catch {
            queue.async { [self] in scheduled.remove(entry.task.taskIdentifier) }
            return false
        }
        if let snapshot, let session {
            var held: URL?
            defer { if let held { try? FileManager.default.removeItem(at: held) } }
            var current = snapshot
            var copyFailure: Error?
            if let path = snapshot.file, snapshot.failure == nil {
                do { held = try backgroundDeliveryFile(for: URL(fileURLWithPath: path)) }
                catch { copyFailure = error }
                // A sign-out may retire the result during a large copy. Do not
                // deliver the old bytes or acknowledge an unreadable row.
                guard let latest = try? command("snapshot", id: snapshot.id).task else {
                    queue.async { [self] in scheduled.remove(snapshot.id) }
                    return false
                }
                current = latest
            }
            entry.transfer.update(current)
            let error = current.failure ?? copyFailure
            if error == nil {
                Self.sendProgress(session, entry, snapshot: current, delta: entry.transfer.takeProgress(current.count))
            }
            finish(entry, snapshot: current, file: error == nil ? held : nil, error: error)
            return queue.sync {
                acknowledgements.insert(snapshot.id)
                do {
                    _ = try command("ack", id: snapshot.id)
                    acknowledgements.remove(snapshot.id)
                    tasks.removeValue(forKey: snapshot.id)
                    scheduled.remove(snapshot.id)
                    return true
                } catch {
                    NSLog("Background URLSession could not acknowledge completion (%ld)", (error as NSError).code)
                    return false
                }
            }
        } else {
            queue.async { [self] in scheduled.remove(entry.task.taskIdentifier) }
            return false
        }
    }

    private func finish(_ entry: Entry, snapshot: BackgroundSnapshot?, file: URL? = nil, error: Error?) {
        guard let session else { return }
        let response = snapshot?.response?.value
        var failure = error ?? (file == nil ? URLError(.cannotOpenFile) : nil)
        switch entry.transfer.completion {
        case .file(let callback):
            callback(failure == nil ? file : nil, response, failure)
        case .data(let callback):
            do { callback(try file.map { try Data(contentsOf: $0) }, response, failure) }
            catch { callback(nil, response, error) }
        case .delegate:
            let delegate = (entry.task.delegate as? URLSessionTaskDelegate) ?? (session.policy as? URLSessionTaskDelegate)
            if let file, failure == nil {
                if let download = entry.task as? URLSessionDownloadTask, let policy = delegate as? URLSessionDownloadDelegate {
                    policy.urlSession(session, downloadTask: download, didFinishDownloadingTo: file)
                } else if let upload = entry.task as? URLSessionDataTask, let policy = delegate as? URLSessionDataDelegate {
                    do {
                        let body = try FileHandle(forReadingFrom: file)
                        defer { try? body.close() }
                        while let bytes = try body.read(upToCount: 64 * 1024), !bytes.isEmpty {
                            policy.urlSession(session, dataTask: upload, didReceive: bytes)
                        }
                    } catch { failure = error }
                } else if entry.task is URLSessionDownloadTask {
                    // A delegate-free session can enumerate work without
                    // consuming a completed download.
                    NSLog("Background download requires a URLSessionDownloadDelegate or completion handler")
                }
            }
            delegate?.urlSession(session, task: entry.task, didCompleteWithError: failure)
        }
    }
}

final class BackgroundTransfer: @unchecked Sendable {
    weak var owner: BackgroundSession?
    let request: URLRequest?
    let completion: BackgroundCompletion
    let failureAtCreation: Error?
    let id: Int
    private let lock = NSLock()
    private var record: BackgroundSnapshot?
    private var failed = false
    private var progressCount: Int64 = 0

    init(owner: BackgroundSession, request: URLRequest?, snapshot: BackgroundSnapshot?, completion: BackgroundCompletion,
         failure: Error? = nil) {
        self.owner = owner
        self.request = request
        self.completion = completion
        self.failureAtCreation = failure
        id = owner.taskIDs.assign(snapshot?.id)
        record = snapshot
    }

    var snapshot: BackgroundSnapshot? { lock.withLock { record } }
    var state: URLSessionTask.State { lock.withLock { failed ? .completed : record?.taskState ?? .suspended } }
    func update(_ snapshot: BackgroundSnapshot) { lock.withLock { record = snapshot } }
    func finishFailed() -> Bool {
        lock.withLock {
            if failed { return false }
            failed = true
            return true
        }
    }
    func takeProgress(_ count: Int64) -> Int64 {
        lock.withLock {
            defer { progressCount = count }
            return max(0, count - progressCount)
        }
    }
    func control(_ name: String, _ task: URLSessionTask) { owner?.control(name, transfer: self, task: task) }
}

final class BackgroundDownload: URLSessionDownloadTask, @unchecked Sendable {
    private let transfer: BackgroundTransfer
    init(_ transfer: BackgroundTransfer) { self.transfer = transfer; super.init() }
    override var taskIdentifier: Int { transfer.id }
    override var originalRequest: URLRequest? { transfer.request }
    override var currentRequest: URLRequest? { transfer.request }
    override var response: URLResponse? { transfer.snapshot?.response?.value }
    override var error: Error? { transfer.snapshot?.failure ?? transfer.failureAtCreation }
    override var state: State { transfer.state }
    override var countOfBytesReceived: Int64 { transfer.snapshot?.count ?? 0 }
    override var countOfBytesExpectedToReceive: Int64 { transfer.snapshot?.expected ?? NSURLSessionTransferSizeUnknown }
    override func resume() { transfer.control("resume", self) }
    override func suspend() { transfer.control("suspend", self) }
    override func cancel() { transfer.control("cancel", self) }
}

final class BackgroundUpload: URLSessionUploadTask, @unchecked Sendable {
    private let transfer: BackgroundTransfer
    init(_ transfer: BackgroundTransfer) { self.transfer = transfer; super.init() }
    override var taskIdentifier: Int { transfer.id }
    override var originalRequest: URLRequest? { transfer.request }
    override var currentRequest: URLRequest? { transfer.request }
    override var response: URLResponse? { transfer.snapshot?.response?.value }
    override var error: Error? { transfer.snapshot?.failure ?? transfer.failureAtCreation }
    override var state: State { transfer.state }
    override var countOfBytesSent: Int64 { transfer.snapshot?.count ?? 0 }
    override var countOfBytesExpectedToSend: Int64 { transfer.snapshot?.expected ?? NSURLSessionTransferSizeUnknown }
    override func resume() { transfer.control("resume", self) }
    override func suspend() { transfer.control("suspend", self) }
    override func cancel() { transfer.control("cancel", self) }
}
#endif
