import Foundation
import Glibc

// Force the writer to stop during construction, before the package is complete.
final class Child: FileWrapper, @unchecked Sendable {
    override func write(to url: URL, options: WritingOptions = [], originalContentsURL: URL?) throws {
        try super.write(to: url, options: options, originalContentsURL: originalContentsURL)
        if getenv("POINT").map({ String(cString: $0) }) == "child" { raise(SIGKILL) }
    }
}

let args = CommandLine.arguments
let url = URL(fileURLWithPath: args[2])
do {
    if args[1] == "match" {
        let item = FileWrapper(regularFileWithContents: Data("contents".utf8))
        for (key, value) in try FileManager.default.attributesOfItem(atPath: url.path) {
            item.fileAttributes[key.rawValue] = value
        }
        guard item.matchesContents(of: url) else { exit(6) }
    } else if args[1] == "file" {
        let item = try FileWrapper(url: url)
        guard item.regularFileContents == Data("contents".utf8), item.matchesContents(of: url) else { exit(6) }
    } else if args[1] == "read" || args[1] == "reload" {
        let item: FileWrapper
        if args[1] == "reload" {
            item = FileWrapper(directoryWithFileWrappers: [:])
            try item.read(from: url)
        } else {
            item = try FileWrapper(url: url)
        }
        let children = item.fileWrappers!
        let a = children["a"]!.regularFileContents!
        let b = children["folder"]!.fileWrappers!["b"]!.regularFileContents!
        guard a == b, a.count == 65536, Set(a).count == 1, item.matchesContents(of: url) else { exit(6) }
        print(a.first!)
    } else {
        let bytes = Data(repeating: UInt8(args[1])!, count: 65536)
        let item = FileWrapper(directoryWithFileWrappers: [
            "a": Child(regularFileWithContents: bytes),
            "folder": FileWrapper(directoryWithFileWrappers: ["b": Child(regularFileWithContents: bytes)]),
        ])
        try item.write(to: url, options: .atomic, originalContentsURL: nil)
        if getenv("POINT").map({ String(cString: $0) }) == "return" { raise(SIGKILL) }
    }
} catch {
    print(error)
    exit(2)
}
