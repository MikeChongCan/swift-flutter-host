import Foundation

// This typechecks with Apple Foundation. Swift Foundation on Android and Linux has no Objective-C KVO.
func observe(_ defaults: UserDefaults) {
    _ = defaults.observe(\.description, options: [.new]) { _, _ in }
}
