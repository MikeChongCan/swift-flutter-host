#if os(Linux)
import Foundation

private final class SocketRecorder: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    let events = Box<[String]>([])
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol name: String?) {
        events.with { $0.append("open \(name ?? "none")") }
    }
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith code: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        events.with { $0.append("close \(code.rawValue) \(reason.map(text) ?? "")") }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        events.with { $0.append("end \((error as? URLError)?.code.rawValue ?? 0)") }
    }
    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) {
        events.with { $0.append("invalid") }
    }
}

func checkSocketTransports() {
    guard let option = CommandLine.arguments.first(where: { $0.hasPrefix("socketTLS=") }),
          let tlsPort = Int(option.dropFirst("socketTLS=".count)), let plainPort = Int(CommandLine.arguments[1]) else { return }

    check("websocket") {
        let recorder = SocketRecorder()
        let session = fresh({ $0.timeoutIntervalForRequest = 3 }, recorder)
        let _: FoundationNetworking.URLSession = session
        let address = URL(string: "ws://127.0.0.1:\(plainPort)/socket")!
        let task = session.webSocketTask(with: address, protocols: ["swift-host-check"])
        let _: URLSessionWebSocketTask = task
        try await expect(task.state == .suspended, "task has not started")
        task.resume()
        guard case .string("hello 你") = try await task.receive() else { throw Failed(description: "fragmented text") }
        try await task.send(.string("reply"))
        guard case .string("reply") = try await task.receive() else { throw Failed(description: "text echo") }
        let binary = Data((0..<70_000).map { UInt8(truncatingIfNeeded: $0) })
        try await task.send(.data(binary))
        guard case .data(binary) = try await task.receive() else { throw Failed(description: "large binary echo") }
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
            task.sendPing { error in
                if let error { next.resume(throwing: error) } else { next.resume() }
            }
        }
        task.cancel(with: .normalClosure, reason: Data("finished".utf8))
        session.finishTasksAndInvalidate()
        for _ in 0..<100 where !recorder.events.now.contains("invalid") { try await Task.sleep(for: .milliseconds(20)) }
        try await expect(recorder.events.now == ["open swift-host-check", "close 1000 finished", "end 0", "invalid"],
                         "\(recorder.events.now)")
        try await expect(task.closeCode == .normalClosure && task.countOfBytesSent == 70_005, "close and byte totals")
        return "subprotocol, fragmented UTF-8, text and binary, ping/pong, close and queue order"
    }

    check("websocket-tls") {
        let session = fresh { $0.timeoutIntervalForRequest = 3 }
        defer { session.invalidateAndCancel() }
        let secure = session.webSocketTask(with: URL(string: "wss://localhost:\(tlsPort)/socket")!)
        secure.resume()
        guard case .string("hello 你") = try await secure.receive() else { throw Failed(description: "WSS frame") }
        secure.cancel()
        let bad = session.webSocketTask(with: URLRequest(url: URL(string: "wss://127.0.0.1:\(tlsPort)/socket")!))
        bad.resume()
        let code = await failure { _ = try await bad.receive() }
        try await expect(code == .serverCertificateUntrusted, "\(String(describing: code))")
        return "verified TLS and rejected hostname mismatch"
    }

    check("socket") {
        for secure in [false, true] {
            let session = fresh { $0.timeoutIntervalForRequest = 3 }
            defer { session.invalidateAndCancel() }
            let task = session.streamTask(withHostName: secure ? "localhost" : "127.0.0.1", port: secure ? tlsPort : plainPort)
            if secure { task.startSecureConnection() }
            task.resume()
            let sent = Data("TCP echo\n".utf8)
            try await socketWrite(task, sent)
            let (received, end) = try await socketRead(task, minimum: sent.count)
            try await expect(received == sent && !end, "TCP answer")
            try await expect(task.countOfBytesSent == Int64(sent.count) && task.countOfBytesReceived == Int64(sent.count),
                             "socket byte totals")
            if !secure { task.closeWrite() }
            else { task.cancel() }
            if !secure {
                let (_, end) = try await socketRead(task, minimum: 1)
                try await expect(end, "half close")
            }
        }
        return "TCP and TLS echo, byte counts, plain TCP half close"
    }

    check("socket-cancel") {
        let session = fresh { $0.timeoutIntervalForRequest = 3 }
        defer { session.invalidateAndCancel() }
        let task = session.streamTask(withHostName: "127.0.0.1", port: plainPort)
        let listed = await withCheckedContinuation { next in
            session.getAllTasks { next.resume(returning: $0.map(\.taskIdentifier)) }
        }
        try await expect(listed == [task.taskIdentifier], "suspended stream is listed")
        task.resume()
        let reader = Task { try await socketRead(task, minimum: 1, timeout: 0) }
        try await Task.sleep(for: .milliseconds(80))
        task.cancel()
        let code = await failure { _ = try await reader.value }
        try await expect(code == .cancelled && task.state == .completed, "\(String(describing: code))")
        return "cancel interrupts a blocked socket read"
    }
}

private func socketWrite(_ task: URLSessionStreamTask, _ bytes: Data) async throws {
    try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
        task.write(bytes, timeout: 3) { error in
            if let error { next.resume(throwing: error) } else { next.resume() }
        }
    }
}

private func socketRead(_ task: URLSessionStreamTask, minimum: Int, timeout: TimeInterval = 3) async throws -> (Data?, Bool) {
    try await withCheckedThrowingContinuation { next in
        task.readData(ofMinLength: minimum, maxLength: 64, timeout: timeout) { bytes, end, error in
            if let error { next.resume(throwing: error) }
            else { next.resume(returning: (bytes, end)) }
        }
    }
}
#endif
