import ArgumentParser
import Foundation

func versions() throws -> [String: String] {
    let error = ValidationError("Missing or invalid versions.env. Rebuild the CLI from a complete checkout.")
    guard let text = try? String(contentsOf: resource("versions.env"), encoding: .utf8) else { throw error }
    var values: [String: String] = [:]
    for line in text.split(whereSeparator: \.isNewline) {
        let parts = line.split(separator: "=", maxSplits: 1)
        guard parts.count == 2, values[String(parts[0])] == nil else { throw error }
        values[String(parts[0])] = String(parts[1])
    }
    for key in ["SWIFT_VERSION", "FLUTTER_VERSION", "JAVA_VERSION", "NDK_VERSION", "RUST_VERSION"] {
        guard values[key] != nil else { throw error }
    }
    return values
}

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Check the tools for this computer or one platform.")

    @Argument(help: "ios, android or windows") var platform: String?

    struct Check {
        let name: String
        let found: String?
        let wanted: String
        let install: String
        let ok: Bool
        let optional: Bool

        init(_ name: String, _ found: String?, _ wanted: String, _ install: String, matches: Bool = true, optional: Bool = false) {
            self.name = name
            self.found = found
            self.wanted = wanted
            self.install = install
            self.optional = optional
            self.ok = optional || (found != nil && matches)
        }
    }

    func run() throws {
        #if os(macOS)
        let supported = ["ios", "android"]
        #elseif os(Windows)
        let supported = ["windows"]
        #else
        let supported = ["android"]
        #endif
        if let platform, !supported.contains(platform) {
            throw ValidationError("This computer supports \(supported.joined(separator: ", ")). Run \(toolName) doctor on a supported computer.")
        }

        let pins = try versions()
        let env = ProcessInfo.processInfo.environment
        var failed = false
        for target in platform.map({ [$0] }) ?? supported {
            print(target)
            for check in Self.checks(target, pins: pins, env: env, command: { try? capture($0) }) {
                let label = check.optional ? "OPTIONAL" : (check.ok ? "OK" : "FAIL")
                print("  \(label) \(check.name) | found \(check.found ?? "missing") | wanted \(check.wanted) | \(check.install)")
                if !check.ok { failed = true }
            }
        }
        if failed { throw ExitCode.failure }
    }

    static func checks(_ target: String, pins: [String: String], env: [String: String],
                       command: ([String]) -> String?) -> [Check] {
        func firstLine(_ args: [String], startingWith prefix: String = "") -> String? {
            command(args)?.split(whereSeparator: \.isNewline).first { $0.hasPrefix(prefix) }.map(String.init)
        }
        if target == "ios" {
            return [
                Check("Xcode", firstLine(["xcodebuild", "-version"], startingWith: "Xcode "), "Xcode with iOS SDK",
                      "Run brew install mas && mas install 497799835, then sudo xcode-select -s /Applications/Xcode.app."),
                Check("iOS simulator SDK", firstLine(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"]),
                      "iOS SDK", "Run xcodebuild -downloadPlatform iOS."),
                Check("Tuist", firstLine(["tuist", "version"]), "Tuist in PATH", "Run brew install tuist."),
                Check("super-build", firstLine(["which", "super-build"]), "optional",
                      "Uses xcodebuild when absent.", optional: true)
            ]
        }

        let swift = pins["SWIFT_VERSION"]!
        let release = "swift-\(swift)-RELEASE"
        let compiler = firstLine(["swift", "--version"])
        let flutter = pins["FLUTTER_VERSION"]!
        let flutterCommand = target == "windows" ? ["cmd", "/c", "flutter", "--version"] : ["flutter", "--version"]
        let flutterLine = firstLine(flutterCommand, startingWith: "Flutter ")
        let flutterVersion = flutterLine?.split(whereSeparator: \.isWhitespace).dropFirst().first.map(String.init)
        var result = [
            Check("Swift", compiler, "\(swift) from swift.org", "Install from https://www.swift.org/install and put its bin directory first in PATH.",
                  matches: compiler?.contains("Swift version \(swift) (\(release))") == true),
            Check("Flutter", flutterVersion, flutter, "Install from https://docs.flutter.dev/install/archive and put flutter/bin in PATH.",
                  matches: flutterVersion == flutter)
        ]

        let files = FileManager.default
        if target == "windows" {
            let instructions = "Install Visual Studio with Desktop development with C++ and the Windows SDK, then open its Developer Command Prompt."
            for tool in ["cl", "link", "cmake", "MSBuild"] {
                result.append(Check(tool, firstLine(["where", tool]), "Visual Studio \(tool)", instructions))
            }
            let sdk = env["WindowsSdkDir"]
            result.append(Check("Windows SDK", sdk, "WindowsSdkDir", instructions,
                                matches: sdk.map { files.fileExists(atPath: $0) } == true))
            let runtime = env["SWIFT_RUNTIME"]
            result.append(Check("Swift runtime", runtime, "SWIFT_RUNTIME containing swiftCore.dll",
                                "Set SWIFT_RUNTIME to the directory shown by where swiftCore.dll.",
                                matches: runtime.map { files.fileExists(atPath: $0 + "/swiftCore.dll") } == true))
            return result
        }

        let bundle = "\(release)_android.artifactbundle"
        let sdks = env["SWIFT_SDKS"]
        let bundles = sdks.flatMap { try? files.contentsOfDirectory(atPath: $0) }?
            .filter { $0.hasSuffix("_android.artifactbundle") }.sorted() ?? []
        let sdkPath = sdks.map { $0 + "/" + bundle + "/swift-android" }
        result.append(Check("Swift Android SDK", bundles.isEmpty ? nil : bundles.joined(separator: ", "), bundle,
                            "Unpack \(bundle).tar.gz from https://www.swift.org/install into SWIFT_SDKS.",
                            matches: bundles == [bundle] && sdkPath.map { files.fileExists(atPath: $0) } == true))

        let ndk = pins["NDK_VERSION"]!
        let properties = env["ANDROID_NDK_HOME"].flatMap {
            try? String(contentsOfFile: $0 + "/source.properties", encoding: .utf8)
        }
        let revision = properties?.split(whereSeparator: \.isNewline).first { $0.hasPrefix("Pkg.Revision = ") }?
            .dropFirst("Pkg.Revision = ".count).trimmingCharacters(in: .whitespaces)
        result.append(Check("Android NDK", revision, ndk,
                            "Run sdkmanager \"ndk;\(ndk)\" and set ANDROID_NDK_HOME to $ANDROID_HOME/ndk/\(ndk).",
                            matches: revision == ndk))
        let androidHome = env["ANDROID_HOME"] ?? env["ANDROID_SDK_ROOT"]
        result.append(Check("Android SDK", androidHome, "ANDROID_HOME with Android SDK",
                            "Install Android command-line tools and set ANDROID_HOME to the SDK directory.",
                            matches: androidHome.map { files.fileExists(atPath: $0) } == true))

        let java = pins["JAVA_VERSION"]!
        let javaBin = env["JAVA_HOME"].map { $0 + "/bin/java" } ?? "java"
        let javaLine = command([javaBin, "-version"])?.split(whereSeparator: \.isNewline)
            .first { $0.hasPrefix("openjdk version ") || $0.hasPrefix("java version ") }
        let javaVersion = javaLine?.split(separator: "\"").dropFirst().first.map(String.init)
        result.append(Check("Java", javaVersion, "JDK \(java)", "Install OpenJDK \(java) and set JAVA_HOME.",
                            matches: javaVersion?.split(separator: ".").first == Substring(java)))
        return result
    }
}
