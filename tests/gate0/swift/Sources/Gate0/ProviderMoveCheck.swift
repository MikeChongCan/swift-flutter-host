#if os(Android) || NO_LINK_TEST
import Foundation
#if os(Android)
import CHost
@_spi(FlutterBackend) import _SwiftUICore

@_cdecl("gate0_move_undo")
public func gate0MoveUndo() {
    var passed = 0
    for collision in [false, true] {
        let name = collision ? "occupied" : "restore"
        do {
            try checkProviderUndo(collision: collision)
            passed += 1
            sf_log("GATE move-undo \(name) PASS")
        } catch {
            sf_log("GATE move-undo \(name) FAIL \((error as NSError).code)")
        }
    }
    sf_log("GATE move-undo DONE \(passed)/2")
}
#endif

private enum MoveCheckError: Error { case changed, notRestored }

/// A third file goes missing after the provider accepted the batch. In the
/// second run verification fails after another writer takes the first path.
func checkProviderUndo(collision: Bool) throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let first = root.appendingPathComponent("first")
    let second = root.appendingPathComponent("second")
    let a = Data("original".utf8), b = Data(repeating: 42, count: 131_073), new = Data("new".utf8)
    try a.write(to: first)
    try b.write(to: second)
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: second.path)
    let inode = try files.attributesOfItem(atPath: first.path)[.systemFileNumber] as? NSNumber
    let missing = root.appendingPathComponent("missing")
    var held: [URL] = []
    do {
        try commitProviderMove(collision ? [first, second] : [first, second, missing]) { backups in
            guard collision, !files.fileExists(atPath: first.path), !files.fileExists(atPath: second.path),
                  backups.count == 2, try Data(contentsOf: backups[0]) == a,
                  try Data(contentsOf: backups[1]) == b else { throw MoveCheckError.notRestored }
            held = backups
            try new.write(to: first)
            throw MoveCheckError.changed
        }
        throw MoveCheckError.notRestored
    } catch {
        if collision {
            guard held.count == 2, try Data(contentsOf: held[0]) == a else { throw MoveCheckError.notRestored }
        } else {
            // A preflight refusal would also leave both files in place.
            // A different inode proves the first file was actually restored.
            guard let inode, let restored = try files.attributesOfItem(atPath: first.path)[.systemFileNumber] as? NSNumber,
                  restored != inode else { throw MoveCheckError.notRestored }
        }
    }
    guard try Data(contentsOf: first) == (collision ? new : a),
          try Data(contentsOf: second) == b,
          try (files.attributesOfItem(atPath: second.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600,
          try files.contentsOfDirectory(atPath: root.path).count == (collision ? 3 : 2)
    else { throw MoveCheckError.notRestored }
}
#endif
