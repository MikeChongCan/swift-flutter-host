#if os(Android)
import CHost
import Foundation
import OSLog
import _SwiftUICore

func checkPortability() {
    var passed = 0
    func check(_ name: String, _ test: () throws -> Bool) {
        let ok = (try? test()) == true
        if ok { passed += 1 }
        sf_log("GATE portability \(name) \(ok ? "PASS" : "FAIL")")
    }
    check("json-bool") {
        let values = try JSONSerialization.jsonObject(with: Data("[true,1]".utf8)) as? [NSNumber]
        return values?.map { CFGetTypeID($0) == CFBooleanGetTypeID() } == [true, false]
    }
    let files = FileManager.default
    let base = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: base) }
    let folder = base.appendingPathComponent("folder")
    let filename = "é.txt"
    check("directory-name-bytes") {
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent(filename))
        return try withDirectoryStream(at: folder) { stream in
            while let entry = readdir(stream) {
                let length = Int(entry.pointee.d_namlen)
                if withUnsafeBytes(of: entry.pointee.d_name, { $0.prefix(length).elementsEqual(filename.utf8) }) {
                    return length == filename.utf8.count
                }
            }
            return false
        }
    }
    check("directory-refuses-link") {
        let link = base.appendingPathComponent("alias")
        try files.createSymbolicLink(at: link, withDestinationURL: folder)
        do { return try withDirectoryStream(at: link) { _ in false } }
        catch let error as POSIXError { return error.code == .ELOOP || error.code == .ENOTDIR }
    }
    Logger(subsystem: "gate", category: "portability").notice("Portability checks passed \(passed, privacy: .public)")
    sf_log("GATE portability DONE \(passed)/3")
}
#endif
