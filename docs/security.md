# Security on Android

Swift files that import `Security` can use generic-password Keychain items, secure random bytes and public-key verification from the Flutter host on Android. Add the Android `Security` package product to the targets that import it when building from source. The Android prebuilt archive includes the module. Apple builds continue to use Apple's Security framework.

## Generic passwords

`SecItemAdd`, `SecItemCopyMatching`, `SecItemUpdate` and `SecItemDelete` support `kSecClassGenericPassword`, identified by the pair `kSecAttrService` and `kSecAttrAccount`. An add without either identifier uses an empty string for that field. An omitted identifier in a query matches any value. Adding an existing pair returns `errSecDuplicateItem`. Updates can replace the value or change the identifiers and accessibility. A collision leaves the existing items intact. A query with no match returns `errSecItemNotFound`.

`kSecReturnData` returns `Data`. `kSecReturnAttributes` returns a dictionary, with `kSecValueData` included when both options are set. `kSecMatchLimitAll` can return an array of attributes for listing accounts. Use a separate single-item query for each password value. Calls are synchronous, so run them off the UI thread when performing storage work.

The store is private to an app and Android user. Android Keystore holds a non-exportable AES key. AES-GCM protects the saved attributes and values together. The store and its temporary file use Android's credential-encrypted `noBackupFilesDir`, which is excluded from Android backup. Writes replace the encrypted file atomically under a file lock. If the stored data cannot be authenticated or its encryption key is missing, the operation fails and preserves the file.

`kSecAttrAccessibleAfterFirstUnlock` and `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` are available after the Android user unlocks for the first time after boot. The default accessibility and the two `WhenUnlocked` values also check Android's current device lock state on each operation. The lock-state check runs in the bridge. Every item stays on this device. Other accessibility policies and access controls return `errSecUnimplemented` and report the unsupported option.

`kSecAttrAccessGroup` is ignored with a report. All calls in an app share one namespace, so use distinct service and account pairs for items that had distinct access groups on Apple platforms. `kSecUseDataProtectionKeychain` accepts either Boolean value. `kSecAttrSynchronizable` accepts `false`. Requests for synchronization or object references report themselves and return `errSecUnimplemented`. Unknown query options are refused before accessing the store.

The Android module exposes `kCFBooleanTrue` and `kCFBooleanFalse` as implicitly unwrapped Swift Booleans. Queries accept both typed values and explicit unwraps such as `kCFBooleanFalse!`.

The Android module gives `CFDictionary`, `CFString`, `CFData` and `CFTypeRef` Swift representations so existing `as CFDictionary`, `as CFString` and `as CFData` casts work in files that import Foundation and Security. Code that also imports CoreFoundation should qualify overlapping types, for example `Security.CFDictionary` for a Security query.

## Randomness and public keys

`SecRandomCopyBytes(kSecRandomDefault, ...)` fills the caller's buffer from the Android kernel's secure random source. `SecKeyCreateWithData` imports an uncompressed P-256 point in ANSI X9.63 format or an RSA public key in PKCS #1 DER format. `SecKeyVerifySignature` supports SHA-256 ECDSA with an X9.62 DER signature and SHA-256 RSA PKCS #1 v1.5 message signatures. Verification uses Android's Java security providers. Bad signatures return `false`. Private key generation and signing, certificate APIs and Keychain item classes other than generic passwords are outside this module. See the [HTTP documentation](http.md) for Android server trust.

## Check on a phone

With the Android gate0 APK installed and the phone unlocked, run:

```sh
adb shell am start -S -n dev.gate.gate0/.MainActivity --es cold services
```

Look for `GATE keychain DONE 19/19` in logcat. Repeat the same command to force a fresh process and look for `GATE keychain persistence PASS reopened`. A real phone is needed to verify Android Keystore, persistence across process restart, the device-lock policy and backup/restore behavior. In a debuggable APK, `adb shell run-as dev.gate.gate0 ls no_backup` can confirm the encrypted store's placement without reading item values. A device restore exercises the exclusion independently of the normal read and write checks.
