import Foundation
#if os(Android)
import CHost
#endif

/// Foundation has two caches. TimeZone and Calendar read Swift's default.
/// DateFormatter reads CoreFoundation's, which can still be GMT on Windows.
struct TimeZoneDefaults {
    private var installed: TimeZone?
    private var fallback: (name: String, offset: Int)?

    mutating func prepare(log: (String) -> Void) {
        guard installed == nil else { return }
        let follows = NSTimeZone.default == TimeZone.current
        NSTimeZone.resetSystemTimeZone()
        if follows {
            install(.current, log: log)
        } else {
            // The app set its own default before attaching.
            installed = .current
        }
    }

    /// Compare to what we set. Foundation may have discarded its old current
    /// zone before the host received the notification.
    mutating func follow(formatterZone: (TimeZone) -> TimeZone? = supported, log: (String) -> Void) {
        let follows = NSTimeZone.default == installed
        NSTimeZone.resetSystemTimeZone()
        if follows { install(.current, formatterZone: formatterZone, log: log) }
    }

    var fixedOffsetChanged: Bool {
        guard let fallback, NSTimeZone.default == installed else { return false }
        return fallback.offset != TimeZone.current.secondsFromGMT()
    }

    mutating func install(_ zone: TimeZone, formatterZone: (TimeZone) -> TimeZone? = supported, log: (String) -> Void) {
        // NSTimeZone.default force-unwraps CFTimeZoneCreateWithName. A valid
        // ICU identifier alone is insufficient on both Android and Windows.
        let value: TimeZone
        if let known = formatterZone(zone) {
            value = known
            fallback = nil
        } else {
            let warn = fallback?.name != zone.identifier
            let offset = zone.secondsFromGMT()
            fallback = (zone.identifier, offset)
            if let fixed = TimeZone(secondsFromGMT: offset).flatMap(Self.supported) {
                value = fixed
                if warn {
                    log("error: CoreFoundation does not know \(zone.identifier). DateFormatter and Calendar.current use today's fixed offset from GMT and will miss daylight saving changes")
                }
            } else if let gmt = Self.supported(TimeZone(secondsFromGMT: 0)!) {
                value = gmt
                if warn {
                    log("error: CoreFoundation cannot represent the offset of \(zone.identifier). DateFormatter and Calendar.current use GMT")
                }
            } else {
                if warn { log("error: CoreFoundation cannot load \(zone.identifier) or GMT. Leaving its default unchanged") }
                installed = NSTimeZone.default
                return
            }
        }
        NSTimeZone.default = value
        installed = value
    }

    static func supported(_ zone: TimeZone) -> TimeZone? {
        #if os(Windows)
        return WindowsFormatterZones.supported(zone)
        #elseif os(Android)
        return sf_formatter_zone_known(zone.identifier) ? zone : nil
        #else
        return zone
        #endif
    }
}
