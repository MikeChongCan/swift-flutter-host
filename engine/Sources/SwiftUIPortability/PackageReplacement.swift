// FileWrapper on platforms without Apple's Foundation.
#if !canImport(ObjectiveC)
import Foundation
#if os(Android)
import Android
#elseif os(Linux)
import Glibc
#endif

/// A package can have many files. A reader must not enter a different
/// generation halfway through enumeration. Lock the parent, which survives
/// both the exchange and the two-rename fallback, even if the writer dies.
struct PackageReplacement {
    private let target, parent, storage, journal, marker, next, previous: URL
    private let files = FileManager.default
    #if os(Linux) || os(Android)
    private let descriptor: Int32
    #else
    private static let lock = NSRecursiveLock()
    #endif

    init(_ target: URL) throws {
        self.target = target
        parent = target.deletingLastPathComponent()
        // Keep the name in a component of its own. A legal 255-byte name
        // need not leave room for a backup suffix.
        let prefix = ".swiftui-packages-v1"
        storage = parent.appendingPathComponent(target.lastPathComponent == prefix ? prefix + "-other" : prefix, isDirectory: true)
        journal = storage.appendingPathComponent(target.lastPathComponent, isDirectory: true)
        marker = journal.appendingPathComponent("FileWrapper.transaction", isDirectory: true)
        next = journal.appendingPathComponent("new", isDirectory: true)
        previous = journal.appendingPathComponent("old", isDirectory: true)
        #if os(Linux) || os(Android)
        descriptor = open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw Self.failure() }
        while flock(descriptor, LOCK_EX) != 0 {
            if errno == EINTR { continue }
            let error = Self.failure()
            unlock()
            throw error
        }
        #else
        Self.lock.lock()
        #endif
        do { try recover() }
        catch { unlock(); throw error }
    }

    func unlock() {
        #if os(Linux) || os(Android)
        _ = close(descriptor)
        #else
        Self.lock.unlock()
        #endif
    }

    private func type(_ url: URL) throws -> FileAttributeType? {
        do { return try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return nil }
    }

    private func recover() throws {
        guard try type(storage) == .typeDirectory else { return }
        guard try type(journal) == .typeDirectory else {
            removeEmpty(storage)
            return
        }
        // Only a journal created by this writer owns the two children.
        guard try type(marker) == .typeDirectory else {
            removeEmpty(journal)
            removeEmpty(storage)
            return
        }

        if try type(previous) != nil {
            if try type(target) == nil {
                // Interrupted after moving the original. Prefer the complete
                // original even if the replacement looks complete.
                try move(previous, target)
            } else if try type(next) != nil {
                // Another writer outside FileWrapper filled the empty slot.
                // Keep all three versions for the caller to resolve.
                throw CocoaError(.fileWriteFileExists)
            }
            try syncParents()
            if try type(previous) != nil { try files.removeItem(at: previous) }
        }
        if try type(next) != nil { try files.removeItem(at: next) }
        removeEmptyDirectories()
    }

    func publish(_ write: (URL) throws -> Void) throws {
        if let directory = try type(storage) {
            guard directory == .typeDirectory, try type(journal) == nil else { throw CocoaError(.fileWriteFileExists) }
        }
        try files.createDirectory(at: marker, withIntermediateDirectories: true)
        do {
            try write(next)
            try syncTree(next)
            try sync(journal)
            try sync(storage)
            try sync(parent)
            if try type(target) != nil {
                if try exchange() {
                    try syncParents()
                    try files.removeItem(at: next) // Now the old package.
                    removeEmptyDirectories()
                    return
                }
                try move(target, previous)
                try syncParents()
            }
            try move(next, target)
            try syncParents()
        } catch {
            // Undo a failed install immediately. If the filesystem is still
            // unavailable, leave the backup for the next reader or writer.
            try? recover()
            throw error
        }
        if try type(previous) != nil { try files.removeItem(at: previous) }
        removeEmptyDirectories()
    }

    private func removeEmptyDirectories() {
        removeEmpty(marker)
        removeEmpty(journal)
        removeEmpty(storage)
    }

    private func removeEmpty(_ directory: URL) {
        #if os(Linux) || os(Android)
        _ = rmdir(directory.path)
        #else
        if (try? files.contentsOfDirectory(atPath: directory.path).isEmpty) == true {
            try? files.removeItem(at: directory)
        }
        #endif
    }

    private func syncTree(_ url: URL) throws {
        switch try type(url) {
        case .typeSymbolicLink: return // Its entry belongs to the containing directory.
        case .typeDirectory:
            for child in try files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                try syncTree(child)
            }
        case .typeRegular: break
        default: throw CocoaError(.fileWriteUnknown)
        }
        try sync(url)
    }

    private func syncParents() throws {
        try sync(journal)
        try sync(parent)
    }

    private func sync(_ url: URL) throws {
        #if os(Linux) || os(Android)
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw Self.failure() }
        defer { _ = close(fd) }
        while fsync(fd) != 0 {
            if errno != EINTR { throw Self.failure() }
        }
        #else
        guard try type(url) == .typeRegular else { return }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.synchronize()
        #endif
    }

    private func move(_ from: URL, _ to: URL) throws {
        #if os(Linux) || os(Android)
        guard rename(from.path, to.path) == 0 else { throw Self.failure() }
        #else
        try files.moveItem(at: from, to: to)
        #endif
    }

    #if os(Linux) || os(Android)
    private static func failure() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    #endif

    private func exchange() throws -> Bool {
        #if os(Linux) || os(Android)
        #if os(Android)
        // Bionic exposes renameat2 from API 30. A raw syscall can end the process.
        guard android_get_device_api_level() >= 30 else { return false }
        #endif
        typealias Rename = @convention(c) (Int32, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>, UInt32) -> Int32
        guard let symbol = dlsym(nil, "renameat2") else { return false }
        let exchange = unsafeBitCast(symbol, to: Rename.self)
        if exchange(AT_FDCWD, next.path, AT_FDCWD, target.path, 2 /* RENAME_EXCHANGE */) == 0 { return true }
        if errno == ENOSYS || errno == EOPNOTSUPP || errno == EINVAL { return false }
        throw Self.failure()
        #else
        return false
        #endif
    }
}
#endif
