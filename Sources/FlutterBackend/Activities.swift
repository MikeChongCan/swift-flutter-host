import CHost
import Foundation
import _SwiftUICore

/// nil is an error, an empty array is cancellation. Consume each answer once, inside the Dart pump.
func activityResult(_ id: Int32, _ bytes: UnsafePointer<UInt8>?, _ size: Int32) {
    let data = bytes.map { Data(bytes: $0, count: Int(size)) }
    DispatchQueue.main.async {
        Activities.waiting.removeValue(forKey: id)?(data.flatMap { try? JSONDecoder().decode([String].self, from: $0) })
    }
}

@MainActor enum Activities {
    static var waiting: [Int32: @MainActor ([String]?) -> Void] = [:]
    static var last: Int32 = 0
}

extension FlutterBackend {
    public func systemActivity(_ name: String, options: [String: [String]], completion: @escaping @MainActor ([String]?) -> Void) -> Bool {
        guard !sessionEnded else { return false }
        var request = options
        request["action"] = [name]
        guard let bytes = try? JSONEncoder().encode(request), let size = Int32(exactly: bytes.count) else { return false }
        Activities.last = Activities.last == .max ? 1 : Activities.last + 1
        let id = Activities.last
        Activities.waiting[id] = { [weak self] values in
            // A staged move needs its final result for commit or undo. Web
            // sessions need to release their one active request on cancellation.
            if self?.sessionEnded != false && name != "write" {
                if name == "web" { completion([]) }
                return
            }
            if values == nil { HostLog.write("error: \(name) failed") }
            completion(values)
        }
        if system.startActivity(id, bytes, size) { return true }
        Activities.waiting[id] = nil
        return false
    }
}
