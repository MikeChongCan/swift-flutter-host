import Foundation

enum ProviderMoveError: LocalizedError {
    case sourceChanged
    case restoreFailed

    var errorDescription: String? {
        switch self {
        case .sourceChanged: "A source file changed while the document provider was writing it. The original files were kept."
        case .restoreFailed: "A source file could not be restored. Its original data is in a hidden folder next to the source."
        }
    }
}

/// Quarantine the originals next to their old paths. Only delete them after
/// the provider's snapshots have been verified against the renamed files.
@_spi(FlutterBackend)
public func commitProviderMove(_ sources: [URL], verify: ([URL]) throws -> Void) throws {
    let manager = FileManager.default
    var backups: [(source: URL, file: URL, folder: URL)] = []
    do {
        for source in sources {
            let folder = source.deletingLastPathComponent()
                .appendingPathComponent(".swiftui-move-" + UUID().uuidString, isDirectory: true)
            try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let backup = folder.appendingPathComponent(source.lastPathComponent)
            do {
                try manager.moveItem(at: source, to: backup)
            } catch {
                try? manager.removeItem(at: folder)
                throw error
            }
            backups.append((source, backup, folder))
        }
        // Recheck after the atomic renames. A replacement at an old path can never be unlinked.
        try verify(backups.map(\.file))
    } catch {
        var restored = true
        for backup in backups.reversed() {
            do {
                // A rename could replace a concurrent writer. copyItem creates
                // the regular file exclusively, including on Android 9.
                guard try manager.attributesOfItem(atPath: backup.file.path)[.type] as? FileAttributeType == .typeRegular
                else { throw ProviderMoveError.restoreFailed }
                try manager.copyItem(at: backup.file, to: backup.source)
                guard manager.contentsEqual(atPath: backup.file.path, andPath: backup.source.path)
                else { throw ProviderMoveError.restoreFailed }
                try manager.removeItem(at: backup.file)
                try? manager.removeItem(at: backup.folder)
            } catch { restored = false }
        }
        if !restored { throw ProviderMoveError.restoreFailed }
        throw error
    }

    for backup in backups {
        try manager.removeItem(at: backup.file)
        try? manager.removeItem(at: backup.folder)
    }
}
