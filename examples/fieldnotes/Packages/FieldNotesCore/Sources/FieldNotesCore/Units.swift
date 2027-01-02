import Foundation

/// Converts stored metric values for reading and typing. Values never lose precision: only the text is rounded.
public enum UnitSystem: String, Codable, CaseIterable, Identifiable, Sendable {
    case metric, imperial

    public var id: String { rawValue }

    private static let metersPerMile = 1609.344
    private static let metersPerFoot = 0.3048

    // MARK: Conversion

    public func distance(fromMeters meters: Double) -> Double {
        self == .metric ? meters / 1000 : meters / Self.metersPerMile
    }

    public func meters(fromDistance value: Double) -> Double {
        self == .metric ? value * 1000 : value * Self.metersPerMile
    }

    public func elevation(fromMeters meters: Double) -> Double {
        self == .metric ? meters : meters / Self.metersPerFoot
    }

    public func meters(fromElevation value: Double) -> Double {
        self == .metric ? value : value * Self.metersPerFoot
    }

    public func temperature(fromCelsius celsius: Double) -> Double {
        self == .metric ? celsius : celsius * 9 / 5 + 32
    }

    public func celsius(fromTemperature value: Double) -> Double {
        self == .metric ? value : (value - 32) * 5 / 9
    }

    // MARK: Symbols

    public var distanceSymbol: String { self == .metric ? "km" : "mi" }
    public var elevationSymbol: String { self == .metric ? "m" : "ft" }
    public var temperatureSymbol: String { self == .metric ? "°C" : "°F" }
    public var speedSymbol: String { self == .metric ? "km/h" : "mph" }

    /// A step that feels like one notch in either system.
    public var elevationStep: Double { self == .metric ? 10 : 50 }
    /// The far end of the elevation slider: a big day in the mountains.
    public var elevationLimit: Double { self == .metric ? 3000 : 10_000 }

    // MARK: Text

    public func distanceText(_ meters: Double, locale: Locale) -> String {
        let value = distance(fromMeters: meters)
        return "\(Self.number(value, digits: value < 100 ? 1 : 0, locale: locale)) \(distanceSymbol)"
    }

    public func elevationText(_ meters: Double, locale: Locale) -> String {
        "\(Self.number(elevation(fromMeters: meters), digits: 0, locale: locale)) \(elevationSymbol)"
    }

    public func temperatureText(_ celsius: Double, locale: Locale) -> String {
        "\(Self.number(temperature(fromCelsius: celsius), digits: 0, locale: locale)) \(temperatureSymbol)"
    }

    public func speedText(_ metersPerSecond: Double, locale: Locale) -> String {
        "\(Self.number(distance(fromMeters: metersPerSecond * 3600), digits: 1, locale: locale)) \(speedSymbol)"
    }

    /// The distance as the text field shows it before an edit: short, and nothing for zero.
    public func distanceField(_ meters: Double, locale: Locale) -> String {
        meters > 0 ? Self.number(distance(fromMeters: meters), digits: 2, locale: locale, grouping: false) : ""
    }

    /// Meters for what was typed. Empty is zero; nil is not a distance.
    public func meters(fromField text: String, locale: Locale) -> Double? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return 0 }
        guard let value = Self.parse(text, locale: locale), value >= 0, value <= 10_000 else { return nil }
        return meters(fromDistance: value)
    }

    /// Both separators are decimal points here. A keyboard does not always offer the one of the region.
    private static func parse(_ text: String, locale: Locale) -> Double? {
        let normalized = text.folding(options: .widthInsensitive, locale: nil)
        let marks = normalized.filter { $0 == "," || $0 == "." }
        guard marks.count <= 1, normalized.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "," || $0 == ".") }) else { return nil }
        return Double(normalized.replacingOccurrences(of: ",", with: "."))
    }

    static func number(_ value: Double, digits: Int, locale: Locale, grouping: Bool = true) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).grouping(grouping ? .automatic : .never).locale(locale))
    }
}

/// Hours and minutes. A trail journal never needs the seconds.
public enum DurationText {
    public static func parts(_ seconds: Double) -> (hours: Int, minutes: Int) {
        let minutes = Int((max(0, seconds) / 60).rounded())
        return (minutes / 60, minutes % 60)
    }

    /// "1:05", the same in every language.
    public static func clock(_ seconds: Double) -> String {
        let (hours, minutes) = parts(seconds)
        return "\(hours):\(minutes < 10 ? "0" : "")\(minutes)"
    }
}
