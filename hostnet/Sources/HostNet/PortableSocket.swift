#if canImport(FoundationNetworking) && !os(Windows)
import CHostNet
import Dispatch
import Foundation

/// Owns a platform socket. The transport supports one reader and one writer at once.
final class SessionSocket: Sendable {
    private let peer: Handle

    private final class Handle: @unchecked Sendable {
        let value: OpaquePointer
        init(_ value: OpaquePointer) { self.value = value }
        deinit { sf_session_socket_free(value) }
    }

    init() throws {
        guard let handle = sf_session_socket_new() else {
            NSLog("URLSession socket tasks require the platform transport")
            throw URLError(.unsupportedURL)
        }
        peer = Handle(handle)
    }

    func connect(host: String, port: Int, timeout: TimeInterval) throws {
        guard !host.isEmpty, !host.utf8.contains(0), (1...65_535).contains(port) else { throw URLError(.badURL) }
        try check(sf_session_socket_connect(peer.value, host, Int32(port), socketMilliseconds(timeout)))
    }

    func secure(host: String, port: Int, timeout: TimeInterval) throws {
        try check(sf_session_socket_secure(peer.value, host, Int32(port), socketMilliseconds(timeout)))
    }

    func read(maximum: Int, deadline: SocketDeadline) throws -> Data {
        let timeout = try deadline.remaining()
        var bytes = Data(count: min(maximum, 32 * 1024))
        let count = try bytes.withUnsafeMutableBytes { buffer in
            try check(sf_session_socket_read(peer.value, buffer.bindMemory(to: UInt8.self).baseAddress, Int32(buffer.count), timeout))
        }
        bytes.count = count
        return bytes
    }

    func write(_ data: Data, deadline: SocketDeadline) throws {
        try data.withUnsafeBytes { buffer in
            let bytes = buffer.bindMemory(to: UInt8.self)
            var written = 0
            while written < bytes.count {
                let count = try check(sf_session_socket_write(peer.value, bytes.baseAddress! + written,
                    Int32(min(32 * 1024, bytes.count - written)), deadline.remaining()))
                guard count > 0 else { throw URLError(.networkConnectionLost) }
                written += count
            }
        }
    }

    func halfClose(writing: Bool) throws {
        try check(sf_session_socket_half_close(peer.value, writing))
    }

    func cancel() { sf_session_socket_cancel(peer.value) }

    @discardableResult
    private func check(_ result: Int32) throws -> Int {
        guard result >= 0 else { throw URLError(URLError.Code(rawValue: Int(result)) ?? .unknown) }
        return Int(result)
    }
}

func socketMilliseconds(_ timeout: TimeInterval) -> Int32 {
    guard timeout.isFinite, timeout > 0 else { return 0 }
    return Int32(min(Double(Int32.max), max(1, timeout * 1000)))
}

struct SocketDeadline {
    private let end: DispatchTime?
    init(_ timeout: TimeInterval) {
        let milliseconds = socketMilliseconds(timeout)
        end = milliseconds > 0 ? .now() + .milliseconds(Int(milliseconds)) : nil
    }

    func remaining() throws -> Int32 {
        guard let end else { return 0 }
        let now = DispatchTime.now()
        guard now < end else { throw URLError(.timedOut) }
        return Int32(clamping: max(1, (end.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000))
    }
}
#endif
