#if os(Linux)
import Foundation
import Glibc

// tests/downloads.py gives each run an isolated temporary directory. It
// interrupts one process while the server holds the rest of a four MiB file.
func checkPartialDownload(_ mode: String) async throws -> String {
    let observer = Recorder()
    if mode == "ordered" || mode == "queued" {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 8
        let session = URLSession(configuration: .ephemeral, delegate: observer, delegateQueue: queue)
        _ = try await session.data(from: url("/echo"))
        try await expect(session.delegateQueue === queue, "changed the queue for a data request")
        let visible = Box(false)
        observer.onRedirect = { task in visible.with { $0 = task is URLSessionDownloadTask } }
        queue.isSuspended = mode == "queued"
        let worker = Task { try await session.download(from: url("/to?to=/ordered")) }
        if mode == "queued" {
            for _ in 0..<300 where queue.operationCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
            try await expect(queue.operationCount > 0, "missing queued redirect")
            queue.cancelAllOperations()
            queue.isSuspended = false
        }
        let (file, _) = try await worker.value
        defer { try? FileManager.default.removeItem(at: file) }
        try await observer.end(session)
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        for index in 0...255 {
            try await expect(try input.read(upToCount: 32768) == Data(repeating: UInt8(index), count: 32768),
                             "out of order at block \(index)")
        }
        try await expect(try input.read(upToCount: 1) == nil, "trailing bytes")
        let callbacks = observer.redirectContext.now
        try await expect(visible.now && callbacks.count == 1 && callbacks.first?.1 == ObjectIdentifier(queue)
                         && queue.maxConcurrentOperationCount == 8, "delegate on wrong queue")
        return mode
    }
    let session = fresh({ _ in }, observer)
    if mode == "not-directory" || mode == "public-directory" {
        do {
            _ = try await session.download(from: url("/big?n=0"))
            throw Failed(description: "download unexpectedly used an invalid directory")
        } catch let error as URLError {
            let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError
            let step = cause?.userInfo[NSDebugDescriptionErrorKey] as? String
            let isFile = mode == "not-directory"
            try await expect(error.code == .cannotCreateFile && cause?.domain == NSPOSIXErrorDomain &&
                             cause?.code == Int(isFile ? ENOTDIR : EACCES) &&
                             step == (isFile ? "open-directory" : "directory-mode"),
                             "\(error.code) step=\(step ?? "missing") errno=\(cause?.code ?? -1)")
        }
        try await observer.end(session)
        return mode
    }
    if mode == "recover" {
        let (zero, _) = try await session.download(from: url("/big?n=0"))
        defer { try? FileManager.default.removeItem(at: zero) }
        try await observer.end(session)
        try await expect(try Data(contentsOf: zero).isEmpty, "empty download")
        return mode
    }
    if mode == "cut" || mode == "disk" {
        do {
            _ = try await session.download(from: url(mode == "disk" ? "/partial?finish=1" : "/partial"))
            throw Failed(description: "returned an incomplete file")
        } catch let error as URLError {
            if mode == "disk" { try await expect(error.code == .cannotWriteToFile, "\(error)") }
        }
        try await observer.end(session)
        return mode
    }

    let target = url(mode == "resume" ? "/partial?ms=500&finish=1" : "/partial?ms=30000")
    let callbacks = Box<[Int]>([])
    let download: URLSessionDownloadTask?
    let worker: Task<(URL, URLResponse), Error>?
    if mode == "async" {
        download = nil
        worker = Task { try await session.download(from: target) }
    } else {
        worker = nil
        if mode == "handler" {
            download = session.downloadTask(with: target) { file, _, error in
                callbacks.with { $0.append(file == nil ? (error as? URLError)?.code.rawValue ?? 0 : 1) }
            }
        } else {
            download = session.downloadTask(with: target)
        }
        download?.resume()
    }

    var tasks: [URLSessionTask] = []
    for _ in 0..<300 {
        tasks = await withCheckedContinuation { done in session.getAllTasks { done.resume(returning: $0) } }
        if tasks.first?.countOfBytesReceived == 1_048_576 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    guard tasks.count == 1, let task = tasks.first as? URLSessionDownloadTask else {
        throw Failed(description: "missing download")
    }
    let listed = await withCheckedContinuation { done in
        session.getTasksWithCompletionHandler { data, uploads, downloads in
            done.resume(returning: data.isEmpty && uploads.isEmpty && downloads.count == 1 && downloads.first === task)
        }
    }
    try await expect(listed && (download == nil || download === task) && task.countOfBytesReceived == 1_048_576,
                     "wrong task or received \(task.countOfBytesReceived) bytes")
    if mode == "resume" {
        task.suspend()
        try await Task.sleep(for: .milliseconds(50))
        task.resume()
        try await observer.end(session)
        try await expect(observer.calls.now.contains("file 4194304") && observer.calls.now.suffix(2) == ["end 0", "invalid"],
                         "inconsistent file after resume \(observer.calls.now)")
        return mode
    }
    if mode == "live" {
        FileHandle.standardOutput.write(Data("holding\n".utf8))
        try await Task.sleep(for: .seconds(30))
        throw Failed(description: "no process kill")
    }
    if let worker {
        worker.cancel()
        let code = await failure { _ = try await worker.value }
        try await expect(code == .cancelled, "async cancellation \(String(describing: code))")
    } else if mode == "session" {
        session.invalidateAndCancel()
    } else {
        task.cancel()
    }
    if mode == "session" {
        for _ in 0..<300 where !observer.done.now { try await Task.sleep(for: .milliseconds(10)) }
    } else { try await observer.end(session) }
    let delegate = mode == "task" || mode == "session"
    try await expect(observer.calls.now == (delegate ? ["end -999", "invalid"] : ["invalid"])
                     && callbacks.now == (mode == "handler" ? [-999] : []),
                     "events \(observer.calls.now) handler \(callbacks.now)")
    return mode
}
#endif
