// Foundation types that SwiftUI's API mentions but swift-corelibs-foundation lacks
// (`NSItemProvider`, `NSUserActivity`, `FileWrapper`). Built on non-Apple platforms only.
#if !canImport(ObjectiveC)
import Foundation
import UniformTypeIdentifiers

/// Lazily provides data for drag & drop, copy/paste and sharing, by type identifier.
open class NSItemProvider: NSObject, @unchecked Sendable {
    public enum RepresentationVisibility: Int, Sendable { case all, team, group, ownProcess }
    public struct FileOptions: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let openInPlace = FileOptions(rawValue: 1)
    }
    public typealias LoadHandler = (@escaping @Sendable (Data?, (any Error)?) -> Void) -> Progress?
    private typealias FileLoadHandler = (@escaping @Sendable (URL?, Bool, (any Error)?) -> Void) -> Progress?

    private struct Representation {
        let type: String
        var visibility: RepresentationVisibility
        let fileOptions: FileOptions
        let loadData: LoadHandler
        let loadFile: FileLoadHandler?
    }

    private var representations: [Representation] = []
    private var name: String?
    private let lock = NSLock()
    public var suggestedName: String? {
        get { lock.withLock { name } }
        set { lock.withLock { name = newValue } }
    }

    public override init() { super.init() }

    /// Strings, URLs and data, registered under their natural type identifiers.
    public convenience init(object: Any) {
        self.init()
        switch object {
        case let string as String: registerString(string)
        case let string as NSString: registerString(string as String)
        case let url as URL: registerURL(url)
        case let url as NSURL: registerURL(url as URL)
        case let data as Data: registerData(data, type: "public.data")
        default: NSLog("NSItemProvider: unsupported object type. Register a data or file representation.")
        }
    }

    public convenience init?(contentsOf fileURL: URL) {
        guard fileURL.isFileURL, FileManager.default.isReadableFile(atPath: fileURL.path),
              (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        self.init()
        suggestedName = fileURL.lastPathComponent
        let type = UTType(filenameExtension: fileURL.pathExtension) ?? .data
        registerFileRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            completion(fileURL, false, nil)
            return nil
        }
        registerURL(fileURL)
    }

    private func registerString(_ string: String) {
        let data = Data(string.utf8)
        registerData(data, type: "public.utf8-plain-text")
        registerData(data, type: "public.plain-text")
    }

    private func registerURL(_ url: URL) {
        registerData(url.dataRepresentation, type: url.isFileURL ? "public.file-url" : "public.url")
    }

    private func registerData(_ data: Data, type: String) {
        registerDataRepresentation(forTypeIdentifier: type, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
    }

    public var registeredTypeIdentifiers: [String] {
        lock.lock(); defer { lock.unlock() }
        return representations.map(\.type)
    }

    public func registeredTypeIdentifiers(fileOptions: FileOptions) -> [String] {
        lock.withLock { representations.filter { fileOptions.isSubset(of: $0.fileOptions) }.map(\.type) }
    }

    public func hasItemConformingToTypeIdentifier(_ typeIdentifier: String) -> Bool {
        representation(for: typeIdentifier) != nil
    }

    public func hasRepresentationConforming(toTypeIdentifier typeIdentifier: String, fileOptions: FileOptions = []) -> Bool {
        representation(for: typeIdentifier, fileOptions: fileOptions) != nil
    }

    private func representation(for type: String, fileOptions: FileOptions = []) -> Representation? {
        lock.withLock {
            let available = representations.filter { fileOptions.isSubset(of: $0.fileOptions) }
            return available.first { $0.type == type } ?? available.first { Self.conforms($0.type, to: type) }
        }
    }

    private static func conforms(_ concrete: String, to requested: String) -> Bool {
        if concrete == requested { return true }
        guard let concrete = UTType(concrete), let requested = UTType(requested) else { return false }
        return concrete.conforms(to: requested)
    }

    public func registerDataRepresentation(for contentType: UTType, visibility: RepresentationVisibility = .all, loadHandler: @escaping LoadHandler) {
        registerDataRepresentation(forTypeIdentifier: contentType.identifier, visibility: visibility, loadHandler: loadHandler)
    }

    public func registerFileRepresentation(for contentType: UTType, visibility: RepresentationVisibility = .all, openInPlace: Bool = false,
                                           loadHandler: @escaping (@escaping @Sendable (URL?, Bool, (any Error)?) -> Void) -> Progress?) {
        registerFileRepresentation(forTypeIdentifier: contentType.identifier, fileOptions: openInPlace ? .openInPlace : [],
                                   visibility: visibility, loadHandler: loadHandler)
    }

    public func registerDataRepresentation(forTypeIdentifier typeIdentifier: String, visibility: RepresentationVisibility, loadHandler: @escaping LoadHandler) {
        lock.lock(); defer { lock.unlock() }
        representations.append(Representation(type: typeIdentifier, visibility: visibility, fileOptions: [], loadData: loadHandler, loadFile: nil))
    }

    public func registerFileRepresentation(forTypeIdentifier typeIdentifier: String, fileOptions: FileOptions = [], visibility: RepresentationVisibility,
                                           loadHandler: @escaping (@escaping @Sendable (URL?, Bool, (any Error)?) -> Void) -> Progress?) {
        let loadData: LoadHandler = { completion in
            loadHandler { url, _, error in
                if let error { return completion(nil, error) }
                guard let url else { return completion(nil, CocoaError(.fileReadUnknown)) }
                do { completion(try Data(contentsOf: url), nil) }
                catch { completion(nil, error) }
            }
        }
        lock.withLock {
            representations.append(Representation(type: typeIdentifier, visibility: visibility, fileOptions: fileOptions, loadData: loadData, loadFile: loadHandler))
        }
    }

    public func registerObject(_ object: Any, visibility: RepresentationVisibility) {
        let other = NSItemProvider(object: object)
        lock.lock(); defer { lock.unlock() }
        representations += other.representations.map { entry in
            var copy = entry
            copy.visibility = visibility
            return copy
        }
    }

    /// Keep registration order, but strip nonpublic loaders before matching.
    /// A public representation can have the same type as a private one.
    @_spi(FlutterBackend) public func publicRepresentations() -> NSItemProvider? {
        lock.withLock {
            let visible = representations.filter { $0.visibility == .all }
            guard !visible.isEmpty else { return nil }
            let copy = NSItemProvider()
            copy.name = name
            copy.representations = visible
            return copy
        }
    }

    @discardableResult
    public func loadDataRepresentation(for contentType: UTType, completionHandler: @escaping @Sendable (Data?, (any Error)?) -> Void) -> Progress {
        loadDataRepresentation(forTypeIdentifier: contentType.identifier, completionHandler: completionHandler)
    }

    @discardableResult
    public func loadDataRepresentation(forTypeIdentifier typeIdentifier: String, completionHandler: @escaping @Sendable (Data?, (any Error)?) -> Void) -> Progress {
        guard let representation = representation(for: typeIdentifier) else {
            completionHandler(nil, CocoaError(.fileReadUnknown))
            return Progress(totalUnitCount: 0)
        }
        return representation.loadData(completionHandler) ?? Progress(totalUnitCount: 1)
    }

    @discardableResult
    public func loadFileRepresentation(forTypeIdentifier typeIdentifier: String, completionHandler: @escaping @Sendable (URL?, (any Error)?) -> Void) -> Progress {
        loadFile(typeIdentifier, openInPlace: false) { url, _, error in completionHandler(url, error) }
    }

    @discardableResult
    public func loadFileRepresentation(for contentType: UTType, openInPlace: Bool = false,
                                       completionHandler: @escaping @Sendable (URL?, Bool, (any Error)?) -> Void) -> Progress {
        loadFile(contentType.identifier, openInPlace: openInPlace, completionHandler: completionHandler)
    }

    @discardableResult
    public func loadInPlaceFileRepresentation(forTypeIdentifier typeIdentifier: String,
                                              completionHandler: @escaping @Sendable (URL?, Bool, (any Error)?) -> Void) -> Progress {
        loadFile(typeIdentifier, openInPlace: true, completionHandler: completionHandler)
    }

    private func loadFile(_ typeIdentifier: String, openInPlace: Bool,
                          completionHandler: @escaping @Sendable (URL?, Bool, (any Error)?) -> Void) -> Progress {
        let original = openInPlace ? representation(for: typeIdentifier, fileOptions: .openInPlace) : nil
        guard let representation = original ?? representation(for: typeIdentifier) else {
            completionHandler(nil, false, CocoaError(.fileReadUnknown))
            return Progress(totalUnitCount: 0)
        }
        let suffix = UTType(representation.type)?.preferredFilenameExtension
        let name = suggestedName ?? suffix.map { "item." + $0 } ?? "item"
        let deliver: @Sendable (@Sendable (URL) throws -> Void) -> Void = { write in
            let files = FileManager.default
            let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let safeName = !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") && !name.contains(":") && !name.utf8.contains(0)
            let url = directory.appendingPathComponent(safeName ? name : "item")
            do {
                try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                defer { try? files.removeItem(at: directory) }
                try write(url)
                completionHandler(url, false, nil)
            } catch {
                completionHandler(nil, false, error)
            }
        }
        if let loadFile = representation.loadFile {
            let allowOriginal = openInPlace && representation.fileOptions.contains(.openInPlace)
            return loadFile { url, grant, error in
                if let error { return completionHandler(nil, false, error) }
                guard let url else { return completionHandler(nil, false, CocoaError(.fileReadUnknown)) }
                let source = url.resolvingSymlinksInPath()
                guard source.isFileURL, (try? source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                    return completionHandler(nil, false, CocoaError(.fileReadUnknown))
                }
                if grant && allowOriginal {
                    completionHandler(source, true, nil)
                } else {
                    deliver { try FileManager.default.copyItem(at: source, to: $0) }
                }
            } ?? Progress(totalUnitCount: 1)
        }
        return representation.loadData { data, error in
            if let error { return completionHandler(nil, false, error) }
            guard let data else { return completionHandler(nil, false, CocoaError(.fileReadUnknown)) }
            deliver { try data.write(to: $0) }
        } ?? Progress(totalUnitCount: 1)
    }

    /// `loadItem(forTypeIdentifier:options:)`: the item as data, string or URL.
    public func loadItem(forTypeIdentifier typeIdentifier: String, options: [AnyHashable: Any]? = nil, completionHandler: (@Sendable ((any NSSecureCoding)?, (any Error)?) -> Void)?) {
        guard let completionHandler else { return }
        do {
            let representation = try itemRepresentation(for: typeIdentifier, options: options)
            let type = representation.type
            _ = representation.loadData { data, error in
                if let error { return completionHandler(nil, error) }
                guard let data else { return completionHandler(nil, CocoaError(.fileReadUnknown)) }
                do { completionHandler(try Self.decodeItem(data, as: typeIdentifier, from: type), nil) }
                catch { completionHandler(nil, error) }
            }
        } catch {
            completionHandler(nil, error)
        }
    }

    public nonisolated(nonsending) func loadItem(forTypeIdentifier typeIdentifier: String, options: [AnyHashable: Any]? = nil) async throws -> any NSSecureCoding {
        let representation = try itemRepresentation(for: typeIdentifier, options: options)
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            _ = representation.loadData { data, error in
                if let error { continuation.resume(throwing: error) }
                else if let data { continuation.resume(returning: data) }
                else { continuation.resume(throwing: CocoaError(.fileReadUnknown)) }
            }
        }
        return try Self.decodeItem(data, as: typeIdentifier, from: representation.type)
    }

    private func itemRepresentation(for type: String, options: [AnyHashable: Any]?) throws -> Representation {
        guard options?.isEmpty != false else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "NSItemProvider.loadItem options are unsupported"])
        }
        guard let representation = representation(for: type) else { throw CocoaError(.fileReadUnknown) }
        return representation
    }

    private static func decodeItem(_ data: Data, as requested: String, from type: String) throws -> any NSSecureCoding {
        if conforms(requested, to: UTType.url.identifier) {
            guard let url = URL(dataRepresentation: data, relativeTo: nil),
                  !conforms(requested, to: UTType.fileURL.identifier) || url.isFileURL else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return url as NSURL
        }
        if conforms(requested, to: UTType.text.identifier) {
            let isUTF16 = type == UTType.utf16PlainText.identifier || type == UTType.utf16ExternalPlainText.identifier
            guard let string = String(data: data, encoding: isUTF16 ? .utf16 : .utf8) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return string as NSString
        }
        return data as NSData
    }

    public func canLoadObject(ofClass aClass: Any.Type) -> Bool {
        if aClass == String.self || aClass == NSString.self { return hasItemConformingToTypeIdentifier(UTType.text.identifier) }
        if aClass == URL.self || aClass == NSURL.self { return hasItemConformingToTypeIdentifier(UTType.url.identifier) }
        return false
    }

    /// Strings and URLs (`loadObject(ofClass: String.self)` / `URL.self`).
    @discardableResult
    public func loadObject<T>(ofClass aClass: T.Type, completionHandler: @escaping @Sendable (T?, (any Error)?) -> Void) -> Progress {
        let requested: UTType
        switch aClass {
        case is String.Type, is NSString.Type: requested = .text
        case is URL.Type, is NSURL.Type: requested = .url
        default:
            completionHandler(nil, CocoaError(.fileReadUnknown))
            return Progress(totalUnitCount: 0)
        }
        guard let representation = representation(for: requested.identifier) else {
            completionHandler(nil, CocoaError(.fileReadUnknown))
            return Progress(totalUnitCount: 0)
        }
        let type = representation.type
        return representation.loadData { data, error in
            if let error { return completionHandler(nil, error) }
            guard let data else { return completionHandler(nil, CocoaError(.fileReadUnknown)) }
            do {
                let item = try Self.decodeItem(data, as: requested.identifier, from: type)
                completionHandler(item as? T, nil)
            } catch { completionHandler(nil, error) }
        } ?? Progress(totalUnitCount: 1)
    }
}

