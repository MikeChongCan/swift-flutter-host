#if os(Android) || os(Linux)
import Foundation
import CPinnedHTTPS
import ServerTrust

// The curl worker owns the buffers. Only cancellation and the asynchronous
// challenge answer cross threads, protected by the lock.
final class Transfer: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var chain = [Data]()
    private var verify: (@Sendable (SecTrust) async -> Bool)?
    private var deadline = DispatchTime.now()
    private var accepted = false
    private(set) var refused = false
    private(set) var data = Data()
    private(set) var headers = [String: String]()

    func cancel() { lock.withLock { cancelled = true } }
    private var stopped: Bool { lock.withLock { cancelled } }

    private func decide() -> Int32 {
        guard !stopped, let verify, !chain.isEmpty else { return 0 }
        self.verify = nil
        let answer = DispatchSemaphore(value: 0)
        let trust = SecTrust(derChain: chain)
        let task = Task {
            let ok = await verify(trust)
            lock.withLock { accepted = ok }
            answer.signal()
        }
        // Only the worker blocks. A missing or late answer closes the socket.
        while !stopped && DispatchTime.now() < deadline {
            if answer.wait(timeout: .now() + .milliseconds(50)) == .success {
                if lock.withLock({ accepted && !cancelled }) { return 1 }
                break
            }
        }
        task.cancel()
        refused = true
        return 0
    }

    private static func load(_ pointer: UnsafeMutableRawPointer?) -> Transfer {
        Unmanaged<Transfer>.fromOpaque(pointer!).takeUnretainedValue()
    }

    func run(_ body: Data?, url: URL, method: String, headers: String, timeout: Double,
             verify: @escaping @Sendable (SecTrust) async -> Bool) -> Int {
        self.verify = verify
        deadline = .now() + timeout
        let callbacks = sf_pin_callbacks(context: Unmanaged.passUnretained(self).toOpaque(), certificate: { p, bytes, n in
            Transfer.load(p).chain.append(Data(bytes: bytes!, count: n))
            return 1
        }, accept: { Transfer.load($0).decide() }, cancelled: { Transfer.load($0).stopped ? 1 : 0 }, receive: { p, bytes, n in
            let transfer = Transfer.load(p)
            guard !transfer.stopped, n <= 16 * 1024 * 1024 - transfer.data.count else { return 0 }
            transfer.data.append(bytes!, count: n)
            return 1
        }, header: { p, bytes, n in
            let line = String(decoding: UnsafeBufferPointer(start: bytes, count: n), as: UTF8.self)
            if line.hasPrefix("HTTP/") { Transfer.load(p).headers.removeAll() }
            else if let colon = line.firstIndex(of: ":") {
                let name = String(line[..<colon])
                Transfer.load(p).headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            }
        })
        return (body ?? Data()).withUnsafeBytes { bytes in
            Int(sf_pin_request(callbacks, url.absoluteString, method, headers,
                               body == nil ? nil : bytes.bindMemory(to: UInt8.self).baseAddress,
                               bytes.count, max(1, Int(timeout * 1000))))
        }
    }
}
#endif
