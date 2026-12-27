import ArgumentParser
import Foundation

struct Build: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Build the app with the platform tools.")
    @Argument var target: AppTarget
    func run() throws { try target.invoke(launch: false) }
}

struct Run: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Build and launch the app.")
    @Argument var target: AppTarget
    @Option(help: "iOS simulator name or Android device ID.") var device: String?
    func run() throws { try target.invoke(launch: true, device: device) }
}

enum AppTarget: String, ExpressibleByArgument {
    case ios, android, windows

    func invoke(launch: Bool, device: String? = nil) throws {
        guard let name = try projectInfo(cwd)["name"] as? String, name.wholeMatch(of: /[A-Za-z][A-Za-z0-9]*/) != nil else {
            throw ValidationError("Invalid name in project.json. Restore the name from \(toolName) new.")
        }
        let flutter = cwd.appendingPathComponent("flutter")
        let app = flutter.appendingPathComponent("app")
        if self != .ios {
            let expected = self == .android ? ArchiveTarget.android : .windows
            guard let manifest = try? Manifest.read(flutter.appendingPathComponent("framework")),
                  manifest.target == expected.triple else {
                throw ValidationError("Framework missing or wrong target. Run \(toolName) framework \(rawValue) --force.")
            }
        }
        do {
            switch self {
            case .ios:
                let script = try repository().appendingPathComponent("tools/ios-app")
                _ = try execute([script.path, launch ? "run" : "build", name, device ?? ""],
                                at: cwd.appendingPathComponent("apple"))
            case .android:
                _ = try execute(["framework/tools/android-swift", "swift", "app"], at: flutter)
                _ = try execute(["framework/tools/android-apk", "app", "release"], at: flutter)
                if launch {
                    let apk = "build/app/outputs/flutter-apk/app-release.apk"
                    _ = try execute(["flutter", "run", "--release", "--use-application-binary=\(apk)"]
                                    + (device.map { ["-d", $0] } ?? []), at: app)
                }
            case .windows:
                guard device == nil else { throw ValidationError("Use \(toolName) run windows without --device.") }
                _ = try execute(["cmd", "/c", #"framework\tools\windows-swift.cmd"#, "swift", "app", "app_bridge"], at: flutter)
                _ = try execute(["cmd", "/c", "flutter", "build", "windows"], at: app)
                if launch {
                    _ = try execute(["cmd", "/c", #"build\windows\x64\runner\Release\app.exe"#], at: app)
                }
            }
        } catch {
            // Archive scripts can fail before they reach a missing dependency.
            // Reuse doctor's install instructions without probing on successful builds.
            var message = "\(error)"
            if self != .ios, let pins = try? versions() {
                let checks = Doctor.checks(rawValue, pins: pins, env: ProcessInfo.processInfo.environment,
                                           command: { try? capture($0) })
                for check in checks where !check.ok {
                    message += "\n\(check.name) requires \(check.wanted). \(check.install)"
                }
            }
            throw ValidationError("\(message)\nCheck the toolchain with \(toolName) doctor \(rawValue).")
        }
    }
}
