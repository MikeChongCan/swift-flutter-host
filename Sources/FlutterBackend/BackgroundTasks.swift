import CHost
import Foundation
@_spi(FlutterBackend) import SwiftUIBackgroundTasks

enum HostBackgroundTasks {
    static let install: Void = BGTaskScheduler.shared.install { operation, data in
        send(operation.rawValue, data)
    }

    static func send(_ operation: Int32, _ bytes: Data) -> Data? {
        guard let size = Int32(exactly: bytes.count) else { return nil }
        var response = Data()
        let result = bytes.withUnsafeBytes { source in
            withUnsafeMutablePointer(to: &response) { output in
                sf_background_task(operation, source.baseAddress?.assumingMemoryBound(to: UInt8.self), size, { output, data, length in
                    guard let output, let data else { return }
                    output.assumingMemoryBound(to: Data.self).pointee.append(data, count: Int(length))
                }, output)
            }
        }
        return result == SF_SERVICE_DONE ? response : nil
    }
}

/// Called from the worker's Dart isolate before setup and again before attach.
/// The Java plugin owns the live engine registry even after an isolate dies.
@_cdecl("sf_background_available")
public func sf_background_available(_ engine: Int64) -> Bool {
    sf_check_threads() == 3 && HostBackgroundTasks.send(0, Data(String(engine).utf8)) == Data([0])
}

/// Called from WorkManager. No application code runs here. The scheduler
/// dispatches each handler to its queue, including the main queue drained by Dart.
@_cdecl("sf_background_event")
public func sf_background_event(_ token: Int64, _ identifier: UnsafePointer<UInt8>?, _ count: Int32, _ processing: Bool) -> Bool {
    guard token > 0, count >= 0 else { return false }
    let key = String(token)
    guard let identifier else {
        guard count == 0 else { return false }
        BGTaskScheduler.shared.expire(token: key) {
            // Keep the worker's Dart pump until its expiration handler returns.
            _ = HostBackgroundTasks.send(6, Data(key.utf8))
        }
        return true
    }
    let name = String(decoding: UnsafeBufferPointer(start: identifier, count: Int(count)), as: UTF8.self)
    return BGTaskScheduler.shared.launch(identifier: name, processing: processing, token: key)
}
