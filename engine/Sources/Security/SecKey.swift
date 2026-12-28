import Foundation

public let kSecAttrKeyType: CFString = "type"
public let kSecAttrKeyTypeECSECPrimeRandom: CFString = "ec-prime-random"
public let kSecAttrKeyTypeEC: CFString = kSecAttrKeyTypeECSECPrimeRandom
public let kSecAttrKeyTypeRSA: CFString = "rsa"
public let kSecAttrKeyClass: CFString = "kcls"
public let kSecAttrKeyClassPublic: CFString = "public"
public let kSecAttrKeyClassPrivate: CFString = "private"
public let kSecAttrKeyClassSymmetric: CFString = "symmetric"
public let kSecAttrKeySizeInBits: CFString = "bsiz"

public struct SecKeyAlgorithm: RawRepresentable, Equatable, Sendable {
    public let rawValue: CFString
    public init(rawValue: CFString) { self.rawValue = rawValue }

    public static let ecdsaSignatureMessageX962SHA256 = Self(rawValue: "ecdsa-message-x962-sha256")
    public static let rsaSignatureMessagePKCS1v15SHA256 = Self(rawValue: "rsa-message-pkcs1-v1-5-sha256")
}

public final class SecKey: Sendable {
    fileprivate enum Format: Int32 { case p256 = 1, rsa }
    fileprivate let format: Format
    fileprivate let representation: Data
    fileprivate let bitCount: Int32

    fileprivate init(format: Format, representation: Data, bitCount: Int32) {
        self.format = format
        self.representation = representation
        self.bitCount = bitCount
    }

    fileprivate var fields: [Data?] {
        var bits = bitCount.bigEndian
        return [representation, withUnsafeBytes(of: &bits) { Data($0) }]
    }
}

public func SecKeyCreateWithData(_ keyData: CFData, _ attributes: CFDictionary,
                                 _ errorOut: UnsafeMutablePointer<Unmanaged<CFError>?>?) -> SecKey? {
    errorOut?.pointee = nil
    do throws(SecurityFailure) {
        guard let type = attributes[kSecAttrKeyType] as? String,
              let keyClass = attributes[kSecAttrKeyClass] as? String else { throw SecurityFailure.invalid }
        guard keyClass == kSecAttrKeyClassPublic else {
            throw SecurityFailure.unsupported("SecKeyCreateWithData: only public keys are supported")
        }
        let format: SecKey.Format
        switch type {
        case kSecAttrKeyTypeECSECPrimeRandom: format = .p256
        case kSecAttrKeyTypeRSA: format = .rsa
        default: throw SecurityFailure.unsupported("SecKeyCreateWithData: unsupported kSecAttrKeyType")
        }
        let allowed: Set = [kSecAttrKeyType, kSecAttrKeyClass, kSecAttrKeySizeInBits]
        guard attributes.keys.allSatisfy(allowed.contains) else {
            throw SecurityFailure.unsupported("SecKeyCreateWithData: unsupported key attribute")
        }
        var bits: Int32 = 0
        if let size = attributes[kSecAttrKeySizeInBits] {
            guard let size = size as? Int, size > 0, let exact = Int32(exactly: size) else { throw SecurityFailure.invalid }
            bits = exact
        }
        if format == .p256 && bits != 0 && bits != 256 {
            throw SecurityFailure.unsupported("SecKeyCreateWithData: only P-256 EC keys are supported")
        }
        let key = SecKey(format: format, representation: keyData, bitCount: bits)
        _ = try AndroidSecurity.call(.importKey, flags: format.rawValue, fields: key.fields)
        return key
    } catch {
        errorOut?.pointee = error.cfError
    }
    return nil
}

public func SecKeyVerifySignature(_ key: SecKey, _ algorithm: SecKeyAlgorithm, _ signedData: CFData,
                                  _ signature: CFData, _ errorOut: UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Bool {
    errorOut?.pointee = nil
    let expected: SecKeyAlgorithm = key.format == .p256 ? .ecdsaSignatureMessageX962SHA256 : .rsaSignatureMessagePKCS1v15SHA256
    guard algorithm == expected else {
        let failure = SecurityFailure.unsupported("SecKeyVerifySignature: unsupported algorithm for the key")
        errorOut?.pointee = failure.cfError
        return false
    }
    do throws(SecurityFailure) {
        _ = try AndroidSecurity.call(.verify, flags: key.format.rawValue, fields: key.fields + [signedData, signature])
        return true
    } catch {
        errorOut?.pointee = error.cfError
        return false
    }
}
