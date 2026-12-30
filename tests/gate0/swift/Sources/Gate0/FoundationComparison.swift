import Foundation

/// Compile this same probe for an iOS simulator and as part of the Android gate.
/// Pin locale, dates and zone. A comparison must not depend on the tester's settings.
enum FoundationComparison {
    static func samples() -> [String: String] {
        var output = [String: String]()
        let winter = Date(timeIntervalSince1970: 1_736_942_400)
        let summer = Date(timeIntervalSince1970: 1_752_580_800)
        for id in ["America/New_York", "Europe/Paris", "Asia/Kathmandu", "Australia/Lord_Howe"] {
            guard let zone = TimeZone(identifier: id) else {
                output["zone-\(id)"] = "missing"
                continue
            }
            output["zone-\(id)"] = "\(zone.secondsFromGMT(for: winter))/\(zone.secondsFromGMT(for: summer))"
        }
        for code in ["en_US", "de_DE", "fr_FR", "zh_CN", "ar_EG", "hi_IN"] {
            let locale = Locale(identifier: code)
            let decimal = NumberFormatter()
            decimal.locale = locale
            decimal.numberStyle = .decimal
            decimal.minimumFractionDigits = 2
            decimal.maximumFractionDigits = 2
            output["decimal-\(code)"] = decimal.string(from: 12345.5) ?? "missing"
            let date = DateFormatter()
            date.locale = locale
            date.calendar = Calendar(identifier: .gregorian)
            date.timeZone = TimeZone(secondsFromGMT: 0)
            date.dateFormat = "yyyy MMMM dd"
            output["date-\(code)"] = date.string(from: winter)
        }
        for style: ByteCountFormatter.CountStyle in [.binary, .decimal] {
            let bytes = ByteCountFormatter()
            bytes.countStyle = style
            bytes.allowedUnits = .useKB
            bytes.includesUnit = false
            bytes.allowsNonnumericFormatting = false
            // Parse with the same locale to compare the numeric result on any device.
            let value = bytes.string(fromByteCount: 512_000)
            let parser = NumberFormatter()
            parser.locale = .current
            parser.numberStyle = .decimal
            output[style == .binary ? "binary-kb" : "decimal-kb"] = parser.number(from: value)?.stringValue ?? value
        }
        let distance = Measurement(value: 1.0, unit: UnitLength.miles).converted(to: .meters)
        let freezing = Measurement(value: 32.0, unit: UnitTemperature.fahrenheit).converted(to: .celsius)
        output["mile-mm"] = String(Int((distance.value * 1000).rounded()))
        output["freezing-c"] = String(Int(freezing.value.rounded()))
        return output
    }
}
