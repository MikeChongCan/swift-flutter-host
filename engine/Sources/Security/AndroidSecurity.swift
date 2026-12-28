import CoreFoundation
import CSecurityAndroid
import Foundation
import _SwiftUICore

// CoreFoundation on Android has no Darwin collection/string bridging. These aliases keep the
// Security dictionary casts usable in files that import Foundation and Security.
public typealias CFDictionary = [String: Any]
public typealias CFString = String
public typealias CFData = Data
public typealias CFTypeRef = Any
public typealias CFError = CoreFoundation.CFError
public typealias OSStatus = Int32

public let errSecSuccess: OSStatus = 0
public let errSecUnimplemented: OSStatus = -4
public let errSecParam: OSStatus = -50
public let errSecAllocate: OSStatus = -108
public let errSecNotAvailable: OSStatus = -25291
public let errSecAuthFailed: OSStatus = -25293
public let errSecDuplicateItem: OSStatus = -25299
public let errSecItemNotFound: OSStatus = -25300
public let errSecInteractionNotAllowed: OSStatus = -25308
public let errSecDecode: OSStatus = -26275

struct SecurityFailure: Error {
    let status: OSStatus

    static let invalid = Self(status: errSecParam)
    static let malformedReply = Self(status: errSecDecode)

    static func unsupported(_ requirement: String) -> Self {
        UnsupportedNotes.shared.add(requirement)
        return Self(status: errSecUnimplemented)
    }

    var cfError: Unmanaged<CFError>? {
        let domain = CFStringCreateWithCString(nil, "NSOSStatusErrorDomain", CFStringBuiltInEncodings.UTF8.rawValue)
        guard let error = CFErrorCreate(nil, domain, CFIndex(status), nil) else { return nil }
        return .passRetained(error)
    }
}

enum AndroidSecurity {
    enum Operation: Int32 {
        case add = 1, copy, update, delete, importKey, verify
    }

    static func call(_ operation: Operation, flags: Int32 = 0, fields: [Data?]) throws(SecurityFailure) -> SecurityWire {
        var request = SecurityWire()
        for field in fields { try request.append(field) }
        var reply: UnsafeMutablePointer<UInt8>?
        var replyCount = 0
        let succeeded = request.bytes.withUnsafeBytes { bytes in
            sf_security_call(operation.rawValue, flags, bytes.bindMemory(to: UInt8.self).baseAddress,
                             bytes.count, &reply, &replyCount)
        }
        guard succeeded, let reply else {
            UnsupportedNotes.shared.add("Security: Android host bridge unavailable")
            throw SecurityFailure(status: errSecNotAvailable)
        }
        var answer = SecurityWire(bytes: Data(bytesNoCopy: reply, count: replyCount, deallocator: .free))
        let status = try answer.readInt()
        guard status == errSecSuccess else { throw SecurityFailure(status: status) }
        return answer
    }
}

// Length-prefixed JNI fields. -1 is absent, while 0 is an empty field.
struct SecurityWire {
    var bytes = Data()
    private var offset = 0
    var isAtEnd: Bool { offset == bytes.count }

    init(bytes: Data = Data()) { self.bytes = bytes }

    mutating func append(_ field: Data?) throws(SecurityFailure) {
        guard let length = Int32(exactly: field?.count ?? -1) else { throw .invalid }
        var bigEndian = length.bigEndian
        withUnsafeBytes(of: &bigEndian) { bytes.append(contentsOf: $0) }
        if let field { bytes.append(field) }
    }

    mutating func readInt() throws(SecurityFailure) -> Int32 {
        guard bytes.count - offset >= MemoryLayout<Int32>.size else { throw .malformedReply }
        let raw = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int32.self) }
        offset += MemoryLayout<Int32>.size
        return Int32(bigEndian: raw)
    }

    mutating func readField() throws(SecurityFailure) -> Data {
        let count = Int(try readInt())
        guard count >= 0, count <= bytes.count - offset else { throw .malformedReply }
        let end = offset + count
        let field = bytes.subdata(in: offset..<end)
        offset = end
        return field
    }

    mutating func readString() throws(SecurityFailure) -> String {
        guard let value = String(data: try readField(), encoding: .utf8) else { throw .malformedReply }
        return value
    }
}

public final class SecRandom: Sendable { private init() {} }
public let kSecRandomDefault: SecRandom? = nil

@discardableResult
public func SecRandomCopyBytes(_ random: SecRandom?, _ count: Int, _ bytes: UnsafeMutableRawPointer?) -> OSStatus {
    guard count >= 0 else { return errSecParam }
    guard count != 0 else { return errSecSuccess }
    guard let bytes else { return errSecParam }
    return sf_security_random(bytes.assumingMemoryBound(to: UInt8.self), count) ? errSecSuccess : errSecNotAvailable
}
