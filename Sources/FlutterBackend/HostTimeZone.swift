import CHost
import Foundation
#if os(Android)
import Android
import SwiftUIUIKit
#endif

/// Android tells the host when the zone changes. Foundation caches it, and CoreFoundation reads TZFILE only at launch.
@MainActor enum HostTimeZone {
    /// The default zone while no one but the system has chosen it. We keep it ourselves: TimeZone.current can be the new zone
    /// already before follow(), because Foundation drops its copy at other times too.
    static var systemDefault: TimeZone?
    #if os(Android)
    private static var started = false
    #endif

    /// Once per process, before the app's first view.
    static func start() {
        #if os(Android)
        guard !started else { return }
        started = true
        let zone = TimeZone.current
        systemDefault = NSTimeZone.default
        // CoreFoundation already read TZFILE at launch if it knows this zone.
        if !known(zone.identifier) {
            setDefault(zone, isKnownToCoreFoundation: { _ in false }, log: HostLog.write)
        }
        watch()
        checkPhone()
        #endif
    }

    #if os(Android)
    private nonisolated static func watch() {
        sf_time_zone_changes { changes in
            // The main queue runs inside the next call from Dart.
            DispatchQueue.main.async { MainActor.assumeIsolated { HostTimeZone.receive(changes) } }
        }
    }

    private static func receive(_ changes: Int32) {
        if changes & Int32(SF_TIME_ZONE_CHANGED) != 0 { follow() }
        if changes & Int32(SF_CALENDAR_DAY_CHANGED) != 0 {
            NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
        }
        if changes != 0 {
            NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: UIApplication.shared)
        }
    }

    private static func checkPhone() {
        var now = time(nil)
        var local = tm()
        let offset = localtime_r(&now, &local) == nil ? nil : Int(local.tm_gmtoff)
        check(wanted: getenv("TZFILE").map { String(cString: $0) }, systemOffset: offset)
    }
    #endif

    /// The system's zone is another one. TZFILE says which.
    static func follow(
        session: Session? = Session.current,
        isKnownToCoreFoundation: (String) -> Bool = known,
        log: (String) -> Void = { HostLog.write($0) }
    ) {
        let followsSystem = NSTimeZone.default == systemDefault
        NSTimeZone.resetSystemTimeZone()
        let new = TimeZone.current
        if followsSystem {
            setDefault(new, isKnownToCoreFoundation: isKnownToCoreFoundation, log: log)
        }
        session?.followTimeZone()
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        #if os(Android)
        checkPhone()
        #endif
    }

    static func setDefault(_ zone: TimeZone, isKnownToCoreFoundation: (String) -> Bool, log: (String) -> Void) {
        // Setting a name CoreFoundation cannot load crashes the process.
        let value: TimeZone
        if isKnownToCoreFoundation(zone.identifier) {
            value = zone
        } else {
            value = TimeZone(secondsFromGMT: zone.secondsFromGMT())!
            log("error: CoreFoundation does not know \(zone.identifier). DateFormatter and Calendar.current use today's fixed offset from GMT and will miss daylight saving changes")
        }
        NSTimeZone.default = value
        systemDefault = value
    }

    private nonisolated static func known(_ id: String) -> Bool {
        #if os(Android)
        if id.hasPrefix("GMT"), [3, 6, 8].contains(id.utf8.count) { return true }
        // Android's tzdata index pads each name to 40 bytes.
        var name = Data(id.utf8)
        guard !name.isEmpty, name.count <= 40 else { return false }
        name.append(Data(count: 40 - name.count))
        for file in ["/data/misc/zoneinfo/current/tzdata", "/system/usr/share/zoneinfo/tzdata"] {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: file), options: .mappedIfSafe),
               data.range(of: name) != nil { return true }
        }
        return false
        #else
        return true
        #endif
    }

    /// Compare Foundation with the zone the phone gave us and the C library's seconds from GMT now.
    static func check(wanted: String?, systemOffset: Int?, log: (String) -> Void = { HostLog.write($0) }) {
        guard let wanted else { return }
        let current = TimeZone.current
        if TimeZone(identifier: wanted) == nil {
            log("error: Foundation does not know the time zone \"\(wanted)\" of this phone: dates are shown in \(current.identifier)")
        } else if let systemOffset, current.secondsFromGMT() != systemOffset {
            log("error: the time zone \(wanted) is \(current.secondsFromGMT()) seconds from GMT in Foundation and \(systemOffset) on the phone: dates are wrong")
        }
    }
}