public typealias NSItemProviderRepresentationVisibility = NSItemProvider.RepresentationVisibility
public typealias NSItemProviderFileOptions = NSItemProvider.FileOptions

/// Activity state for handoff / state restoration (`userActivity`, `onContinueUserActivity`).
open class NSUserActivity: NSObject, @unchecked Sendable {
    public let activityType: String
    open var title: String?
    open var userInfo: [AnyHashable: Any]?
    open var requiredUserInfoKeys: Set<String>?
    open var webpageURL: URL?
    open var referrerURL: URL?
    open var expirationDate: Date?
    open var keywords: Set<String> = []
    open var targetContentIdentifier: String?
    open var persistentIdentifier: String?
    open var isEligibleForHandoff = true
    open var isEligibleForSearch = false
    open var isEligibleForPublicIndexing = false
    open var isEligibleForPrediction = false
    open var needsSave = false

    public init(activityType: String) {
        self.activityType = activityType
        super.init()
    }

    open func addUserInfoEntries(from otherDictionary: [AnyHashable: Any]) {
        var info = userInfo ?? [:]
        for (key, value) in otherDictionary { info[key] = value }
        userInfo = info
    }

    open func becomeCurrent() {}
    open func resignCurrent() {}
    open func invalidate() {}
}

/// A file or directory tree in memory (`FileDocument`).
open class FileWrapper: NSObject, @unchecked Sendable {
    public struct ReadingOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let immediate = ReadingOptions(rawValue: 1)
        public static let withoutMapping = ReadingOptions(rawValue: 2)
    }
    public struct WritingOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let atomic = WritingOptions(rawValue: 1)
        public static let withNameUpdating = WritingOptions(rawValue: 2)
    }

    private enum Kind { case regular(Data), directory([String: FileWrapper]), symbolicLink(URL) }
    private var kind: Kind
    open var filename: String?
    open var preferredFilename: String?
    open var fileAttributes: [String: Any] = [:]

    public init(regularFileWithContents contents: Data) {
        kind = .regular(contents)
        super.init()
    }

    public init(directoryWithFileWrappers childrenByPreferredName: [String: FileWrapper]) {
        kind = .directory(childrenByPreferredName)
        super.init()
        for (name, child) in childrenByPreferredName where child.preferredFilename == nil { child.preferredFilename = name }
    }

    public init(symbolicLinkWithDestinationURL url: URL) {
        kind = .symbolicLink(url)
        super.init()
    }

    public init(url: URL, options: ReadingOptions = []) throws {
        let manager = FileManager.default
        let attributes = try manager.attributesOfItem(atPath: url.path)
        fileAttributes = Dictionary(uniqueKeysWithValues: attributes.map { ($0.key.rawValue, $0.value) })
        let type = attributes[.type] as? FileAttributeType
        if type == .typeSymbolicLink {
            let destination = try manager.destinationOfSymbolicLink(atPath: url.path)
            kind = .symbolicLink(URL(fileURLWithPath: destination))
        } else if type == .typeDirectory {
            var children: [String: FileWrapper] = [:]
            for name in try manager.contentsOfDirectory(atPath: url.path) {
                children[name] = try FileWrapper(url: url.appendingPathComponent(name), options: options)
            }
            kind = .directory(children)
        } else {
            kind = .regular(try Data(contentsOf: url))
        }
        super.init()
        filename = url.lastPathComponent
        preferredFilename = url.lastPathComponent
    }

    open var isRegularFile: Bool { if case .regular = kind { return true }; return false }
    open var isDirectory: Bool { if case .directory = kind { return true }; return false }
    open var isSymbolicLink: Bool { if case .symbolicLink = kind { return true }; return false }

    open var regularFileContents: Data? { if case .regular(let data) = kind { return data }; return nil }
    open var fileWrappers: [String: FileWrapper]? { if case .directory(let children) = kind { return children }; return nil }
    open var symbolicLinkDestinationURL: URL? { if case .symbolicLink(let url) = kind { return url }; return nil }
    open var serializedRepresentation: Data? { regularFileContents }

    @discardableResult
    open func addFileWrapper(_ child: FileWrapper) -> String {
        guard case .directory(var children) = kind else { return "" }
        let preferred = child.preferredFilename ?? child.filename ?? UUID().uuidString
        var name = preferred
        var index = 1
        while children[name] != nil {
            name = "\(index)-\(preferred)"
            index += 1
        }
        children[name] = child
        kind = .directory(children)
        return name
    }

    @discardableResult
    open func addRegularFile(withContents data: Data, preferredFilename fileName: String) -> String {
        let child = FileWrapper(regularFileWithContents: data)
        child.preferredFilename = fileName
        return addFileWrapper(child)
    }

    open func removeFileWrapper(_ child: FileWrapper) {
        guard case .directory(var children) = kind else { return }
        children = children.filter { $0.value !== child }
        kind = .directory(children)
    }

    open func keyForChildFileWrapper(_ child: FileWrapper) -> String? {
        fileWrappers?.first { $0.value === child }?.key
    }

    open func matchesContents(of url: URL) -> Bool {
        let manager = FileManager.default
        guard let attributes = try? manager.attributesOfItem(atPath: url.path),
              let type = attributes[.type] as? FileAttributeType else { return false }
        switch kind {
        case .regular:
            // FileWrapper compares metadata. Do not read a second copy of the document.
            guard type == .typeRegular,
                  let modified = fileAttributes[FileAttributeKey.modificationDate.rawValue] as? Date else { return false }
            let permissions = fileAttributes[FileAttributeKey.posixPermissions.rawValue] as? NSNumber
            return modified == attributes[.modificationDate] as? Date && permissions == attributes[.posixPermissions] as? NSNumber
        case .symbolicLink(let target):
            guard type == .typeSymbolicLink,
                  let path = try? manager.destinationOfSymbolicLink(atPath: url.path) else { return false }
            return target == URL(fileURLWithPath: path)
        case .directory(let children):
            guard type == .typeDirectory,
                  let names = try? manager.contentsOfDirectory(atPath: url.path) else { return false }
            return names.count == children.count && names.allSatisfy { name in
                children[name]?.matchesContents(of: url.appendingPathComponent(name)) == true
            }
        }
    }

    open func read(from url: URL, options: ReadingOptions = []) throws {
        let replacement = try FileWrapper(url: url, options: options)
        kind = replacement.kind
        fileAttributes = replacement.fileAttributes
    }

    open func write(to url: URL, options: WritingOptions = [], originalContentsURL: URL?) throws {
        let manager = FileManager.default
        switch kind {
        case .regular(let data):
            try data.write(to: url, options: options.contains(.atomic) ? .atomic : [])
        case .directory(let children):
            let atomic = options.contains(.atomic)
            let folder = atomic ? url.deletingLastPathComponent()
                .appendingPathComponent(".swiftui-write-" + UUID().uuidString, isDirectory: true) : url
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { if atomic { try? manager.removeItem(at: folder) } }
            for (name, child) in children {
                try child.write(to: folder.appendingPathComponent(name), options: options.subtracting(.atomic), originalContentsURL: nil)
            }
            if atomic {
                if manager.fileExists(atPath: url.path) {
                    try Self.exchangePackage(folder, with: url)
                } else {
                    try manager.moveItem(at: folder, to: url)
                }
            }
        case .symbolicLink(let destination):
            try manager.createSymbolicLink(at: url, withDestinationURL: destination)
        }
        if options.contains(.withNameUpdating) { filename = url.lastPathComponent }
    }

    // A remove followed by a rename can lose the last complete document
    // if the app dies between them. Exchange two directory entries instead.
    private static func exchangePackage(_ folder: URL, with destination: URL) throws {
        let unsupported = CocoaError(.featureUnsupported, userInfo: [
            NSLocalizedDescriptionKey: "This system cannot atomically replace an existing file package."
        ])
        #if os(Linux) || os(Android)
        #if os(Android)
        // Bionic only exposes renameat2 from API 30. Do not try a syscall
        // on older Android versions where seccomp can end the process.
        guard android_get_device_api_level() >= 30 else { throw unsupported }
        #endif
        typealias Rename = @convention(c) (Int32, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>, UInt32) -> Int32
        guard let symbol = dlsym(nil, "renameat2") else { throw unsupported }
        let exchange = unsafeBitCast(symbol, to: Rename.self)
        let result = try folder.withUnsafeFileSystemRepresentation { source in
            try destination.withUnsafeFileSystemRepresentation { target in
                guard let source, let target else { throw CocoaError(.fileWriteInvalidFileName) }
                return exchange(AT_FDCWD, source, AT_FDCWD, target, 2 /* RENAME_EXCHANGE */)
            }
        }
        if result != 0 {
            let code = errno
            if code == ENOSYS || code == EOPNOTSUPP || code == EINVAL { throw unsupported }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        #else
        throw unsupported
        #endif
    }
}
/// Inline Markdown styling of an attributed string's runs (Apple's Foundation declares it; swift-foundation
/// keeps it to Apple platforms).
/// Joins items into a list in the user's language (`ListFormatter`, which swift-corelibs-foundation lacks): English's
/// "A, B, and C" here, the form Apple's gives for English.
open class ListFormatter: Formatter, @unchecked Sendable {
    public class func localizedString(byJoining strings: [String]) -> String {
        switch strings.count {
        case 0: return ""
        case 1: return strings[0]
        case 2: return "\(strings[0]) and \(strings[1])"
        default: return strings.dropLast().joined(separator: ", ") + ", and " + strings[strings.count - 1]
        }
    }

