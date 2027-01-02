import CHost
import Foundation
#if os(Android)
import Android
import SwiftUIUIKit
#endif

/// Deliver clock and zone changes on the next main-thread call from Dart.
@MainActor enum HostTimeZone {
    static var defaults = TimeZoneDefaults()

    #if os(Android) || os(Windows)
    private static var started = false

    /// Before app_setup can construct its first formatter.
    static func prepare() {
        defaults.prepare(log: HostLog.write)
    }
    #endif

    static func start() {
        #if os(Android) || os(Windows)
        guard !started else { return }
        started = true
        watch()
        #if os(Android)
        checkPhone()
        #else
        refreshWindows()
        #endif
        #endif
    }

    #if os(Android) || os(Windows)
    private nonisolated static func watch() {
        sf_time_zone_changes { changes in
            DispatchQueue.main.async { MainActor.assumeIsolated { HostTimeZone.receive(changes) } }
        }
    }

    private static func receive(_ changes: Int32) {
        #if os(Windows)
        refreshWindows()
        #else
        if changes & Int32(SF_TIME_ZONE_CHANGED) != 0 || defaults.fixedOffsetChanged { follow() }
        if changes & Int32(SF_CALENDAR_DAY_CHANGED) != 0 {
            NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
        }
        if changes != 0 {
            NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: UIApplication.shared)
        }
        #endif
    }
    #endif

    #if os(Windows)
    static func refreshWindows() {
        if sf_refresh_time_zone() || defaults.fixedOffsetChanged { follow() }
    }
    #elseif os(Android)
    private static func checkPhone() {
        var now = time(nil)
        var local = tm()
        let offset = localtime_r(&now, &local) == nil ? nil : Int(local.tm_gmtoff)
        func value(_ key: String) -> String? { getenv(key).map { String(cString: $0) } }
        check(wanted: value("TZFILE"), systemOffset: offset, phoneRules: value("SWIFT_HOST_PHONE_RULES"),
              expected: value("SWIFT_HOST_ZONE_RULES"), loaded: TimeZone.timeZoneDataVersion)
    }
    #endif

    /// The system's zone is another one. TZFILE says which.
    static func follow(
        session: Session? = Session.current,
        formatterZone: (TimeZone) -> TimeZone? = TimeZoneDefaults.supported,
        log: (String) -> Void = { HostLog.write($0) }
    ) {
        defaults.follow(formatterZone: formatterZone, log: log)
        session?.followTimeZone()
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        #if os(Android)
        checkPhone()
        #endif
    }

    /// Compare Foundation with the zone the phone gave us and the C library's seconds from GMT now.
    static func check(
        wanted: String?, systemOffset: Int?, phoneRules: String? = nil, expected: String? = nil,
        loaded: String? = nil, log: (String) -> Void = { HostLog.write($0) }
    ) {
        if let loaded, let expected, loaded != expected {
            log("error: Swift loaded time zone rules \(loaded), expected \(expected)")
        }
        guard let wanted else { return }
        let current = TimeZone.current
        if TimeZone(identifier: wanted) == nil {
            log("error: Foundation does not know the time zone \"\(wanted)\" of this phone: dates are shown in \(current.identifier)")
        } else if let systemOffset, current.secondsFromGMT() != systemOffset {
            let versions = "Swift rules \(loaded ?? "unknown"), phone rules \(phoneRules ?? "unknown")"
            log("warning: \(wanted) is \(current.secondsFromGMT()) seconds from GMT in Foundation and \(systemOffset) on the phone (\(versions))")
        }
    }
}
