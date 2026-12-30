import Foundation

@MainActor
func moveFilesToProvider(_ sources: [URL], directory: URL, backend: (any RenderBackend)?,
                         completion: @escaping @MainActor (Result<[URL], any Error>) -> Void) {
    let backend = UncheckedSendable(backend)
    Task.detached {
        do {
            let move = try ProviderFileMove(sources: sources)
            DispatchQueue.main.async {
                let options = ["destination": [directory.absoluteString], "folder": ["true"], "strictMove": ["true"],
                               "files": move.files.map { $0.copy.path }]
                guard backend.value?.systemActivity("write", options: options, completion: { values in
                    Task.detached {
                        let result = Result { try move.finish(values, directory: directory) }
                        move.discardCopies()
                        DispatchQueue.main.async { completion(result) }
                    }
                }) == true else {
                    move.discardCopies()
                    backend.value?.reportUnsupported("fileMover: document provider writes", path: ViewPath("File dialog"))
                    return completion(.failure(CocoaError(.featureUnsupported)))
                }
            }
        } catch {
            DispatchQueue.main.async {
                if (error as? CocoaError)?.code == .featureUnsupported {
                    backend.value?.reportUnsupported("fileMover: requires app-owned ordinary local files", path: ViewPath("File dialog"))
                }
                completion(.failure(error))
            }
        }
    }
}

private struct ProviderFileMove: Sendable {
    struct Snapshot: Sendable {
        let original: URL
        let copy: URL
        fileprivate let identity: FileIdentity
    }

    let files: [Snapshot]
    private let staging: URL

    init(sources: [URL]) throws {
        let manager = FileManager.default
        var roots = [manager.temporaryDirectory]
        #if os(Android)
        roots.append(manager.homeDirectoryForCurrentUser)
        #endif
        roots = roots.map { $0.standardizedFileURL.resolvingSymlinksInPath() }.filter { $0.path != "/" }
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var names: Set<String> = []
        do {
            files = try sources.map { source in
                guard source.isFileURL else { throw CocoaError(.featureUnsupported) }
                let identity = try FileIdentity(at: source)
                let original = source.standardizedFileURL.resolvingSymlinksInPath()
                guard roots.contains(where: { original.path.hasPrefix($0.path + "/") }) else {
                    throw CocoaError(.featureUnsupported)
                }
                let name = original.lastPathComponent
                guard names.insert(name.lowercased()).inserted else { throw CocoaError(.fileWriteFileExists) }
                let copy = folder.appendingPathComponent(name)
                try manager.copyItem(at: original, to: copy)
                let file = Snapshot(original: original, copy: copy, identity: identity)
                guard matches(file, at: original) else { throw ProviderMoveError.sourceChanged }
                return file
            }
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
        staging = folder
    }

    func discardCopies() { try? FileManager.default.removeItem(at: staging) }

    func finish(_ values: [String]?, directory: URL) throws -> [URL] {
        if values == ["collision"] { throw CocoaError(.fileWriteFileExists) }
        guard let values, values.count == files.count, let provider = directory.host else {
            throw CocoaError(.fileWriteUnknown)
        }
        let urls = values.compactMap(URL.init(string:))
        guard urls.count == files.count, Set(urls).count == files.count,
              urls.allSatisfy({ $0.scheme == "content" && $0.host == provider && $0 != directory }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard files.allSatisfy({ matches($0, at: $0.original) }) else { throw ProviderMoveError.sourceChanged }

        try commitProviderMove(files.map(\.original)) { backups in
            guard zip(files, backups).allSatisfy({ matches($0, at: $1) }) else { throw ProviderMoveError.sourceChanged }
        }
        return urls
    }
}

private struct FileIdentity: Sendable, Equatable {
    let device: UInt64
    let number: UInt64

    init(at file: URL) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular, let device = attrs[.systemNumber] as? NSNumber,
              let number = attrs[.systemFileNumber] as? NSNumber else { throw CocoaError(.featureUnsupported) }
        self.device = device.uint64Value
        self.number = number.uint64Value
    }
}

private func matches(_ file: ProviderFileMove.Snapshot, at current: URL) -> Bool {
    (try? FileIdentity(at: current)) == file.identity
        && FileManager.default.contentsEqual(atPath: current.path, andPath: file.copy.path)
}
