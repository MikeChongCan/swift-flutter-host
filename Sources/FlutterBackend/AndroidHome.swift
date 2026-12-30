#if os(Android)
import Android
import Foundation
import _SwiftUICore

/// Called by the plugin after loading the library, before Dart starts the app.
/// As in AndroidAppRunner.prepareProcess, load the main bundle before setting
/// CoreFoundation's home override. Otherwise it also changes bundle discovery.
@_cdecl("sf_prepare_home")
public func prepareAndroidHome() {
    _ = Bundle.main.bundleURL
    guard let value = getenv("HOME") else { fatalError("Missing the app's private Foundation home") }
    let home = String(cString: value)
    guard home.hasPrefix("/"), home != "/", setenv("CFFIXED_USER_HOME", value, 1) == 0 else {
        fatalError("Cannot set the app's private Foundation home")
    }
    if let tag = getenv("SWIFT_HOST_LOCALE") {
        _AppLocale._setHostLocale(Locale(identifier: String(cString: tag)))
    }
    // The plugin supplies Context.filesDir. Keep Documents available on a fresh install,
    // as it is in the Android engine host.
    let documents = URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Documents", isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    } catch {
        HostLog.write("error: Cannot create the app's private Documents directory")
    }
}
#endif
