import Foundation

/// A value of a property list with its type, as JSON. An `NSNumber` comes back as one and an `Int` as an `Int`: off Apple platforms the two do not
/// turn into each other, and an app reads what it has written.
indirect enum PropertyValue: Codable {
    case text(String), flag(Bool), int(Int), int64(Int64), double(Double), number(Double), integerNumber(Int64), date(Date), data(Data)
    case list([PropertyValue]), table([String: PropertyValue])

    /// Nil if `value` is or has something that belongs in no property list.
    init?(_ value: Any) {
        // The exact type first: on Apple's systems a cast turns every number into every other one.
        let type = type(of: value)
        if type == Bool.self, let value = value as? Bool {
            self = .flag(value)
        } else if type == Int.self, let value = value as? Int {
            self = .int(value)
        } else if type == Int64.self, let value = value as? Int64 {
            self = .int64(value)
        } else if type == Double.self, let value = value as? Double {
            self = .double(value)
        } else if let value = value as? String {
            self = .text(value)
        } else if let value = value as? Date {
            self = .date(value)
        } else if let value = value as? Data {
            self = .data(value)
        } else if let value = value as? NSNumber {
            let isFraction = ["d", "f"].contains(String(cString: value.objCType))
            self = isFraction ? .number(value.doubleValue) : .integerNumber(value.int64Value)
        } else if let value = value as? any BinaryInteger {
            self = .int64(Int64(clamping: value))
        } else if let value = value as? any BinaryFloatingPoint {
            self = .double(Double(value))
        } else if let value = value as? [Any] {
            let items = value.compactMap(PropertyValue.init)
            guard items.count == value.count else { return nil }
            self = .list(items)
        } else if let value = value as? [AnyHashable: Any] {
            var table: [String: PropertyValue] = [:]
            for (key, item) in value {
                guard let key = key.base as? String, let item = PropertyValue(item) else { return nil }
                table[key] = item
            }
            self = .table(table)
        } else {
            return nil
        }
    }

    var value: Any {
        switch self {
        case .text(let value): value
        case .flag(let value): value
        case .int(let value): value
        case .int64(let value): value
        case .double(let value): value
        case .number(let value): NSNumber(value: value)
        case .integerNumber(let value): NSNumber(value: value)
        case .date(let value): value
        case .data(let value): value
        case .list(let items): items.map(\.value)
        case .table(let table): Dictionary(uniqueKeysWithValues: table.map { (AnyHashable($0), $1.value) })
        }
    }
}
