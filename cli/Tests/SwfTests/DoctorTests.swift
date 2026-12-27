import Foundation
import Testing
@testable import Swf

struct DoctorTests {
    @Test func androidToolsAndSDKs() throws {
        let pins = try versions()
        let swift = try #require(pins["SWIFT_VERSION"])
        let ndk = try #require(pins["NDK_VERSION"])
        let flutter = try #require(pins["FLUTTER_VERSION"])
        let java = try #require(pins["JAVA_VERSION"])
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bundle = root.appendingPathComponent("swift-\(swift)-RELEASE_android.artifactbundle/swift-android")
        try files.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let properties = root.appendingPathComponent("source.properties")
        try "Pkg.Revision = \(ndk)\n".write(to: properties, atomically: true, encoding: .utf8)
        let env = ["ANDROID_HOME": root.path, "ANDROID_NDK_HOME": root.path, "SWIFT_SDKS": root.path]
        func check(_ compiler: String) -> [String] {
            let checks = Doctor.checks("android", pins: pins, env: env) { args in
                switch args.first {
                case "swift": return compiler
                case "flutter": return "Flutter \(flutter) • channel stable"
                case "java": return "openjdk version \"\(java).0.1\""
                default: return nil
                }
            }
            return checks.filter { !$0.ok }.map(\.name)
        }

        let compiler = "Swift version \(swift) (swift-\(swift)-RELEASE)\nTarget: example"
        #expect(check(compiler).isEmpty)
        #expect(check("Apple " + compiler).isEmpty)
        #expect(check("Apple Swift version \(swift) (swiftlang)") == ["Swift"])
        #expect(check("Swift version \(swift)0 (swift-\(swift)0-RELEASE)") == ["Swift"])
        try "Pkg.Revision = 1.0.0\n".write(to: properties, atomically: true, encoding: .utf8)
        try files.removeItem(at: bundle)
        #expect(check(compiler) == ["Swift Android SDK", "Android NDK"])
    }

    @Test func platformChecksAreIndependent() throws {
        let pins = try versions()
        let ios = Doctor.checks("ios", pins: pins, env: [:]) { _ in nil }
        #expect(ios.map(\.name) == ["Xcode", "iOS simulator SDK", "Tuist", "super-build"])
        #expect(ios.allSatisfy { !$0.ok })
        let windows = Doctor.checks("windows", pins: pins, env: [:]) { _ in nil }
        #expect(windows.contains { $0.name == "Windows SDK" })
        #expect(!windows.contains { $0.name.hasPrefix("Android") })
        #expect(windows.allSatisfy { !$0.ok })
    }
}
