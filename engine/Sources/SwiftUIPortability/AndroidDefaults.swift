#if (os(Android) && SWIFTUI_STATIC_RUNTIME) || FOUNDATION_DEFAULTS_TEST
import CoreFoundation
import Foundation

@_silgen_name("swiftui_defaults_lock")
private func lockDefaults() -> Int32

@_silgen_name("swiftui_defaults_unlock")
private func unlockDefaults(_ fd: Int32)

extension UserDefaults {
    // The static Foundation vtable refers to these bodies. Typed setters
    // delegate to the object setter, except for a nil URL in the pinned SDK.
    @_silgen_name("__real_$s10Foundation12UserDefaultsC3set_6forKeyyypSg_SStF")
    private func foundationSet(_ value: Any?, forKey key: String)

    @_silgen_name("__wrap_$s10Foundation12UserDefaultsC3set_6forKeyyypSg_SStF")
    func androidSet(_ value: Any?, forKey key: String) {
        foundationSet(value.map(Self.defaultsStorageValue), forKey: key)
        postChange()
    }

    @_silgen_name("__real_$s10Foundation12UserDefaultsC12removeObject6forKeyySS_tF")
    private func foundationRemoveObject(forKey key: String)

    @_silgen_name("__wrap_$s10Foundation12UserDefaultsC12removeObject6forKeyySS_tF")
    func androidRemoveObject(forKey key: String) {
        foundationRemoveObject(forKey: key)
        postChange()
    }

    @_silgen_name("__real_$s10Foundation12UserDefaultsC3set_6forKeyy0A10Essentials3URLVSg_SStF")
    private func foundationSetURL(_ value: URL?, forKey key: String)

    @_silgen_name("__wrap_$s10Foundation12UserDefaultsC3set_6forKeyy0A10Essentials3URLVSg_SStF")
    func androidSetURL(_ value: URL?, forKey key: String) {
        // An untyped set(nil, forKey:) selects this overload too. Foundation
        // calls the same overload again on nil and never reaches the store.
        guard let value else { return removeObject(forKey: key) }
        foundationSetURL(value, forKey: key)
    }

    // The SDK replaces a domain by calling the individual setters. Each
    // setter must flush before returning, so that would publish the empty
    // domain first. Submit one change including removals and flush it once.
    @_silgen_name("__wrap_$s10Foundation12UserDefaultsC19setPersistentDomain_7forNameySDySSypG_SStF")
    func androidSetPersistentDomain(_ domain: [String: Any], forName name: String) {
        let application = unsafeBitCast(name as NSString, to: CoreFoundation.CFString.self)
        let values = Self.defaultsDictionary(domain)
        let fd = lockDefaults()
        guard fd >= 0 else {
            NSLog("Cannot lock UserDefaults for domain replacement")
            return
        }
        // Reload before computing the difference. A second writer may have
        // replaced the entire domain since this process last read it.
        guard CFPreferencesAppSynchronize(application) else {
            unlockDefaults(fd)
            return
        }
        let previous = persistentDomain(forName: name) ?? [:]
        let removed = previous.keys.filter { domain[$0] == nil }
        CFPreferencesSetMultiple(values, Self.defaultsArray(removed),
                                 application, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        _ = CFPreferencesAppSynchronize(application)
        unlockDefaults(fd)
        postChange()
    }

    @_silgen_name("__wrap_$s10Foundation12UserDefaultsC22removePersistentDomain7forNameySS_tF")
    func androidRemovePersistentDomain(forName name: String) {
        androidSetPersistentDomain([:], forName: name)
    }

    // The static SDK can box Swift arrays as __SwiftValue, which its
    // property-list copier rejects. Build native containers at every level.
    private static func defaultsStorageValue(_ value: Any) -> Any {
        if let values = value as? [Any] { return defaultsArray(values) }
        if let values = value as? [String: Any] { return defaultsDictionary(values) }
        return value
    }

    private static func defaultsArray(_ values: [Any]) -> CoreFoundation.CFArray {
        var callbacks = kCFTypeArrayCallBacks
        let array = CFArrayCreateMutable(nil, values.count, &callbacks)!
        for value in values {
            let object = defaultsStorageValue(value) as AnyObject
            withExtendedLifetime(object) {
                CFArrayAppendValue(array, Unmanaged.passUnretained(object).toOpaque())
            }
        }
        return array
    }

    private static func defaultsDictionary(_ values: [String: Any]) -> CoreFoundation.CFDictionary {
        var keys = kCFTypeDictionaryKeyCallBacks
        var callbacks = kCFTypeDictionaryValueCallBacks
        let dictionary = CFDictionaryCreateMutable(nil, values.count, &keys, &callbacks)!
        for (key, value) in values {
            let key = key as NSString
            let object = defaultsStorageValue(value) as AnyObject
            withExtendedLifetime((key, object)) {
                CFDictionarySetValue(
                    dictionary,
                    Unmanaged.passUnretained(key).toOpaque(),
                    Unmanaged.passUnretained(object).toOpaque()
                )
            }
        }
        return dictionary
    }

    private func postChange() {
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: self)
    }
}
#endif
