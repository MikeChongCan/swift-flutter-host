#if os(Android)
import Android
import Foundation

// Scope these imports to avoid leaking CF collection names into Security clients.
@_exported import func CoreFoundation.CFGetTypeID
@_exported import func CoreFoundation.CFBooleanGetTypeID

extension dirent {
    /// Bionic stores a nul-terminated byte array, without a separate length.
    public var d_namlen: UInt16 {
        withUnsafeBytes(of: d_name) { UInt16($0.firstIndex(of: 0) ?? $0.count) }
    }
}

/// The closure borrows a Bionic directory stream. The final component must be a
/// directory, never a symlink. Callers can stop reading as soon as they need to.
public func withDirectoryStream<Result>(at url: URL, _ body: (OpaquePointer) throws -> Result) throws -> Result {
    guard url.isFileURL, !url.path.utf8.contains(0) else { throw CocoaError(.fileReadInvalidFileName) }
    let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
    guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    guard let stream = fdopendir(descriptor) else {
        let code = errno
        _ = close(descriptor)
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
    defer { closedir(stream) }
    return try body(stream)
}
#endif
