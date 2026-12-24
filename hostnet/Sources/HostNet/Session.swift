#if os(Windows)
import CHostNet
import FoundationNetworking

public let NSURLSessionTransferSizeUnknown: Int64 = -1

/// Stands in for Foundation's `URLSession`. The requests run in Rust; Foundation opens no socket.
open class URLSession: NSObject, @unchecked Sendable {
    public enum ResponseDisposition: Int, Sendable { case cancel = 0, allow = 1 }

    private static let sharedSession = URLSession(configuration: .default)
    open class var shared: URLSession { sharedSession }

    private struct Changing {
        var delegate: URLSessionDelegate?
        var tasks: [Int: URLSessionTask] = [:]
        var lastIdentifier = 0
        var isInvalid = false
        var name: String?
    }

    private let lock = NSLock()
    private var changing: Changing
    private let settings: URLSessionConfiguration
    let client: OpaquePointer

    public let delegateQueue: OperationQueue
    open var delegate: URLSessionDelegate? { lock.withLock { changing.delegate } }
    open var configuration: URLSessionConfiguration { settings.copy() as! URLSessionConfiguration }
    open var sessionDescription: String? {
        get { lock.withLock { changing.name } }
        set { lock.withLock { changing.name = newValue } }
    }

    public convenience init(configuration: URLSessionConfiguration) {
        self.init(configuration: configuration, delegate: nil, delegateQueue: nil)
    }

    public init(configuration: URLSessionConfiguration, delegate: URLSessionDelegate?, delegateQueue queue: OperationQueue?) {
        settings = configuration.copy() as! URLSessionConfiguration
        changing = Changing(delegate: delegate)
        client = sf_http_client_new(max(1, configuration.httpMaximumConnectionsPerHost))
        if let queue {
            delegateQueue = queue
        } else {
            delegateQueue = OperationQueue()
            delegateQueue.maxConcurrentOperationCount = 1
        }
        super.init()
    }

    deinit { sf_http_client_free(client) }

    // MARK: Tasks

    func add<T: URLSessionTask>(_ request: URLRequest, as make: (URLSessionTask.Job) -> T, delegate: URLSessionTaskDelegate? = nil,
                                body: Body? = nil, sink: Sink) -> T {
        let identifier = lock.withLock {
            changing.lastIdentifier += 1
            return changing.lastIdentifier
        }
        let task = make(.init(session: self, settings: settings, identifier: identifier, request: request, body: body, delegate: delegate, sink: sink))
        lock.withLock {
            precondition(!changing.isInvalid, "Task created in a session that has been invalidated")
            changing.tasks[identifier] = task
        }
        (task.delegate ?? self.delegate as? URLSessionTaskDelegate)?.urlSession(self, didCreateTask: task)
        return task
    }

    /// Runs on the delegate queue, after the last call for this task.
    func remove(_ task: URLSessionTask) {
        lock.withLock { changing.tasks[task.taskIdentifier] = nil }
        endIfDone()
    }

    private func endIfDone() {
        let last: URLSessionDelegate? = lock.withLock {
            guard changing.isInvalid, changing.tasks.isEmpty else { return nil }
            defer { changing.delegate = nil }
            return changing.delegate
        }
        if let last { delegateQueue.addOperation { last.urlSession(self, didBecomeInvalidWithError: nil) } }
    }

    open func dataTask(with request: URLRequest) -> URLSessionDataTask { add(request, as: URLSessionDataTask.init, sink: .delegate) }
    open func dataTask(with url: URL) -> URLSessionDataTask { dataTask(with: URLRequest(url: url)) }

    open func dataTask(with request: URLRequest, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask {
        add(request, as: URLSessionDataTask.init, sink: .data(completionHandler))
    }

    open func dataTask(with url: URL, completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask {
        dataTask(with: URLRequest(url: url), completionHandler: completionHandler)
    }

    open func uploadTask(with request: URLRequest, fromFile fileURL: URL) -> URLSessionUploadTask { add(request, as: URLSessionUploadTask.init, body: .file(fileURL), sink: .delegate) }
    open func uploadTask(with request: URLRequest, from bodyData: Data) -> URLSessionUploadTask { add(request, as: URLSessionUploadTask.init, body: .data(bodyData), sink: .delegate) }

    open func uploadTask(with request: URLRequest, fromFile fileURL: URL,
                         completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionUploadTask {
        add(request, as: URLSessionUploadTask.init, body: .file(fileURL), sink: .data(completionHandler))
    }

    open func uploadTask(with request: URLRequest, from bodyData: Data?,
                         completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionUploadTask {
        add(request, as: URLSessionUploadTask.init, body: bodyData.map(Body.data), sink: .data(completionHandler))
    }

    open func downloadTask(with request: URLRequest) -> URLSessionDownloadTask { add(request, as: URLSessionDownloadTask.init, sink: .file(nil)) }
    open func downloadTask(with url: URL) -> URLSessionDownloadTask { downloadTask(with: URLRequest(url: url)) }

    open func downloadTask(with request: URLRequest, completionHandler: @escaping @Sendable (URL?, URLResponse?, Error?) -> Void) -> URLSessionDownloadTask {
        add(request, as: URLSessionDownloadTask.init, sink: .file { file, response, error in
            completionHandler(file, response, error)
            if let file { try? FileManager.default.removeItem(at: file) }
        })
    }

    open func downloadTask(with url: URL, completionHandler: @escaping @Sendable (URL?, URLResponse?, Error?) -> Void) -> URLSessionDownloadTask {
        downloadTask(with: URLRequest(url: url), completionHandler: completionHandler)
    }

    // MARK: The session

    open func finishTasksAndInvalidate() {
        guard self !== URLSession.sharedSession else { return }
        lock.withLock { changing.isInvalid = true }
        endIfDone()
    }

    open func invalidateAndCancel() {
        guard self !== URLSession.sharedSession else { return }
        let tasks = lock.withLock { () -> [URLSessionTask] in
            changing.isInvalid = true
            return Array(changing.tasks.values)
        }
        for task in tasks { task.cancel() }
        endIfDone()
    }

    open func reset(completionHandler: @escaping @Sendable () -> Void) {
        let storage = settings.httpCookieStorage
        storage?.cookies?.forEach { storage?.deleteCookie($0) }
        flush(completionHandler: completionHandler)
    }

    open func flush(completionHandler: @escaping @Sendable () -> Void) { delegateQueue.addOperation(completionHandler) }

    open func getAllTasks(completionHandler: @escaping @Sendable ([URLSessionTask]) -> Void) {
        delegateQueue.addOperation { completionHandler(self.openTasks) }
    }

    open func getTasksWithCompletionHandler(_ completionHandler: @escaping @Sendable ([URLSessionDataTask], [URLSessionUploadTask], [URLSessionDownloadTask]) -> Void) {
        getAllTasks { all in
            completionHandler(all.compactMap { $0 is URLSessionUploadTask ? nil : $0 as? URLSessionDataTask },
                              all.compactMap { $0 as? URLSessionUploadTask }, all.compactMap { $0 as? URLSessionDownloadTask })
        }
    }

    private var openTasks: [URLSessionTask] {
        lock.withLock { Array(changing.tasks.values) }.filter { $0.state != .completed }.sorted { $0.taskIdentifier < $1.taskIdentifier }
    }

    public var allTasks: [URLSessionTask] { get async { openTasks } }

    public var tasks: ([URLSessionDataTask], [URLSessionUploadTask], [URLSessionDownloadTask]) {
        get async { await withCheckedContinuation { answer in getTasksWithCompletionHandler { answer.resume(returning: ($0, $1, $2)) } } }
    }
}
#endif