    open func string(from items: [Any]) -> String? {
        Self.localizedString(byJoining: items.map { "\($0)" })
    }

    open override func string(for obj: Any?) -> String? {
        (obj as? [Any]).flatMap { string(from: $0) }
    }
}

public struct InlinePresentationIntent: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let emphasized = InlinePresentationIntent(rawValue: 1 << 0)
    public static let stronglyEmphasized = InlinePresentationIntent(rawValue: 1 << 1)
    public static let code = InlinePresentationIntent(rawValue: 1 << 2)
    public static let strikethrough = InlinePresentationIntent(rawValue: 1 << 5)
    public static let softBreak = InlinePresentationIntent(rawValue: 1 << 6)
    public static let lineBreak = InlinePresentationIntent(rawValue: 1 << 7)
    public static let inlineHTML = InlinePresentationIntent(rawValue: 1 << 8)
    public static let blockHTML = InlinePresentationIntent(rawValue: 1 << 9)
}

extension AttributeScopes {
    /// Foundation attributes Apple's scope has and swift-foundation's lacks (`run.inlinePresentationIntent`).
    public struct PortableFoundationAttributes: AttributeScope {
        public enum InlinePresentationIntentAttribute: CodableAttributedStringKey {
            public typealias Value = InlinePresentationIntent
            public static let name = "NSInlinePresentationIntent"
        }
        public let inlinePresentationIntent: InlinePresentationIntentAttribute
    }
}

extension AttributeDynamicLookup {
    public subscript<T: AttributedStringKey>(dynamicMember keyPath: KeyPath<AttributeScopes.PortableFoundationAttributes, T>) -> T {
        self[T.self]
    }
}

extension NotificationCenter {
    /// Posted notifications as they come, for as long as the sequence is iterated (Apple's
    /// `NotificationCenter.notifications(named:object:)`, which Foundation has only on Apple platforms).
    public func notifications(named name: Notification.Name, object: AnyObject? = nil) -> AsyncStream<Notification> {
        AsyncStream { continuation in
            let observer = ObserverToken(addObserver(forName: name, object: object, queue: nil) {
                nonisolated(unsafe) let notification = $0
                continuation.yield(notification)
            })
            continuation.onTermination = { [weak self] _ in self?.removeObserver(observer.token) }
        }
    }

    /// The observer, which only `removeObserver` touches again.
    private struct ObserverToken: @unchecked Sendable {
        let token: any NSObjectProtocol
        init(_ token: any NSObjectProtocol) { self.token = token }
    }
}
#endif
