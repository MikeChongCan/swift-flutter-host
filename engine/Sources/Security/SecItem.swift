import Foundation
import _SwiftUICore

public let kSecClass: CFString = "class"
public let kSecClassGenericPassword: CFString = "genp"
public let kSecClassInternetPassword: CFString = "inet"
public let kSecClassCertificate: CFString = "cert"
public let kSecClassKey: CFString = "keys"
public let kSecClassIdentity: CFString = "idnt"

public let kSecAttrAccount: CFString = "acct"
public let kSecAttrService: CFString = "svce"
public let kSecAttrAccessible: CFString = "pdmn"
public let kSecAttrAccessibleWhenUnlocked: CFString = "unlocked"
public let kSecAttrAccessibleWhenUnlockedThisDeviceOnly: CFString = "unlocked-local"
public let kSecAttrAccessibleAfterFirstUnlock: CFString = "boot-unlocked"
public let kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly: CFString = "boot-unlocked-local"
public let kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly: CFString = "passcode-local"
public let kSecAttrAccessibleAlways: CFString = "always"
public let kSecAttrAccessibleAlwaysThisDeviceOnly: CFString = "always-local"
public let kSecAttrAccessGroup: CFString = "agrp"
public let kSecAttrAccessControl: CFString = "accc"
public let kSecAttrSynchronizable: CFString = "sync"
public let kSecAttrSynchronizableAny: CFString = "syna"
public let kSecAttrLabel: CFString = "labl"
public let kSecUseDataProtectionKeychain: CFString = "u_DataProtectionKeychain"

public let kSecValueData: CFString = "v_Data"
public let kSecMatchLimit: CFString = "m_Limit"
public let kSecMatchLimitOne: CFString = "m_LimitOne"
public let kSecMatchLimitAll: CFString = "m_LimitAll"
public let kSecReturnAttributes: CFString = "r_Attributes"
public let kSecReturnData: CFString = "r_Data"
public let kSecReturnRef: CFString = "r_Ref"
public let kSecReturnPersistentRef: CFString = "r_PersistentRef"

// Used in Security queries in code that imports only Foundation and Security.
// Support both typed Bool arguments and explicit unwraps of the imported constants.
public let kCFBooleanTrue: Bool! = true
public let kCFBooleanFalse: Bool! = false

@discardableResult
public func SecItemAdd(_ attributes: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
    result?.pointee = nil
    do throws(SecurityFailure) {
        let item = try PasswordFilter(attributes, operation: .add)
        guard let data = attributes[kSecValueData] as? Data else { return errSecParam }
        let returning = try Returning(attributes, hasResult: result != nil)
        var answer = try AndroidSecurity.call(.add, flags: returning.flags, fields: item.fields + [data])
        result?.pointee = try returning.read(&answer)
        return errSecSuccess
    } catch { return error.status }
}

@discardableResult
public func SecItemCopyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
    result?.pointee = nil
    do throws(SecurityFailure) {
        let matching = try PasswordFilter(query, operation: .copy)
        let returning = try Returning(query, hasResult: result != nil)
        var answer = try AndroidSecurity.call(.copy, flags: returning.flags, fields: matching.fields)
        result?.pointee = try returning.read(&answer)
        return errSecSuccess
    } catch { return error.status }
}

@discardableResult
public func SecItemUpdate(_ query: CFDictionary, _ attributesToUpdate: CFDictionary) -> OSStatus {
    do throws(SecurityFailure) {
        let matching = try PasswordFilter(query, operation: .update)
        let updated = try PasswordFilter(attributesToUpdate, operation: .update, changes: true)
        let data = attributesToUpdate[kSecValueData] as? Data
        if attributesToUpdate[kSecValueData] != nil && data == nil { return errSecParam }
        guard data != nil || updated.fields.contains(where: { $0 != nil }) else { return errSecParam }
        _ = try AndroidSecurity.call(.update, fields: matching.fields + updated.fields + [data])
        return errSecSuccess
    } catch { return error.status }
}

@discardableResult
public func SecItemDelete(_ query: CFDictionary) -> OSStatus {
    do throws(SecurityFailure) {
        let matching = try PasswordFilter(query, operation: .delete)
        _ = try AndroidSecurity.call(.delete, fields: matching.fields)
        return errSecSuccess
    } catch { return error.status }
}

private struct PasswordFilter {
    let fields: [Data?]

