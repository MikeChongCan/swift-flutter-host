#if os(Android)
import CHost
import FlutterBackend
import Foundation
import SwiftUIUIKit
import Synchronization
import _SwiftUICore

struct FoundationBehavior: View {
    @State private var summary = "Checking Foundation"
    @State private var clock = ClockNotifications()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(summary)
            VStack(alignment: .leading, spacing: 8) {
                Text("Gate code L73")
                Text("Room number ") + Text("R42").bold()
                Text("Reference Q18").textSelection(.disabled)
            }
            .textSelection(.enabled)
        }
        .padding(24)
        .onAppear { clock.start() }
        .onDisappear { clock.stop() }
        .task { summary = await Self.run() }
    }

    private static func run() async -> String {
        let samples = FoundationComparison.samples()
        let reference = FoundationComparison.reference
        var matches = 0
        for name in Set(samples.keys).union(reference.keys).sorted() {
            let ok = samples[name] == reference[name]
            if ok { matches += 1 }
            sf_log("GATE foundation-comparison \(name) \(ok ? "PASS" : "FAIL") \(samples[name] ?? "missing") expected=\(reference[name] ?? "missing")")
        }
        sf_log("GATE foundation-comparison DONE \(matches)/\(Set(samples.keys).union(reference.keys).count)")
        checkLocalizationComparison()

        var passed = 0, total = 0
        func check(_ name: String, _ test: () throws -> Bool) {
            total += 1
            let ok = (try? test()) == true
            if ok { passed += 1 }
            sf_log("GATE foundation \(name) \(ok ? "PASS" : "FAIL") \(ok ? "verified" : "unexpected result")")
        }

        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let directory = root.appendingPathComponent("directory", isDirectory: true)
        let nested = directory.appendingPathComponent("nested", isDirectory: true)
        let file = nested.appendingPathComponent("café.txt")
        let bytes = Data("upload snapshot bytes".utf8)
        do {
            try files.createDirectory(at: nested, withIntermediateDirectories: true)
            try files.createDirectory(at: directory.appendingPathComponent("empty"), withIntermediateDirectories: false)
            try bytes.write(to: file)
        } catch {
            sf_log("GATE foundation fixtures FAIL unable to create fixture")
            return "Foundation fixtures failed"
        }

        check("package-replace") {
            let location = root.appendingPathComponent("document", isDirectory: true)
            let initial = try FileWrapper(url: directory)
            try initial.write(to: location, options: .atomic, originalContentsURL: nil)
            let updated = FileWrapper(directoryWithFileWrappers: [
                "chapter": FileWrapper(regularFileWithContents: Data("revision two".utf8)),
            ])
            try updated.write(to: location, options: .atomic, originalContentsURL: location)
            let reopened = try FileWrapper(url: location)
            return reopened.fileWrappers?.count == 1
                && reopened.fileWrappers?["chapter"]?.regularFileContents == Data("revision two".utf8)
                && reopened.matchesContents(of: location)
        }

        check("zip-and-cleanup") {
            var error: NSError?
            var temporary: URL?
            var archive = Data()
            NSFileCoordinator().coordinate(readingItemAt: directory, options: .forUploading, error: &error) {
                temporary = $0
                archive = (try? Data(contentsOf: $0)) ?? Data()
            }
            return error == nil && temporary.map { !files.fileExists(atPath: $0.path) } == true
                && archive.starts(with: [0x50, 0x4b, 3, 4])
                && archive.suffix(22).starts(with: [0x50, 0x4b, 5, 6])
                && archive.range(of: Data("nested/café.txt".utf8)) != nil
                && archive.range(of: Data("empty/".utf8)) != nil
                && archive.range(of: bytes) != nil
        }
        check("upload-regular-file") {
            var error: NSError?
            var temporary: URL?
            var snapshot = Data()
            let destination = root.appendingPathComponent("destination.txt")
            NSFileCoordinator().coordinate(readingItemAt: file, options: .forUploading, writingItemAt: destination, error: &error) { url, output in
                temporary = url
                snapshot = (try? Data(contentsOf: url)) ?? Data()
                try? files.copyItem(at: url, to: output)
            }
            return error == nil && temporary != file && temporary.map { !files.fileExists(atPath: $0.path) } == true
                && snapshot == bytes && (try? Data(contentsOf: destination)) == bytes
        }
        let missing = root.appendingPathComponent("missing")
        check("upload-missing") {
            var error: NSError?
            var called = false
            NSFileCoordinator().coordinate(readingItemAt: missing, options: .forUploading, error: &error) { _ in called = true }
            return !called && error != nil
        }
        check("scope") {
            guard !missing.startAccessingSecurityScopedResource(), file.startAccessingSecurityScopedResource() else { return false }
            file.stopAccessingSecurityScopedResource()
            return true
        }
        check("bookmark-missing") {
            do { _ = try missing.bookmarkData(options: .minimalBookmark); return false }
            catch let error as CocoaError { return error.code == .fileNoSuchFile }
        }
        check("bookmark-round-trip-and-stale") {
            let item = root.appendingPathComponent("bookmark.txt")
            try bytes.write(to: item)
            let bookmark = try item.bookmarkData(options: .minimalBookmark)
            var stale = true
            guard try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) == item, !stale else { return false }
            try files.removeItem(at: item)
            do { _ = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale); return false }
            catch let error as CocoaError { return error.code == .fileNoSuchFile && stale }
        }
        check("backup-exclusion") {
            guard let root = URL.androidNoBackupDirectory else { return false }
            var item = root.appendingPathComponent(UUID().uuidString)
            defer { try? files.removeItem(at: item) }
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try item.setResourceValues(values)
            try bytes.write(to: item, options: .atomic)
            let fresh = URL(fileURLWithPath: item.path)
            let readback = try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey, .fileSizeKey])
            return readback.isExcludedFromBackup == true && readback.fileSize == bytes.count
        }
        // Keep the pair on disk. A second launch checks the persisted mark
        // before touching it, and the restore check reads these files via adb.
        check("backup-private-folder") {
            let fixture = files.homeDirectoryForCurrentUser.appendingPathComponent("backup-check", isDirectory: true)
            let visible = fixture.appendingPathComponent("included")
            let original = fixture.appendingPathComponent("original", isDirectory: true)
            let hidden = fixture.appendingPathComponent("excluded", isDirectory: true)
            func marked(_ item: URL) throws -> Bool? {
                try URL(fileURLWithPath: item.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
            }
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            if !files.fileExists(atPath: hidden.path) {
                try files.createDirectory(at: original, withIntermediateDirectories: true)
                var folder = original
                try folder.setResourceValues(values)
                try files.moveItem(at: original, to: hidden)
            }
            guard try marked(hidden) == true else { return false }
            try bytes.write(to: hidden.appendingPathComponent("child"))
            try bytes.write(to: visible)
            var sibling = visible
            try sibling.setResourceValues(values)
            guard try marked(visible) == true else { return false }
            values.isExcludedFromBackup = false
            try sibling.setResourceValues(values)
            return try marked(visible) == false && marked(hidden) == true
        }
        check("backup-refusal") {
            var item = URL.documentsDirectory.appendingPathComponent(UUID().uuidString)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            do { try item.setResourceValues(values); return false }
            catch let error as CocoaError { return error.code == .featureUnsupported }
        }

        let key = UUID().uuidString
        let standard = UserDefaults.standard
        let suite = "gate-foundation." + UUID().uuidString
        check("defaults-standard") {
            let count = Mutex(0)
            let token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: standard, queue: nil) { _ in
                count.withLock { $0 += 1 }
            }
            defer { NotificationCenter.default.removeObserver(token) }
            standard.set("value", forKey: key)
            let read = standard.string(forKey: key)
            standard.removeObject(forKey: key)
            return read == "value" && count.withLock { $0 } == 2
        }
        check("defaults-suite") {
            guard let defaults = UserDefaults(suiteName: suite) else { return false }
            defer { defaults.removePersistentDomain(forName: suite) }
            let thread = ObjectIdentifier(Thread.current)
            let received = Mutex((count: 0, correctThread: true))
            let token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: nil) { _ in
                received.withLock {
                    $0.count += 1
                    $0.correctThread = $0.correctThread && ObjectIdentifier(Thread.current) == thread
                }
            }
            defer { NotificationCenter.default.removeObserver(token) }
            defaults.set(17, forKey: "value")
            let number = defaults.integer(forKey: "value")
            defaults.set(17, forKey: "value")
            defaults.set(true, forKey: "flag")
            defaults.set(Float(1.25), forKey: "float")
            defaults.set(1.5, forKey: "double")
            let numeric = defaults.bool(forKey: "flag") && defaults.float(forKey: "float") == 1.25 && defaults.double(forKey: "double") == 1.5
            defaults.set(file, forKey: "file")
            let url = defaults.url(forKey: "file")
            defaults.removeObject(forKey: "value")
            defaults.removeObject(forKey: "value")
            defaults.setPersistentDomain(["value": 42], forName: suite)
            let restored = defaults.integer(forKey: "value")
            defaults.removePersistentDomain(forName: suite)
            let otherSuite = suite + ".independent"
            guard let other = UserDefaults(suiteName: otherSuite) else { return false }
            defer { other.removePersistentDomain(forName: otherSuite) }
            other.set(23, forKey: key)
            other.set(true, forKey: "flag")
            let independent = other.integer(forKey: key) == 23 && other.bool(forKey: "flag") && defaults.object(forKey: key) == nil
            return number == 17 && numeric && url == file && restored == 42 && independent
                && received.withLock { $0.count == 10 && $0.correctThread }
        }
        check("defaults-collections") {
            guard let defaults = UserDefaults(suiteName: suite) else { return false }
            defer { defaults.removePersistentDomain(forName: suite) }
            let changes = Mutex(0)
            let token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: nil) { _ in
                changes.withLock { $0 += 1 }
            }
            defer { NotificationCenter.default.removeObserver(token) }
            defaults.set([true, false], forKey: "flags")
            let tree: [[String: Any]] = [["flags": [true, false], "numbers": [4, 7]]]
            defaults.set(tree, forKey: "tree")
            let flags = defaults.array(forKey: "flags") as? [Bool]
            let stored = (defaults.array(forKey: "tree") as? [[String: Any]])?.first
            defaults.setPersistentDomain(["numbers": [4, 7]], forName: suite)
            return flags == [true, false] && (stored?["flags"] as? [Bool]) == flags
                && (stored?["numbers"] as? [Int]) == [4, 7]
                && (defaults.array(forKey: "numbers") as? [Int]) == [4, 7]
                && changes.withLock { $0 } == 3
        }

        let textProvider = NSItemProvider(object: "plain text")
        check("item-hierarchy") {
            textProvider.hasItemConformingToTypeIdentifier(UTType.text.identifier)
                && textProvider.hasItemConformingToTypeIdentifier(UTType.data.identifier)
                && !textProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        }
        let text = try? await textProvider.loadItem(forTypeIdentifier: UTType.text.identifier)
        check("item-async-text") { (text as? NSString).map { $0 as String } == "plain text" }
        let fileProvider = NSItemProvider(contentsOf: file)
        let item = try? await fileProvider?.loadItem(forTypeIdentifier: UTType.url.identifier)
        check("item-async-url") { (item as? NSURL).map { $0 as URL } == file }
        let failing = NSItemProvider()
        failing.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .all) { finish in
            finish(nil, CocoaError(.fileReadNoPermission))
            return nil
        }
        let errorCode: CocoaError.Code?
        do {
            _ = try await failing.loadItem(forTypeIdentifier: UTType.text.identifier)
            errorCode = nil
        } catch {
            errorCode = (error as? CocoaError)?.code
        }
        check("item-async-error") { errorCode == .fileReadNoPermission }
        check("item-file-copy") {
            let result = Mutex((url: Optional<URL>.none, ok: false))
            fileProvider?.loadFileRepresentation(forTypeIdentifier: UTType.text.identifier) { url, error in
                result.withLock {
                    $0.url = url
                    $0.ok = error == nil && url?.lastPathComponent == file.lastPathComponent
                        && url.flatMap { try? Data(contentsOf: $0) } == bytes
                }
            }
            return result.withLock { $0.ok && $0.url.map { !files.fileExists(atPath: $0.path) } == true }
        }

        sf_log("GATE foundation DONE \(passed)/\(total)")
        return "Foundation \(passed)/\(total)"
    }

    private static func checkLocalizationComparison() {
        let expected = LocalizationComparison.reference
        do {
            let root = try LocalizationComparison.makeBundle()
            defer { try? FileManager.default.removeItem(at: root) }
            guard let bundle = Bundle(url: root) else { throw CocoaError(.fileReadCorruptFile) }
            let values = LocalizationComparison.samples(in: bundle)
            let names = Set(values.keys).union(expected.keys).sorted()
            var passed = 0
            for name in names {
                let ok = values[name] == expected[name]
                if ok { passed += 1 }
                sf_log("GATE foundation-localization \(name) \(ok ? "PASS" : "FAIL") \(values[name] ?? "missing") expected=\(expected[name] ?? "missing")")
            }
            sf_log("GATE foundation-localization DONE \(passed)/\(names.count)")
        } catch {
            sf_log("GATE foundation-localization fixture FAIL unable to load localization fixture")
            sf_log("GATE foundation-localization DONE 0/\(expected.count)")
        }
    }
}

@MainActor private final class ClockNotifications {
    private var tokens: [any NSObjectProtocol] = []
    nonisolated private let observed = Mutex<Set<String>>([])

    func start() {
        guard tokens.isEmpty else { return }
        let center = NotificationCenter.default
        let names: [(Notification.Name, Any?, String)] = [
            (UIApplication.significantTimeChangeNotification, UIApplication.shared, "significant-time"),
            (.NSCalendarDayChanged, nil, "calendar-day"),
        ]
        for (name, object, label) in names {
            tokens.append(center.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                let correctThread = Thread.isMainThread
                sf_log("GATE foundation-clock \(label) \(correctThread ? "PASS main-thread" : "FAIL wrong-thread")")
                if correctThread, self?.observed.withLock({ $0.insert(label).inserted && $0.count == 2 }) == true {
                    sf_log("GATE foundation-clock DONE 2/2")
                }
            })
        }
    }

    func stop() {
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        tokens.removeAll()
        observed.withLock { $0.removeAll() }
    }
}
#endif
