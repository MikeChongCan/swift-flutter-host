import Foundation
import Glibc

@_silgen_name("denied_links") func deniedLinks() -> Int32

let manager = FileManager.default
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let ready = root.appendingPathComponent("2.ready")
let bytes = Data(repeating: 17, count: 2_097_159)

func check(_ name: String, _ body: () throws -> Bool) -> Bool {
    do {
        if try body() {
            print("\(name) PASS")
            return true
        }
        print("\(name) FAIL")
    } catch { print("\(name) FAIL \(error)") }
    return false
}

let saved = root.appendingPathComponent("saved")
if CommandLine.arguments[2] == "crash" {
    try bytes.write(to: ready)
    let file = try backgroundDeliveryFile(for: ready)
    try manager.moveItem(at: file, to: saved)
    kill(getpid(), SIGKILL) // No acknowledgement or cleanup.
    exit(1)
}

// A new process must be able to replay the unacknowledged result. Do
// not recreate the ledger file here, even when the first process died.
let results = [
    check("background-task-identifiers") {
        var ids = BackgroundTaskIDs()
        let first = ids.assign(nil)
        let saved = ids.assign(42)
        let second = ids.assign(nil)
        return first < 0 && second < 0 && first != second && saved == 42 && ids.assign(42) == saved
    },
    check("deny") {
        do {
            try manager.linkItem(at: ready, to: root.appendingPathComponent("denied"))
            return false
        } catch { return deniedLinks() == 1 }
    },
    check("replay") {
        guard try Data(contentsOf: saved) == bytes, try Data(contentsOf: ready) == bytes else { return false }
        let lease = try backgroundDeliveryFile(for: ready)
        guard try Data(contentsOf: lease) == bytes else { return false }
        try Data("changed".utf8).write(to: lease)
        try manager.removeItem(at: lease)
        return try Data(contentsOf: ready) == bytes
    },
    check("undo") { try checkProviderUndo(collision: false); return true },
    check("collision") { try checkProviderUndo(collision: true); return true },
    check("occupied-symlink") {
        let source = root.appendingPathComponent("source")
        let target = root.appendingPathComponent("target")
        try bytes.write(to: source)
        do {
            try commitProviderMove([source]) { _ in
                try manager.createSymbolicLink(at: source, withDestinationURL: target)
                throw CocoaError(.fileWriteUnknown)
            }
            return false
        } catch ProviderMoveError.restoreFailed {
            return try manager.destinationOfSymbolicLink(atPath: source.path) == target.path
                && !manager.fileExists(atPath: target.path)
        }
    },
    check("no-hard-links") { deniedLinks() == 1 },
]
exit(results.allSatisfy { $0 } ? 0 : 1)
