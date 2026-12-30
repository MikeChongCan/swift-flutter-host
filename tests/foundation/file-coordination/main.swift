import Foundation
import Synchronization

let files = FileManager.default
let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
try files.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? files.removeItem(at: folder) }
let file = folder.appendingPathComponent("data")
try Data([1]).write(to: file)

let writerEntered = DispatchSemaphore(value: 0)
let finishWriting = DispatchSemaphore(value: 0)
let writerFinished = DispatchSemaphore(value: 0)
let readStarting = DispatchSemaphore(value: 0)
let readFinished = DispatchSemaphore(value: 0)
let read = Mutex((called: false, cancelled: false))
let reader = NSFileCoordinator()

DispatchQueue.global().async {
    NSFileCoordinator().coordinate(writingItemAt: file, error: nil) { url in
        writerEntered.signal()
        _ = finishWriting.wait(timeout: .now() + 5)
        try? Data([2]).write(to: url, options: .atomic)
    }
    writerFinished.signal()
}
precondition(writerEntered.wait(timeout: .now() + 5) == .success, "writer entered")
DispatchQueue.global().async {
    var error: NSError?
    readStarting.signal()
    reader.coordinate(readingItemAt: file, error: &error) { _ in read.withLock { $0.called = true } }
    read.withLock { $0.cancelled = error?.code == NSUserCancelledError }
    readFinished.signal()
}

precondition(readStarting.wait(timeout: .now() + 5) == .success, "reader started")
let readWaits = readFinished.wait(timeout: .now() + .milliseconds(150)) == .timedOut
reader.cancel()
let cancelledBeforeWrite = readWaits && readFinished.wait(timeout: .now() + 1) == .success
finishWriting.signal()
precondition(writerFinished.wait(timeout: .now() + 5) == .success, "writer finished")
if readWaits && !cancelledBeforeWrite {
    precondition(readFinished.wait(timeout: .now() + 5) == .success, "reader finished")
}
print("read-waits: \(readWaits)")
print("cancel-before-writer-finished: \(cancelledBeforeWrite && read.withLock { $0.cancelled && !$0.called })")

let coordinator = NSFileCoordinator()
var content: Data?
coordinator.coordinate(readingItemAt: file, error: nil) { _ in
    NSFileCoordinator().coordinate(readingItemAt: file, options: .forUploading, error: nil) { url in
        content = try? Data(contentsOf: url)
    }
}
print("nested-coordination: \(content == Data([2]))")
