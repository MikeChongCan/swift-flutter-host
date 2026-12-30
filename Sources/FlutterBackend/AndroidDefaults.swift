#if os(Android) || FOUNDATION_DEFAULTS_TEST
import Foundation

extension UserDefaults {
    // The static Foundation vtable refers to these bodies. Each typed setter
    // delegates to the object setter, so wrap just this setter and key removal.
    @_silgen_name("__real_$s10Foundation12UserDefaultsC3set_6forKeyyypSg_SStF")
    private func foundationSet(_ value: Any?, forKey key: String)

    @_silgen_name("__wrap_$s10Foundation12UserDefaultsC3set_6forKeyyypSg_SStF")
    func androidSet(_ value: Any?, forKey key: String) {
        foundationSet(value, forKey: key)
        postChange()
    }

    @_silgen_name("__real_$s10Foundation12UserDefaultsC12removeObject6forKeyySS_tF")
    private func foundationRemoveObject(forKey key: String)

    @_silgen_name("__wrap_$s10Foundation12UserDefaultsC12removeObject6forKeyySS_tF")
    func androidRemoveObject(forKey key: String) {
        foundationRemoveObject(forKey: key)
        postChange()
    }

    private func postChange() {
        // Foundation already posts for persistent domain changes.
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: self)
    }
}
#endif
