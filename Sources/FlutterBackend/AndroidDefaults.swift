#if os(Android) || FOUNDATION_DEFAULTS_TEST
import CoreFoundation
import Foundation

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

    // The static SDK can box Swift arrays as __SwiftValue, which its
    // property-list copier rejects. Build native containers at every level.
    private static func defaultsStorageValue(_ value: Any) -> Any {
        if let values = value as? [Any] {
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
        if let values = value as? [String: Any] {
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
        return value
    }

    private func postChange() {
        // Foundation already posts for persistent domain changes.
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: self)
    }
}
#endif
