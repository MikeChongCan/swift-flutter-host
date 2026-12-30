import CAndroidMedia
import Foundation

/// Copy bytes while JNI still owns them. The main queue is drained only by the Dart pump.
private func receive(_ id: Int64, _ kind: Int32, _ bytes: UnsafePointer<UInt8>?, _ count: Int32) {
    let data = bytes.map { Data(bytes: $0, count: Int(count)) }
    DispatchQueue.main.async { AndroidMedia.listeners[id]?(kind, data) }
}

public enum AndroidMedia {
    @MainActor public static var listeners: [Int64: @MainActor (Int32, Data?) -> Void] = [:]

    private final class ListenerSequence: @unchecked Sendable {
        private let lock = NSLock()
        private var next = Int64.min

        func allocate() -> Int64 {
            lock.withLock {
                defer { next += 1 }
                return next
            }
        }
    }

    private static let listenerSequence = ListenerSequence()

    /// Negative ids below the camera's reserved permission id and its positive texture ids.
    public static func allocateListenerID() -> Int64 { listenerSequence.allocate() }

    public static func call(_ action: String, _ options: [String: Any] = [:], data: Data = Data()) -> Data? {
        var args = options
        args["action"] = action
        guard JSONSerialization.isValidJSONObject(args), let encoded = try? JSONSerialization.data(withJSONObject: args),
              let length = Int32(exactly: encoded.count), let size = Int32(exactly: data.count) else { return nil }
        var count: Int32 = 0
        let pointer = encoded.withUnsafeBytes { header in
            data.withUnsafeBytes { bytes in
                sf_android_media(header.bindMemory(to: UInt8.self).baseAddress, length,
                                 bytes.bindMemory(to: UInt8.self).baseAddress, size, &count, receive)
            }
        }
        guard let pointer else { return nil }
        return Data(bytesNoCopy: pointer, count: Int(count), deallocator: .free)
    }
}
