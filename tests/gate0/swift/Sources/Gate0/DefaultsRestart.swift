#if os(Android)
import CHost
import Foundation
import _SwiftUICore

/// Use a new positive marker for each write/read pair. Kill the writer at
/// DONE. A stale file or a second engine in the same process must fail.
@_cdecl("gate0_defaults")
public func defaultsRestart(_ request: Int32) {
    MainActor.assumeIsolated {
        let standard = UserDefaults.standard
        let suite = UserDefaults(suiteName: "gate.defaults.restart")!
        let marker = abs(Int(request))
        let pid = Int(ProcessInfo.processInfo.processIdentifier)
        let stored = AppStorage(wrappedValue: 0, "gate.stored")
        let named = AppStorage(wrappedValue: 0, "gate.stored", store: suite)
        var passed = 0, total = 0
        func check(_ name: String, _ ok: Bool) {
            total += 1
            if ok { passed += 1 }
            sf_log("GATE defaults \(name) \(ok ? "PASS" : "FAIL") marker=\(marker) pid=\(pid)")
        }
        if request > 0 {
            standard.set(pid, forKey: "gate.writer")
            suite.set(marker, forKey: "gate.removed")
            check("standard-sync", standard.synchronize())
            check("suite-sync", suite.synchronize())
            // No synchronize or lifecycle callbacks after these changes.
            standard.set(marker, forKey: "gate.marker")
            suite.set(["pair": [marker, pid]], forKey: "gate.marker")
            suite.removeObject(forKey: "gate.removed")
            stored.wrappedValue = marker
            named.wrappedValue = -marker
        } else {
            let writer = standard.integer(forKey: "gate.writer")
            check("new-process", writer != 0 && writer != pid)
            let id = ProcessInfo.processInfo.environment["SWIFT_HOST_APPLICATION_ID"] ?? ""
            let domain = id.isEmpty ? nil : standard.persistentDomain(forName: id)
            sf_log("GATE defaults info domain=\(id)")
            check("standard", standard.integer(forKey: "gate.marker") == marker && domain?["gate.marker"] as? Int == marker)
            check("suite", suite.dictionary(forKey: "gate.marker")?["pair"] as? [Int] == [marker, writer])
            check("removed", suite.object(forKey: "gate.removed") == nil)
            check("app-storage", stored.wrappedValue == marker)
            check("last-write", named.wrappedValue == -marker)
        }
        sf_log("GATE defaults DONE \(passed)/\(total)")
    }
}
#endif
