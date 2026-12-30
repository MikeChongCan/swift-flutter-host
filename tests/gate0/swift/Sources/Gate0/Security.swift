#if os(Android)
import CHost
import Foundation
import Security

/// Run the same scene again after a force-stop to check that the marked item reopens.
func checkKeychain() {
    var passed = 0
    var total = 0
    func check(_ name: String, _ condition: Bool, _ detail: String = "") {
        total += 1
        if condition { passed += 1 }
        sf_log("GATE keychain \(name) \(condition ? "PASS" : "FAIL") \(detail)")
    }

    let service = "gate-security-\(UUID().uuidString)"
    let original = Data([0, 19, 128, 255])
    let updated = Data([17, 34, 0, 255])
    let access = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let selector: [String: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                   kSecUseDataProtectionKeychain: true]
    var first = selector
    first[kSecAttrAccount] = "a\u{0}é🦊"
    var second = selector
    second[kSecAttrAccount] = "b"
    defer { SecItemDelete(selector as CFDictionary) }

    let enabled: Bool = kCFBooleanTrue
    check("query-booleans", enabled && kCFBooleanTrue! && !kCFBooleanFalse!)

    var insertion = first
    insertion[kSecAttrAccessible] = access
    insertion[kSecAttrAccessGroup] = "gate.group"
    insertion[kSecAttrSynchronizable] = kCFBooleanFalse
    insertion[kSecValueData] = original
    check("add", SecItemAdd(insertion as CFDictionary, nil) == errSecSuccess)
    check("duplicate", SecItemAdd(insertion as CFDictionary, nil) == errSecDuplicateItem)

    var secondInsertion = second
    secondInsertion[kSecAttrAccessible] = access
    secondInsertion[kSecValueData] = Data()
    check("add-empty", SecItemAdd(secondInsertion as CFDictionary, nil) == errSecSuccess)

    var result: CFTypeRef?
    var copy = first
    copy[kSecReturnData] = kCFBooleanTrue!
    copy[kSecMatchLimit] = kSecMatchLimitOne
    let copied = SecItemCopyMatching(copy as CFDictionary, &result)
    check("copy-data", copied == errSecSuccess && result as? Data == original)

    var copyEmpty = second
    copyEmpty[kSecReturnData] = true
    let empty = SecItemCopyMatching(copyEmpty as CFDictionary, &result)
    check("copy-empty", empty == errSecSuccess && result as? Data == Data())

    var all = selector
    all[kSecReturnAttributes] = true
    all[kSecMatchLimit] = kSecMatchLimitAll
    let listed = SecItemCopyMatching(all as CFDictionary, &result)
    let records = result as? [[String: Any]] ?? []
    let accounts = records.compactMap { $0[kSecAttrAccount] as? String }
    check("enumerate", listed == errSecSuccess && accounts.sorted() == ["a\u{0}é🦊", "b"]
          && records.allSatisfy { $0[kSecAttrAccessible] as? String == access && $0[kSecValueData] == nil })

    let duplicate = SecItemUpdate(first as CFDictionary, [kSecAttrAccount: "b", kSecValueData: updated] as CFDictionary)
    let afterDuplicate = SecItemCopyMatching(copy as CFDictionary, &result)
    check("update-collision", duplicate == errSecDuplicateItem && afterDuplicate == errSecSuccess && result as? Data == original)
    let changed = SecItemUpdate(first as CFDictionary, [kSecValueData: updated] as CFDictionary)
    copy[kSecReturnAttributes] = true
    let joined = SecItemCopyMatching(copy as CFDictionary, &result)
    let joinedItem = result as? [String: Any]
    check("update-and-copy", changed == errSecSuccess && joined == errSecSuccess
          && joinedItem?[kSecValueData] as? Data == updated && joinedItem?[kSecAttrService] as? String == service)

    var unsupported = insertion
    unsupported[kSecAttrAccessible] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
    check("protection-refused", SecItemAdd(unsupported as CFDictionary, nil) == errSecUnimplemented)
    check("delete-service", SecItemDelete(selector as CFDictionary) == errSecSuccess)
    let missing = SecItemCopyMatching(copy as CFDictionary, &result)
    check("missing", missing == errSecItemNotFound && result == nil
          && SecItemUpdate(first as CFDictionary, [kSecValueData: updated]) == errSecItemNotFound
          && SecItemDelete(selector as CFDictionary) == errSecItemNotFound)

    var marker: [String: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "gate-security-persistence",
                                 kSecAttrAccount: "marker", kSecAttrAccessible: access]
    var readMarker = marker
    readMarker[kSecReturnData] = true
    let status = SecItemCopyMatching(readMarker as CFDictionary, &result)
    if status == errSecItemNotFound {
        marker[kSecValueData] = original
        let added = SecItemAdd(marker as CFDictionary, nil)
        let recovered = SecItemCopyMatching(readMarker as CFDictionary, &result)
        check("persistence", added == errSecSuccess && recovered == errSecSuccess && result as? Data == original, "created")
    } else {
        check("persistence", status == errSecSuccess && result as? Data == original, "reopened")
    }

    var randomA = [UInt8](repeating: 0, count: 32)
    var randomB = randomA
    let randomStatusA = randomA.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress) }
    let randomStatusB = randomB.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress) }
    check("random", randomStatusA == errSecSuccess && randomStatusB == errSecSuccess && randomA != randomB
          && SecRandomCopyBytes(kSecRandomDefault, 0, nil) == errSecSuccess)

    for (name, type, algorithm, external, signature) in verificationFixtures {
        let attributes: [String: Any] = [kSecAttrKeyType: type, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        var error: Unmanaged<CFError>?
        let key = SecKeyCreateWithData(external as CFData, attributes as CFDictionary, &error)
        let imported = key != nil && error == nil
        _ = error?.takeRetainedValue()
        error = nil
        check("\(name)-import", imported)
        let message = Data("Security bridge verification fixture".utf8)
        let verified = key.map { SecKeyVerifySignature($0, algorithm, message as CFData, signature as CFData, &error) }
        let valid = verified == true && error == nil
        _ = error?.takeRetainedValue()
        error = nil
        check("\(name)-verify", valid)
        let failed = key.map { SecKeyVerifySignature($0, algorithm, message + Data([0]), signature, &error) }
        let rejected = failed == false && error != nil
        _ = error?.takeRetainedValue()
        check("\(name)-reject", rejected)
    }

    sf_log("GATE keychain DONE \(passed)/\(total)")
}

