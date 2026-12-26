#if os(Android)
import Android
import Foundation

/// Called by the plugin after loading the library, before Dart starts the app.
/// As in AndroidAppRunner.prepareProcess, load the main bundle before setting
/// CoreFoundation's home override. Otherwise it also changes bundle discovery.
@_cdecl("sf_prepare_home")
public func prepareAndroidHome() {
    _ = Bundle.main.bundleURL
    guard let home = getenv("HOME"), setenv("CFFIXED_USER_HOME", home, 1) == 0 else {
        fatalError("Cannot set the app's private Foundation home")
    }
}
#endif
