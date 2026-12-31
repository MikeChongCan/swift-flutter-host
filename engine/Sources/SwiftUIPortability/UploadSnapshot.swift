#if !canImport(ObjectiveC)
import Foundation

enum UploadSnapshot {
    static func withURL(_ source: URL, _ reader: (URL) -> Void) throws {
        guard source.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let files = FileManager.default
        let type = try files.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType
        guard type == .typeRegular || type == .typeDirectory else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "Upload snapshots require a regular file or directory"])
        }
        let staging = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: staging) }
        if type == .typeDirectory {
            let archive = staging.appendingPathComponent("upload.zip")
            try ZIP.write(contentsOf: source, to: archive, excluding: staging)
            reader(archive)
        } else {
            let snapshot = staging.appendingPathComponent(source.lastPathComponent)
            try files.copyItem(at: source, to: snapshot)
            reader(snapshot)
        }
    }
}

/// ZIP Stored entries. A sequential reader needs each length in the local
/// header, since uncompressed data has no end marker. Fill it in after copying.
private struct ZIP {
    private static let flags: UInt16 = 1 << 11 // UTF-8
    private static let crcTable: [UInt32] = (0..<256).map { byte in
        (0..<8).reduce(UInt32(byte)) { crc, _ in
            crc & 1 == 0 ? crc >> 1 : (crc >> 1) ^ 0xedb88320
        }
    }

    private let output: FileHandle
    private var entries: [Data] = []

    static func write(contentsOf directory: URL, to archive: URL, excluding staging: URL) throws {
        guard FileManager.default.createFile(atPath: archive.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let file = try FileHandle(forWritingTo: archive)
        defer { try? file.close() }
        var zip = ZIP(output: file)
        try zip.appendTree(directory, prefix: "", excluding: staging.resolvingSymlinksInPath().path)
        try zip.finish()
        try file.close()
    }

    private mutating func appendTree(_ item: URL, prefix: String, excluding staging: String) throws {
        guard item.resolvingSymlinksInPath().path != staging else { return }
        let files = FileManager.default
        let type = try files.attributesOfItem(atPath: item.path)[.type] as? FileAttributeType
        let name = item.lastPathComponent
        guard type == .typeRegular || type == .typeDirectory,
              !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"), !name.contains(":") else {
            throw CocoaError(.featureUnsupported, userInfo: [
                NSLocalizedDescriptionKey: "ZIP snapshots require regular files, directories and portable names"
            ])
        }
        // Include the coordinated directory itself, even when it is empty.
        let isDirectory = type == .typeDirectory
        let entry = prefix + name + (isDirectory ? "/" : "")
        try append(item, name: entry, isDirectory: isDirectory)
        if isDirectory {
            for child in try files.contentsOfDirectory(atPath: item.path).sorted() {
                try appendTree(item.appendingPathComponent(child), prefix: entry, excluding: staging)
            }
        }
    }

    private mutating func append(_ source: URL, name: String, isDirectory: Bool) throws {
        let path = Data(name.utf8)
        let length = try Self.count(path.count)
        guard entries.count < Int(UInt16.max) - 1 else { throw Self.tooLarge() }
        let offset = try Self.offset(output.offset())
        var header = Data()
        header.put(UInt32(0x04034b50))
        writeFields(to: &header, length: length, crc: 0, size: 0)
        header.append(path)
        try output.write(contentsOf: header)

        var crc: UInt32 = .max
        var bytes: UInt64 = 0
        if !isDirectory {
            let file = try FileHandle(forReadingFrom: source)
            defer { try? file.close() }
            while let chunk = try file.read(upToCount: 65_536), !chunk.isEmpty {
                bytes += UInt64(chunk.count)
                _ = try Self.offset(bytes)
                for byte in chunk { crc = (crc >> 8) ^ Self.crcTable[Int(UInt8(truncatingIfNeeded: crc) ^ byte)] }
                try output.write(contentsOf: chunk)
            }
        }
        crc = ~crc
        let size = try Self.offset(bytes)
        if size > 0 {
            let end = try output.offset()
            var fields = Data()
            fields.put(crc)
            fields.put(size)
            fields.put(size)
            // The local CRC and both sizes start 14 bytes after the signature begins.
            try output.seek(toOffset: UInt64(offset) + 14)
            try output.write(contentsOf: fields)
            try output.seek(toOffset: end)
        }

        var entry = Data()
        entry.put(UInt32(0x02014b50))
        entry.put(UInt16(20)) // made by ZIP 2.0, DOS attributes
        writeFields(to: &entry, length: length, crc: crc, size: size)
        entry.put(UInt16(0)) // comment length
        entry.put(UInt16(0)) // disk
        entry.put(UInt16(0)) // internal attributes
        entry.put(UInt32(isDirectory ? 0x10 : 0))
        entry.put(offset)
        entry.append(path)
        entries.append(entry)
    }

    private func writeFields(to header: inout Data, length: UInt16, crc: UInt32, size: UInt32) {
        header.put(UInt16(20)) // extract with ZIP 2.0
        header.put(Self.flags)
        header.put(UInt16(0)) // Stored
        header.put(UInt16(0)) // time
        header.put(UInt16(33)) // 1980-01-01
        header.put(crc)
        header.put(size)
        header.put(size)
        header.put(length)
        header.put(UInt16(0)) // extra length
    }

    private func finish() throws {
        let start = try Self.offset(output.offset())
        for entry in entries { try output.write(contentsOf: entry) }
        let end = try Self.offset(output.offset())
        var trailer = Data()
        trailer.put(UInt32(0x06054b50))
        trailer.put(UInt16(0)) // disk
        trailer.put(UInt16(0)) // directory disk
        trailer.put(try Self.count(entries.count))
        trailer.put(try Self.count(entries.count))
        trailer.put(end - start)
        trailer.put(start)
        trailer.put(UInt16(0)) // comment length
        try output.write(contentsOf: trailer)
    }

    private static func count(_ value: Int) throws -> UInt16 {
        guard let count = UInt16(exactly: value) else { throw tooLarge() }
        return count
    }

    private static func offset(_ value: UInt64) throws -> UInt32 {
        guard let offset = UInt32(exactly: value), offset != .max else { throw tooLarge() }
        return offset
    }

    private static func tooLarge() -> CocoaError {
        CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "Upload snapshot exceeds the ZIP size limit"])
    }
}

private extension Data {
    mutating func put<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}
#endif