// Synthetic public keys and signatures over the test message. No private material is retained.
private let verificationFixtures: [(String, CFString, SecKeyAlgorithm, Data, Data)] = [
    (
        "p256", kSecAttrKeyTypeECSECPrimeRandom, .ecdsaSignatureMessageX962SHA256,
        Data(base64Encoded: "BKnCewjDTiv+s/kt845EvT6MH1Fn8GYE+RszIQBy2KOTf0TVc8Z1cC8bT3LVrV6O093fkAuCY5UlXsvFc+9EtIs=")!,
        Data(base64Encoded: "MEYCIQC9JDj28s2Cxl20i/J/+pxEy/wP2BxT5YFJOft215415AIhAMrQAOSGeV8JhoPvZ3IxNoWkfHpUg1D+w3aP/UuxfoxT")!
    ),
    (
        "rsa", kSecAttrKeyTypeRSA, .rsaSignatureMessagePKCS1v15SHA256,
        Data(base64Encoded: "MIIBCgKCAQEA6njFoDddYu44K81HiR60BD3/EfZBbW6MhsgpgRRv6pT0il4lkypqEjVPDRoN7W1E13wXI5Z/uCoIX8SUfq/1ijqgUkP4OVmE9O/kBzU35Rkww5/wBteSU9fCfpHC+ZLWJNPdI4msDt/9duimYs9RB5hd0Ts0suc3aJiS9bUafgXXenjXKUs7M/jqFlhW135YOioXBbgEfUe7yBAPLZZ7Dh+TUrEtnLacJLo32ZDpActbtJt47fyhyKYyBr0iFRUW1ezaq3rylKpxMrYwMeWDAFdYEr8kHUmsKIU4VnS5Pk0fhLG4xoIt6DtCCNhdGfd2F2AGMFNGMOWhbB6YnSOjRQIDAQAB")!,
        Data(base64Encoded: "iSjVLGmD935BNfGoc4yvxubFUQct2UrEzrwEEwxoiWm5L2dA0COm0KzC42sKxUBNkSs1GYzr/HUKZGBVF07hwy/rO/tV3rdraYJGEvl9vqiw60fHk2G0T2GEoWR6tU/Env4oOLMVCDBKIt59Ymxw46vT+lsf/lpdi5qO49k15V08qdTZxxvMGnMOLaitcGjbdfAMLKpO4ahSfCaCogb/pIqIRs/NJ8AvBye9CQoh8qyHKapxl7HbBjy/y6wLOliVHHkUS0lb2WC0yO9RvPgLlZZt8ueKerCb3i6qcSffT0zTZAoMmzf8rex92XBXays47KDO5hqVYcKlljUpxhNncw==")!
    ),
]
#endif
