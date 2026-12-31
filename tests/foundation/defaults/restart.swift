import CoreFoundation
import Foundation
import Glibc

// A setter can be the last call before Android kills a process. No exit
// handlers, lifecycle notifications or explicit synchronize between runs.
@main
enum Restart {
    static func main() {
        let suite = "defaults.restart"
        let standard = UserDefaults.standard
        let named = UserDefaults(suiteName: suite)!
        let key = "last"
        switch CommandLine.arguments[1] {
        case "paths":
            checkPaths()
            return
        case "standard":
            standard.set(37, forKey: key)
        case "suite":
            named.set(["values": [true, false]], forKey: key)
        case "domain":
            standard.setPersistentDomain(["item": "new"], forName: suite + ".domain")
        case "large", "interrupted":
            signal(SIGXFSZ, CommandLine.arguments[1] == "interrupted" ? SIG_DFL : SIG_IGN)
            let value = String(repeating: "large", count: 4096)
            standard.set(value, forKey: key)
            named.set(value, forKey: key)
            standard.setPersistentDomain(["new": value], forName: suite + ".domain")
        case "read":
            guard standard.integer(forKey: key) == 37,
                  standard.persistentDomain(forName: "dev.gate.preferences")?[key] as? Int == 37,
                  named.dictionary(forKey: key)?["values"] as? [Bool] == [true, false],
                  standard.persistentDomain(forName: suite + ".domain")?["item"] as? String == "new"
            else { exit(1) }
            return
        case "remove":
            standard.removeObject(forKey: key)
        case "clear":
            named.set(nil, forKey: key)
        case "reset":
            standard.removePersistentDomain(forName: suite + ".domain")
        case "concurrent":
            let name = CommandLine.arguments[2]
            // Both processes open both domains before the first write.
            _ = standard.object(forKey: key)
            _ = named.object(forKey: key)
            for i in 0..<12 {
                print("ready")
                fflush(nil)
                guard readLine() == "write" else { exit(3) }
                standard.set(i + 1, forKey: "\(name)-\(i)")
                named.set(i + 1, forKey: "\(name)-\(i)")
                standard.setPersistentDomain(["\(name)-\(i)": i + 1], forName: suite + ".domain")
            }
        case "check-concurrent":
            let final = standard.persistentDomain(forName: suite + ".domain") ?? [:]
            guard final.count == 1, final.values.first as? Int == 12 else {
                print("Expected one complete replacement, got \(final.keys.sorted())")
                exit(1)
            }
            for name in ["activity", "worker"] {
                for i in 0..<12 {
                    let id = "\(name)-\(i)"
                    guard standard.integer(forKey: id) == i + 1, named.integer(forKey: id) == i + 1 else {
                        print("Lost \(id) in standard or suite")
                        exit(1)
                    }
                }
            }
            return
        case "empty":
            guard standard.object(forKey: key) == nil, named.object(forKey: key) == nil,
                  standard.persistentDomain(forName: suite + ".domain")?["item"] == nil
            else { exit(1) }
            return
        default:
            exit(2)
        }
        raise(SIGKILL)
    }

    private static func checkPaths() {
        let home = String(cString: getenv("HOME"))
        let root = "/Apple/Library/Preferences"
        let style = CFURLPathStyle(rawValue: 0)!
        let utf8 = CFStringBuiltInEncodings.UTF8.rawValue
        let base = CFURLCreateWithFileSystemPath(nil, CFStringCreateWithCString(nil, home, utf8), style, true)!
        func path(_ name: String, directory: Bool = true) -> String {
            let value = CFStringCreateWithCString(nil, name, utf8)!
            let url = CFURLCreateWithFileSystemPathRelativeToBase(nil, value, style, directory, base)!
            var buffer = [CChar](repeating: 0, count: 4096)
            precondition(CFStringGetCString(CFURLCopyFileSystemPath(CFURLCopyAbsoluteURL(url), style), &buffer, buffer.count, utf8))
            return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        }
        for suffix in ["", "/AnyUser", "/ByUser"] {
            let expected = home + "/Library/Preferences" + suffix
            precondition(path(root + suffix) == expected && FileManager.default.fileExists(atPath: expected))
        }
        precondition(path(root + "Copy") == root + "Copy")
        precondition(path(root, directory: false) == root)
        precondition(path("file.plist", directory: false) == home + "/file.plist")
    }
}