    init(_ input: CFDictionary, operation: AndroidSecurity.Operation, changes: Bool = false) throws(SecurityFailure) {
        var allowed: Set<String> = [kSecAttrAccount, kSecAttrService, kSecAttrAccessible, kSecAttrAccessGroup,
                                    kSecAttrSynchronizable]
        if !changes {
            guard let kind = input[kSecClass] as? String else { throw .invalid }
            guard kind == kSecClassGenericPassword else {
                throw SecurityFailure.unsupported("Keychain: only kSecClassGenericPassword is supported")
            }
            allowed.formUnion([kSecClass, kSecUseDataProtectionKeychain])
        }
        if operation == .add || changes { allowed.insert(kSecValueData) }
        if operation == .add || operation == .copy {
            allowed.formUnion([kSecReturnAttributes, kSecReturnData, kSecReturnRef, kSecReturnPersistentRef])
        }
        if operation == .copy { allowed.insert(kSecMatchLimit) }
        for (key, requirement) in [(kSecAttrLabel, "kSecAttrLabel"), (kSecAttrAccessControl, "kSecAttrAccessControl")] {
            if input[key] != nil { throw SecurityFailure.unsupported("Keychain: \(requirement)") }
        }
        guard input.keys.allSatisfy(allowed.contains) else {
            throw SecurityFailure.unsupported("Keychain: unsupported item attribute or query option")
        }

        if let group = input[kSecAttrAccessGroup] {
            guard group is String else { throw .invalid }
            UnsupportedNotes.shared.add("Keychain: kSecAttrAccessGroup is ignored on Android")
        }
        if let synchronizable = input[kSecAttrSynchronizable] {
            if (synchronizable as? String) == kSecAttrSynchronizableAny || (synchronizable as? Bool) == true {
                throw SecurityFailure.unsupported("Keychain: kSecAttrSynchronizable")
            }
            guard synchronizable is Bool else { throw .invalid }
        }
        if let dataProtection = input[kSecUseDataProtectionKeychain], !(dataProtection is Bool) { throw .invalid }

        if let value = input[kSecAttrAccessible] {
            guard let accessible = value as? String else { throw .invalid }
            guard [kSecAttrAccessibleWhenUnlocked, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                   kSecAttrAccessibleAfterFirstUnlock, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly].contains(accessible) else {
                throw SecurityFailure.unsupported("Keychain: this kSecAttrAccessible policy is unavailable on Android")
            }
        }
        fields = try [kSecAttrService, kSecAttrAccount, kSecAttrAccessible].map { (key) throws(SecurityFailure) -> Data? in
            guard let value = input[key] else { return nil }
            guard let value = value as? String else { throw .invalid }
            return Data(value.utf8)
        }
    }
}

private struct Returning {
    let attributes: Bool
    let data: Bool
    let all: Bool

    init(_ input: CFDictionary, hasResult: Bool) throws(SecurityFailure) {
        let wantsData = try Self.flag(kSecReturnData, in: input)
        let wantsAttributes = try Self.flag(kSecReturnAttributes, in: input)
        let wantsRef = try Self.flag(kSecReturnRef, in: input)
        let wantsPersistentRef = try Self.flag(kSecReturnPersistentRef, in: input)
        if wantsRef || wantsPersistentRef {
            throw SecurityFailure.unsupported("Keychain: kSecReturnRef and kSecReturnPersistentRef")
        }
        if let limit = input[kSecMatchLimit] {
            guard let limit = limit as? String, limit == kSecMatchLimitOne || limit == kSecMatchLimitAll else { throw .invalid }
            all = limit == kSecMatchLimitAll
        } else {
            all = false
        }
        if all && wantsData { throw .invalid }
        data = wantsData && hasResult
        attributes = wantsAttributes && hasResult
    }

    var flags: Int32 { (data ? 1 : 0) | (attributes ? 2 : 0) | (all ? 4 : 0) }

    private static func flag(_ key: String, in input: CFDictionary) throws(SecurityFailure) -> Bool {
        guard let value = input[key] else { return false }
        guard let value = value as? Bool else { throw .invalid }
        return value
    }

    func read(_ reply: inout SecurityWire) throws(SecurityFailure) -> CFTypeRef? {
        guard data || attributes else { return nil }
        if all {
            var items: [CFDictionary] = []
            while !reply.isAtEnd { items.append(try readAttributes(&reply)) }
            return items
        }
        let result: CFTypeRef = if attributes { try readAttributes(&reply) } else { try reply.readField() }
        guard reply.isAtEnd else { throw .malformedReply }
        return result
    }

    private func readAttributes(_ reply: inout SecurityWire) throws(SecurityFailure) -> CFDictionary {
        var result: CFDictionary = [kSecClass: kSecClassGenericPassword,
                                    kSecAttrService: try reply.readString(),
                                    kSecAttrAccount: try reply.readString(),
                                    kSecAttrAccessible: try reply.readString(),
                                    kSecAttrSynchronizable: false]
        if data { result[kSecValueData] = try reply.readField() }
        return result
    }
}
