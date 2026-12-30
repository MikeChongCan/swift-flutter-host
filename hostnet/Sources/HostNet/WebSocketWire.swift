#if canImport(FoundationNetworking) && !os(Windows)
import CHostNet
import Foundation
import FoundationNetworking

enum WebSocketOpcode: UInt8 {
    case continuation = 0, text = 1, binary = 2, close = 8, ping = 9, pong = 10
    var isControl: Bool { rawValue >= 8 }
}

struct WebSocketWireFailure: Error {
    let code: Int
    let error: URLError
    init(_ code: Int = 1002, error: URLError.Code = .badServerResponse) {
        self.code = code
        self.error = URLError(error)
    }
}

func webSocketRandomBytes(_ count: Int) -> Data {
    var generator = SystemRandomNumberGenerator()
    return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
}

/// Used by the receive queue alone after the upgrade.
struct WebSocketReader {
    let socket: SessionSocket
    private var pending = Data()

    init(socket: SessionSocket) { self.socket = socket }

    mutating func upgrade(_ request: URLRequest, protocols: [String], timeout: TimeInterval) throws
        -> (HTTPURLResponse, String?) {
        guard let url = request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let name = parts.percentEncodedHost, let host = parts.host, let scheme = parts.scheme?.lowercased(),
              (scheme == "ws" || scheme == "wss"), parts.user == nil, parts.password == nil,
              parts.fragment == nil, request.httpMethod == nil || request.httpMethod == "GET",
              request.httpBody == nil, request.httpBodyStream == nil else { throw URLError(.badURL) }
        let secure = scheme == "wss"
        let hostName = host.hasPrefix("[") ? String(host.dropFirst().dropLast()) : host
        let port = parts.port ?? (secure ? 443 : 80)
        guard secure || sf_session_socket_cleartext(hostName) else { throw URLError(.appTransportSecurityRequiresSecureConnection) }
        var target = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        if let query = parts.percentEncodedQuery { target += "?" + query }
        let key = webSocketRandomBytes(16).base64EncodedString()
        var headers = "GET \(target) HTTP/1.1\r\nHost: \(name)"
        if parts.port != nil { headers += ":\(port)" }
        headers += "\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: \(key)\r\n"
        var offered = protocols
        if offered.isEmpty, let userProtocols = request.value(forHTTPHeaderField: "Sec-WebSocket-Protocol") {
            offered = userProtocols.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        guard offered.allSatisfy(Self.isToken), Set(offered).count == offered.count else { throw URLError(.badURL) }
        if !offered.isEmpty { headers += "Sec-WebSocket-Protocol: \(offered.joined(separator: ", "))\r\n" }
        for (name, value) in request.allHTTPHeaderFields ?? [:] {
            let field = name.lowercased()
            if ["host", "connection", "upgrade", "content-length", "transfer-encoding", "proxy-authorization"].contains(field)
                || field.hasPrefix("sec-websocket-") { continue }
            guard Self.isToken(name), value.utf8.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 != 127) }) else {
                throw URLError(.badURL)
            }
            headers += "\(name): \(value)\r\n"
        }
        guard headers.utf8.count <= 32 * 1024 else { throw URLError(.badURL) }
        try socket.connect(host: hostName, port: port, timeout: timeout)
        if secure { try socket.secure(host: hostName, port: port, timeout: timeout) }
        let deadline = SocketDeadline(timeout)
        try socket.write(Data((headers + "\r\n").utf8), deadline: deadline)
        let raw = try receiveHeaders(deadline)
        let lines = raw.components(separatedBy: "\r\n")
        let statusLine = lines.first?.split(separator: " ") ?? []
        guard statusLine.count >= 2, statusLine[0] == "HTTP/1.1", let status = Int(statusLine[1]) else {
            throw URLError(.badServerResponse)
        }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else { throw URLError(.badServerResponse) }
            let name = String(line[..<separator]).lowercased()
            guard Self.isToken(name) else { throw URLError(.badServerResponse) }
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            if let existing = fields[name] { fields[name] = existing + ", " + value }
            else { fields[name] = value }
        }
        let selected = fields["sec-websocket-protocol"]
        guard status == 101,
              Self.tokens(fields["connection"]).contains("upgrade"),
              Self.tokens(fields["upgrade"]).contains("websocket"),
              fields["sec-websocket-accept"] == Self.accept(key),
              fields["sec-websocket-extensions"] == nil,
              selected == nil || offered.contains(selected!),
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields) else {
            throw URLError((300...399).contains(status) ? .httpTooManyRedirects : .badServerResponse)
        }
        return (response, selected)
    }

    private mutating func receiveHeaders(_ deadline: SocketDeadline) throws -> String {
        let separator = Data([13, 10, 13, 10])
        let limit = 32 * 1024
        while pending.count < limit {
            let part = try socket.read(maximum: min(4 * 1024, limit - pending.count), deadline: deadline)
            guard !part.isEmpty else { throw URLError(.networkConnectionLost) }
            pending.append(part)
            if let range = pending.range(of: separator) {
                // The HTTP upgrade fields and their syntax use ASCII.
                let lines = String(decoding: pending[..<range.lowerBound], as: UTF8.self)
                pending = Data(pending[range.upperBound...])
                return lines
            }
        }
        throw URLError(.badServerResponse)
    }

    private static func accept(_ key: String) -> String {
        let data = Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8)
        var digest = Data(count: 20)
        digest.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { bytes in
                sf_session_socket_sha1(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                                       destination.bindMemory(to: UInt8.self).baseAddress)
            }
        }
        return digest.base64EncodedString()
    }

    private static func tokens(_ value: String?) -> [String] {
        value?.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
    }

    private static func isToken(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || "!#$%&'*+-.^_`|~".utf8.contains($0)
        }
    }

    mutating func frame(maximum: Int) throws -> (WebSocketOpcode, Bool, Data) {
        let header = Array(try take(2))
        guard header[0] & 0x70 == 0, header[1] & 0x80 == 0,
              let operation = WebSocketOpcode(rawValue: header[0] & 0x0F) else { throw WebSocketWireFailure() }
        let final = header[0] & 0x80 != 0
        let marker = Int(header[1] & 0x7F)
        if operation.isControl && (!final || marker > 125) { throw WebSocketWireFailure() }
        var count = UInt64(marker)
        if marker == 126 || marker == 127 {
            count = try take(marker == 126 ? 2 : 8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard (marker == 126 && count >= 126) || (marker == 127 && count > 65_535 && count <= UInt64(Int64.max)) else {
                throw WebSocketWireFailure()
            }
        }
        if !operation.isControl && count > UInt64(maximum) { throw WebSocketWireFailure(1009, error: .dataLengthExceedsMaximum) }
        return (operation, final, try take(Int(count)))
    }

    private mutating func take(_ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        while pending.count < count {
            let part = try socket.read(maximum: 32 * 1024, deadline: SocketDeadline(0))
            guard !part.isEmpty else { throw URLError(.networkConnectionLost) }
            pending.append(part)
        }
        let result = Data(pending.prefix(count))
        pending = Data(pending.dropFirst(count))
        return result
    }
}

func webSocketClientFrame(_ operation: WebSocketOpcode, payload: Data) -> Data {
    var result = Data([0x80 | operation.rawValue])
    let length = UInt64(payload.count)
    if length < 126 {
        result.append(0x80 | UInt8(length))
    } else if length <= 65_535 {
        result.append(contentsOf: [0xFE, UInt8(length >> 8), UInt8(truncatingIfNeeded: length)])
    } else {
        result.append(0xFF)
        for shift in stride(from: 56, through: 0, by: -8) { result.append(UInt8(truncatingIfNeeded: length >> shift)) }
    }
    let mask = Array(webSocketRandomBytes(4))
    result.append(contentsOf: mask)
    let masked = payload.enumerated().map { $0.element ^ mask[$0.offset & 3] }
    result.append(contentsOf: masked)
    return result
}

func webSocketCloseCodePermitted(_ code: Int) -> Bool {
    (1000...1014).contains(code) && !(1004...1006).contains(code) || (3000...4999).contains(code)
}
#endif
