import Foundation

// Called on the test executable's one main thread after each injected change.
nonisolated(unsafe) private var defaults = TimeZoneDefaults()
nonisolated(unsafe) private var started = false

@_cdecl("test_default_zone")
public func testDefaultZone(_ name: UnsafePointer<CChar>) -> Int32 {
    let id = String(cString: name)
    var messages: [String] = []
    if ["GMT+1500", "GMT-1630", "GMT+1800"].contains(id) {
        // Swift accepts these offsets. Its Windows CoreFoundation setter traps.
        guard let requested = TimeZone(identifier: id),
              WindowsFormatterZones.supported(requested) == nil else { return 0 }
        for _ in 0..<2 {
            defaults.follow { messages.append($0) }
            guard TimeZone.current == requested, !defaults.fixedOffsetChanged,
                  NSTimeZone.default.secondsFromGMT() == 0, Calendar.current.timeZone.secondsFromGMT() == 0,
                  DateFormatter().timeZone?.secondsFromGMT() == 0 else { return 0 }
        }
        print(id, messages)
        return messages.count == 1 && messages[0].contains(id) && messages[0].contains("use GMT") ? 1 : 0
    }
    if started {
        defaults.follow { messages.append($0) }
    } else {
        defaults.prepare { messages.append($0) }
        started = true
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "Z"
    let zones = [TimeZone.current, NSTimeZone.default, Calendar.current.timeZone, formatter.timeZone!]
    let dates = [1768478400, 1784116800, 1800014400, 1815652800].map { Date(timeIntervalSince1970: Double($0)) }
    let actual = dates.map { formatter.string(from: $0) }
    print(id, TimeZone.timeZoneDataVersion, zones.map { $0.identifier }, actual, messages)
    guard messages.isEmpty, zones.allSatisfy({ $0.identifier == id }) else { return 0 }
    let offsets: [String: [String]] = [
        "America/Edmonton": ["-0700", "-0600", "-0600", "-0600"],
        "America/Winnipeg": ["-0600", "-0500", "-0500", "-0500"],
        "America/Vancouver": ["-0800", "-0700", "-0700", "-0700"],
        "Asia/Tokyo": Array(repeating: "+0900", count: 4),
        "GMT+0545": Array(repeating: "+0545", count: 4),
        "GMT+1445": Array(repeating: "+1445", count: 4),
        "GMT-0500": Array(repeating: "-0500", count: 4),
    ]
    guard actual == offsets[id] else { return 0 }
    for date in dates {
        let expected = TimeZone.current.secondsFromGMT(for: date)
        guard zones.allSatisfy({ $0.secondsFromGMT(for: date) == expected }) else { return 0 }
    }
    return 1
}

@_cdecl("test_formatter_names")
public func testFormatterNames() -> Int32 {
    // A runtime update must not silently introduce a trapping default setter.
    for name in WindowsFormatterZones.names.sorted() {
        guard let zone = TimeZone(identifier: name) else { return 0 }
        NSTimeZone.default = zone
        guard DateFormatter().timeZone?.identifier == name else { return 0 }
    }
    guard WindowsFormatterZones.supported(TimeZone(identifier: "Etc/UTC")!)?.secondsFromGMT() == 0,
          WindowsFormatterZones.supported(TimeZone(identifier: "Asia/Kolkata")!)?.identifier == "Asia/Calcutta" else { return 0 }
    let missing = TimeZone(identifier: "America/Cambridge_Bay")!
    var messages: [String] = []
    for _ in 0..<2 {
        defaults.install(missing) { messages.append($0) }
    }
    guard messages.count == 1, NSTimeZone.default.secondsFromGMT() == missing.secondsFromGMT() else { return 0 }
    print("Verified", WindowsFormatterZones.names.count, "Windows formatter names")
    return 1
}
