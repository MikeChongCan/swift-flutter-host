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
    private static let local = FallbackLock()

    /// Never require a lock to read a known name in a search-only directory.
    /// If flock is unavailable, keep two processes from recovering each
    /// other's live journal using a record lock on local storage when possible.
    /// lockf locks belong to the process. Only the outermost call may close
    /// the descriptor, and another thread must wait even in the same process.
    private final class FallbackLock: @unchecked Sendable {
        private static let warning: Void = NSLog("FileWrapper: package locks work only within this process")
        private let gate = NSRecursiveLock()
        private var depth = 0
        private var fd: Int32 = -1

        func lock() {
            gate.lock()
            depth += 1
            guard depth == 1 else { return }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(".swiftui-packages-\(getuid()).lock")
            fd = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { _ = Self.warning; return }
            while lockf(fd, F_LOCK, 0) != 0 {
                if errno == EINTR { continue }
                _ = close(fd)
                fd = -1
                _ = Self.warning
                return
            }
        }

        func unlock() {
            depth -= 1
            if depth == 0, fd >= 0 { _ = close(fd); fd = -1 }
            gate.unlock()
        }
    }
    #else
    private static let local = NSRecursiveLock()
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
        descriptor = try Self.lockParent(parent)
        if descriptor < 0 { Self.local.lock() }
        #else
        Self.local.lock()
        #endif
        do { try recover() }
        catch { unlock(); throw error }
    }

    func unlock() {
        #if os(Linux) || os(Android)
        if descriptor >= 0 { _ = close(descriptor); return }
        #endif
        Self.local.unlock()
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
        case .typeRegular: return try sync(url, directory: false)
        default: throw CocoaError(.fileWriteUnknown)
        }
        try sync(url)
    }

    private func syncParents() throws {
        try sync(journal)
        try sync(parent)
    }

    private func sync(_ url: URL, directory: Bool = true) throws {
        #if os(Linux) || os(Android)
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | (directory ? O_DIRECTORY : 0))
        // Search and write access can suffice to rename in a parent that
        // cannot be opened for reading. The staged directories must open.
        if fd < 0, errno == EACCES, url == parent, descriptor < 0 { return }
        guard fd >= 0 else { throw Self.failure() }
        defer { _ = close(fd) }
        while fsync(fd) != 0 {
            if directory && (errno == EINVAL || errno == ENOTSUP) { return }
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
    private static func lockParent(_ directory: URL) throws -> Int32 {
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if fd < 0, errno == EACCES { return -1 }
        guard fd >= 0 else { throw failure() }
        while flock(fd, LOCK_EX) != 0 {
            if errno == EINTR { continue }
            let code = errno
            _ = close(fd)
            if code == EACCES || code == ENOLCK || code == ENOTSUP { return -1 }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        return fd
    }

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
