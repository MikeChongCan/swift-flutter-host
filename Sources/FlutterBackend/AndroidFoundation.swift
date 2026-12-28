#if os(Android)
import Android
import CHost
import Foundation

extension URL {
    /// The directory that Android excludes from system backup and device transfer.
    public static var androidNoBackupDirectory: URL? {
        guard let path = getenv("SWIFT_HOST_NO_BACKUP"), path.pointee != 0 else { return nil }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    private var isInAndroidNoBackupDirectory: Bool {
        guard isFileURL, let root = Self.androidNoBackupDirectory?.resolvingSymlinksInPath().path else { return false }
        let files = FileManager.default
        var ancestor = standardizedFileURL
        // The exclusion can be requested before writing a new file. Find the
        // first existing ancestor and reject dangling links on the way up.
        while !files.fileExists(atPath: ancestor.path) {
            if (try? files.attributesOfItem(atPath: ancestor.path)[.type] as? FileAttributeType) == .typeSymbolicLink {
                return false
            }
            let parent = ancestor.deletingLastPathComponent()
            guard parent.path != ancestor.path else { return false }
            ancestor = parent
        }
        let path = ancestor.resolvingSymlinksInPath().path
        return path == root || path.hasPrefix(root + "/")
    }

    private func backupMark(_ operation: Int32) throws -> Bool {
        let bytes = Array(path.utf8)
        let result = isFileURL && !bytes.contains(0)
            ? bytes.withUnsafeBufferPointer { sf_backup_mark($0.baseAddress, Int32($0.count), operation) }
            : -1
        guard result >= 0 else {
            let reason = result == -2
                ? "Call SwiftBackupAgent.backupFiles(this, output) in onFullBackup for existing marks. To set new exclusions, install dev.swift_host.SwiftBackupAgent with android:fullBackupOnly=true."
                : "Android could not verify the backup exclusion. Use an existing app file or URL.androidNoBackupDirectory."
            throw CocoaError(.featureUnsupported, userInfo: [NSURLErrorKey: self, NSLocalizedDescriptionKey: reason])
        }
        return result == 1
    }

    // The Android linker rewrites the pinned Foundation calls, before the
    // Swift code is loaded. Calling the original preserves other resource keys.
    @_silgen_name("__real_$s20FoundationEssentials3URLV0A0E17setResourceValuesyyAD011URLResourceF0VKF")
    private mutating func foundationSetResourceValues(_ values: URLResourceValues) throws

    @_silgen_name("__wrap_$s20FoundationEssentials3URLV0A0E17setResourceValuesyyAD011URLResourceF0VKF")
    mutating func androidSetResourceValues(_ values: URLResourceValues) throws {
        guard let excluded = values.isExcludedFromBackup else {
            try foundationSetResourceValues(values)
            return
        }
        if isInAndroidNoBackupDirectory {
            guard excluded else {
                throw CocoaError(.featureUnsupported, userInfo: [
                    NSURLErrorKey: self, NSLocalizedDescriptionKey: "Android always excludes its no-backup directory."
                ])
            }
        } else {
            _ = try backupMark(excluded ? 1 : 0)
        }
        var remaining = values
        remaining.isExcludedFromBackup = nil
        if !remaining.allValues.isEmpty { try foundationSetResourceValues(remaining) }
    }

    @_silgen_name("__real_$s20FoundationEssentials3URLV0A0E14resourceValues7forKeysAD011URLResourceE0VShyAD0H3KeyVG_tKF")
    private func foundationResourceValues(forKeys keys: Set<URLResourceKey>) throws -> URLResourceValues

    @_silgen_name("__wrap_$s20FoundationEssentials3URLV0A0E14resourceValues7forKeysAD011URLResourceE0VShyAD0H3KeyVG_tKF")
    func androidResourceValues(forKeys keys: Set<URLResourceKey>) throws -> URLResourceValues {
        var values = try foundationResourceValues(forKeys: keys)
        if keys.contains(.isExcludedFromBackupKey) {
            values.isExcludedFromBackup = try isInAndroidNoBackupDirectory || backupMark(-1)
        }
        return values
    }
}

extension UserDefaults {
    // The numeric, Boolean, and URL setters use the object setter in the
    // pinned Android SDK. Foundation handles domain-wide writes itself.
    @_silgen_name("__real_$s10Foundation12UserDefaultsC3set_6forKeyyypSg_SStF")
    private func foundationSet(_ value: Any?, forKey key: String)

    @_silgen_name("__wrap_$s10Foundation12UserDefaultsC3set_6forKeyyypSg_SStF")
    func androidSet(_ value: Any?, forKey key: String) {
        postChange(for: key) { foundationSet(value, forKey: key) }
    }

    @_silgen_name("__real_$s10Foundation12UserDefaultsC12removeObject6forKeyySS_tF")
    private func foundationRemoveObject(forKey key: String)

    @_silgen_name("__wrap_$s10Foundation12UserDefaultsC12removeObject6forKeyySS_tF")
    func androidRemoveObject(forKey key: String) {
        postChange(for: key) { foundationRemoveObject(forKey: key) }
    }

    private func postChange(for key: String, _ write: () -> Void) {
        let previous = object(forKey: key).map { $0 as AnyObject }
        write()
        let current = object(forKey: key).map { $0 as AnyObject }
        let unchanged = (previous as? NSObject)?.isEqual(current) ?? (previous == nil && current == nil)
        if !unchanged { NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: self) }
    }
}
#endif
