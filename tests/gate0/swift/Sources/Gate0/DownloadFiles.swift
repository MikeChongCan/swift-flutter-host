#if os(Android) || os(Linux)
import CHost
import Foundation
@_spi(HostNetTesting) import HostNet
#if os(Android)
import Android
#else
import Glibc
#endif

private struct DownloadProbeError: Error {
    let step: String
    let code: Int32
    init(_ step: String, _ code: Int32 = 0) { self.step = step; self.code = code }
}

private func reportDownloadFailure(_ error: Error, _ operation: String) {
    let detail: String
    if let failure = error as? DownloadProbeError {
        detail = "step=\(failure.step) errno=\(failure.code)"
    } else {
        detail = foregroundHTTPError(error)
    }
    sf_log("GATE download-files info \(operation) \(detail)")
}

// Reuse the number just closed by publish, without ever replacing someone
// else's descriptor. Dropping the old file must leave the new owner intact.
private func checkDescriptorReuse() throws {
    let sentinel = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/null"))
    defer { try? sentinel.close() }
    for _ in 0..<8 {
        var old: HostNet.DownloadFile? = try HostNet.DownloadFile()
        let number = old!.handle.fileDescriptor
        let url = try old!.publish()
        defer { try? FileManager.default.removeItem(at: url) }
        let copy = fcntl(sentinel.fileDescriptor, F_DUPFD_CLOEXEC, number)
        guard copy >= 0 else {
            let code = errno
            throw DownloadProbeError("duplicate-sentinel", code)
        }
        var owned = true
        defer { if owned { _ = close(copy) } }
        guard copy == number else { continue }
        var before = stat(), after = stat()
        guard fstat(copy, &before) == 0 else {
            let code = errno
            throw DownloadProbeError("stat-sentinel", code)
        }
        weak var released = old
        old = nil
        guard released == nil else { throw DownloadProbeError("file-lifetime") }
        // If a second close happened, the number could now be in use by
        // another thread. Only close our copy after verifying its identity.
        owned = false
        guard fstat(copy, &after) == 0 else {
            let code = errno
            throw DownloadProbeError("reused-descriptor", code)
        }
        guard before.st_dev == after.st_dev, before.st_ino == after.st_ino else {
            throw DownloadProbeError("sentinel-identity")
        }
        owned = true
        return
    }
    throw DownloadProbeError("no-descriptor-reuse")
}

private struct DownloadFileRun {
    var running = false
    var result: Int32 = 0
    var files: Int32 = 0
    var workers = 0
}
private let downloadFiles = ForegroundHTTPState(DownloadFileRun())

// Each call releases its file before the next iteration. Alternate a dropped
// partial with a completed file so both ownership paths see rapid fd reuse.
private func checkDownloadFile(_ worker: Int, _ index: Int) throws {
    let file = try HostNet.DownloadFile()
    let payload = Data([UInt8(worker), UInt8(index >> 8), UInt8(truncatingIfNeeded: index)])
    try file.handle.write(contentsOf: payload)
    if index.isMultiple(of: 2) { return }
    let location = try file.publish()
    defer { try? FileManager.default.removeItem(at: location) }
    guard try Data(contentsOf: location) == payload else { throw DownloadProbeError("contents") }
}

private func runDownloadFiles() {
    let threads = 8, iterations = 1024
    let deadline = ContinuousClock.now + .seconds(50)
    var flags: Int32 = 0
    defer {
        downloadFiles.withValue {
            $0.result = flags == 0 ? -1 : flags
            $0.running = false
        }
    }
    do {
        let before = try ForegroundHTTPFiles()
        let group = DispatchGroup()
        for worker in 0..<threads {
            group.enter()
            Thread.detachNewThread {
                var count: Int32 = 0
                defer {
                    downloadFiles.withValue {
                        $0.files += count
                        $0.workers += 1
                    }
                    group.leave()
                }
                do {
                    for index in 0..<iterations {
                        if ContinuousClock.now >= deadline { throw DownloadProbeError("time-limit") }
                        try checkDownloadFile(worker, index)
                        count += 1
                    }
                } catch {
                    reportDownloadFailure(error, "worker=\(worker) file=\(count + 1)")
                }
            }
        }
        group.wait()
        let counts = downloadFiles.withValue { ($0.workers, $0.files) }
        if counts.0 == threads && counts.1 == threads * iterations { flags |= 1 }
        do {
            try checkDescriptorReuse()
            flags |= 2
        } catch { reportDownloadFailure(error, "descriptor reuse") }
        let after = try ForegroundHTTPFiles()
        let leftovers = after.partials.subtracting(before.partials).count + after.deliveries.subtracting(before.deliveries).count
        if leftovers == 0 { flags |= 4 }
        sf_log("GATE download-files info workers=\(counts.0) files=\(counts.1) tempBefore=\(before.total) tempAfter=\(after.total) filesLeft=\(leftovers)")
    } catch { reportDownloadFailure(error, "temporary directory") }
}

@_cdecl("gate0_download_files")
public func gate0DownloadFiles(_ command: Int32) -> Int32 {
    if command == 0 { return downloadFiles.withValue { $0.result } }
    if command == -1 { return downloadFiles.withValue { $0.files } }
    let started = downloadFiles.withValue {
        guard !$0.running else { return false }
        $0 = DownloadFileRun(running: true)
        return true
    }
    guard started else { return -1 }
    Thread.detachNewThread { runDownloadFiles() }
    return 0
}
#endif
