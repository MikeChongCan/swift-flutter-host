import CHost
import Foundation
import _SwiftUICore

/// nil is an error, an empty array is cancellation. Consume each answer once, inside the Dart pump.
private func activityResult(_ id: Int32, _ bytes: UnsafePointer<UInt8>?, _ size: Int32) {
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
        var request = options
        request["action"] = [name]
        guard let bytes = try? JSONEncoder().encode(request), let size = Int32(exactly: bytes.count) else { return false }
        Activities.last = Activities.last == .max ? 1 : Activities.last + 1
        let id = Activities.last
        Activities.waiting[id] = { [weak self] values in
            guard self != nil || name == "web" || name == "write" else { return }
            if values == nil { HostLog.write("error: \(name) failed") }
            completion(values)
        }
        if bytes.withUnsafeBytes({ sf_activity(id, $0.bindMemory(to: UInt8.self).baseAddress, size, activityResult) }) { return true }
        Activities.waiting[id] = nil
        return false
    }
}
