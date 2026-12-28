import Foundation

/// A value whose keyed Codable properties correspond to columns in a SQLite table.
/// The coding key for the record identifier is `id`.
public protocol LocalRecord: Codable, Identifiable, Sendable {
    static var table: String { get }
}

enum Value: Sendable, Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    var number: Double? {
        switch self {
        case .integer(let value): Double(value)
        case .real(let value): value
        default: nil
        }
    }
}

func encodeRow<R: LocalRecord>(_ record: R) throws -> [String: Value] {
    let encoder = RowEncoder()
    try record.encode(to: encoder)
    if encoder.usedUnsupportedContainer {
        throw unsupportedEncoding()
    }
    return encoder.columns
}

func decodeRow<R: LocalRecord>(_ type: R.Type, _ columns: [String: Value]) throws -> R {
    try R(from: RowDecoder(columns: columns))
}

func encodeInteger(_ value: some BinaryInteger, at path: [any CodingKey]) throws -> Value {
    guard let integer = Int64(exactly: value) else {
        throw invalidColumn(type(of: value), at: path, "An SQLite integer must fit in Int64.")
    }
    return .integer(integer)
}

private func encodeScalar(_ value: Any, at path: [any CodingKey]) throws -> Value? {
    switch value {
    case let value as Bool: return .integer(value ? 1 : 0)
    case let value as any BinaryInteger: return try encodeInteger(value, at: path)
    case let value as Double: return try encodeReal(value, at: path)
    case let value as Float: return try encodeReal(Double(value), at: path)
    case let value as String: return .text(value)
    case let value as Data: return .blob(value)
    case let value as Date: return try encodeReal(value.timeIntervalSinceReferenceDate, at: path)
    case let value as UUID: return .text(value.uuidString)
    case let value as URL: return .text(value.absoluteString)
    default: return nil
    }
}

private func encodeReal(_ number: Double, at path: [any CodingKey]) throws -> Value {
    guard !number.isNaN else {
        throw invalidColumn(Double.self, at: path, "SQLite cannot store NaN as a REAL.")
    }
    return .real(number)
}

private protocol EncodableOptional {
    var wrappedColumn: (any Encodable)? { get }
}

extension Optional: EncodableOptional where Wrapped: Encodable {
    fileprivate var wrappedColumn: (any Encodable)? { self }
}

private func encodeColumn(_ value: some Encodable, at path: [any CodingKey]) throws -> Value {
    if let optional = value as? any EncodableOptional {
        guard let wrapped = optional.wrappedColumn else { return .null }
        return try encodeColumn(wrapped, at: path)
    }
    if let scalar = try encodeScalar(value, at: path) {
        return scalar
    }
    if let raw = value as? any RawRepresentable, let scalar = try encodeScalar(raw.rawValue, at: path) {
        return scalar
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    do {
        return .text(String(decoding: try encoder.encode(value), as: UTF8.self))
    } catch {
        throw invalidColumn(type(of: value), at: path, "Could not encode the column as JSON.")
    }
}

func encodeRawColumn(_ value: some RawRepresentable) throws -> Value {
    guard let scalar = try encodeScalar(value.rawValue, at: []) else {
        throw invalidColumn(type(of: value), at: [], "The raw value must be an SQLite scalar.")
    }
    return scalar
}

private func invalidColumn(_ type: Any.Type, at path: [any CodingKey], _ reason: String) -> EncodingError {
    // EncodingError normally carries the input. Keep database values out of errors.
    .invalidValue(String(reflecting: type), .init(codingPath: path, debugDescription: reason))
}

private func unsupportedEncoding() -> EncodingError {
    invalidColumn((any LocalRecord).self, at: [], "A record must encode keyed columns. Encode each nested value as Codable at its column key.")
}

private final class RowEncoder: Encoder, SingleValueEncodingContainer, UnkeyedEncodingContainer {
    let codingPath: [any CodingKey] = []
    let userInfo: [CodingUserInfoKey: Any] = [:]
    let count = 0
    var columns: [String: Value] = [:]
    var usedUnsupportedContainer = false

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        KeyedEncodingContainer(RowWriteContainer<Key>(encoder: self))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        usedUnsupportedContainer = true
        return self
    }

    func singleValueContainer() -> any SingleValueEncodingContainer {
        usedUnsupportedContainer = true
        return self
    }

    func encodeNil() throws { throw unsupportedEncoding() }
    func encode<T: Encodable>(_ value: T) throws { throw unsupportedEncoding() }
    func encode(_ value: Bool) throws { throw unsupportedEncoding() }
    func encode(_ value: String) throws { throw unsupportedEncoding() }
    func encode(_ value: Double) throws { throw unsupportedEncoding() }
    func encode(_ value: Float) throws { throw unsupportedEncoding() }
    func encode(_ value: Int) throws { throw unsupportedEncoding() }
    func encode(_ value: Int8) throws { throw unsupportedEncoding() }
    func encode(_ value: Int16) throws { throw unsupportedEncoding() }
    func encode(_ value: Int32) throws { throw unsupportedEncoding() }
    func encode(_ value: Int64) throws { throw unsupportedEncoding() }
    func encode(_ value: UInt) throws { throw unsupportedEncoding() }
    func encode(_ value: UInt8) throws { throw unsupportedEncoding() }
    func encode(_ value: UInt16) throws { throw unsupportedEncoding() }
    func encode(_ value: UInt32) throws { throw unsupportedEncoding() }
    func encode(_ value: UInt64) throws { throw unsupportedEncoding() }
    @available(macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    func encode(_ value: Int128) throws { throw unsupportedEncoding() }
    @available(macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    func encode(_ value: UInt128) throws { throw unsupportedEncoding() }

    func nestedContainer<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        usedUnsupportedContainer = true
        return container(keyedBy: type)
    }

    func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer {
        unkeyedContainer()
    }

    func superEncoder() -> any Encoder {
        usedUnsupportedContainer = true
        return self
    }
}

private struct RowWriteContainer<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let encoder: RowEncoder
    var codingPath: [any CodingKey] { encoder.codingPath }

    func encodeNil(forKey key: Key) throws {
        encoder.columns[key.stringValue] = Value.null
    }

    func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
        try store(value, forKey: key)
    }

    func encodeIfPresent<T: Encodable>(_ value: T?, forKey key: Key) throws {
        try store(value, forKey: key)
    }

    private func store(_ value: some Encodable, forKey key: Key) throws {
        encoder.columns[key.stringValue] = try encodeColumn(value, at: codingPath + [key])
    }

    func encode(_ value: Bool, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: String, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: Double, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: Float, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: Int, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: Int8, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: Int16, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: Int32, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: Int64, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: UInt, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: UInt8, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: UInt16, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: UInt32, forKey key: Key) throws { try store(value, forKey: key) }
    func encode(_ value: UInt64, forKey key: Key) throws { try store(value, forKey: key) }
    @available(macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    func encode(_ value: Int128, forKey key: Key) throws { try store(value, forKey: key) }
    @available(macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    func encode(_ value: UInt128, forKey key: Key) throws { try store(value, forKey: key) }

    // Synthesized Codable uses the specialized overloads for primitive optionals.
    // Write NULL for nil so an update can clear an existing column.
    func encodeIfPresent(_ value: Bool?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: String?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: Double?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: Float?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: Int?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: Int8?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: Int16?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: Int32?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: Int64?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: UInt?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: UInt8?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: UInt16?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: UInt32?, forKey key: Key) throws { try store(value, forKey: key) }
    func encodeIfPresent(_ value: UInt64?, forKey key: Key) throws { try store(value, forKey: key) }
    @available(macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    func encodeIfPresent(_ value: Int128?, forKey key: Key) throws { try store(value, forKey: key) }
    @available(macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    func encodeIfPresent(_ value: UInt128?, forKey key: Key) throws { try store(value, forKey: key) }

    func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type, forKey key: Key
    ) -> KeyedEncodingContainer<NestedKey> {
        encoder.nestedContainer(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
        encoder.unkeyedContainer()
    }

    func superEncoder() -> any Encoder { encoder.superEncoder() }
    func superEncoder(forKey key: Key) -> any Encoder { encoder.superEncoder() }
}

private protocol DecodableOptional {
    static func decodeOptionalColumn(_ value: Value, at path: [any CodingKey]) throws -> Any
}

extension Optional: DecodableOptional where Wrapped: Decodable {
    fileprivate static func decodeOptionalColumn(_ value: Value, at path: [any CodingKey]) throws -> Any {
        if value == .null { return Self.none as Any }
        return try Self.some(decodeColumn(Wrapped.self, value, at: path)) as Any
    }
}

private func decodeScalar<T: Decodable>(_ type: T.Type, _ value: Value, at path: [any CodingKey]) throws -> T? {
    switch type {
    case is Bool.Type:
        if case .integer(let integer) = value, integer == 0 || integer == 1 {
            return (integer == 1) as? T
        }
    case let integerType as any BinaryInteger.Type:
        if case .integer(let integer) = value {
            if let result = integerType.init(exactly: integer) { return result as? T }
        }
    case is Double.Type:
        if let number = value.number { return number as? T }
    case is Float.Type:
        if let number = value.number { return Float(number) as? T }
    case is String.Type:
        if case .text(let text) = value { return text as? T }
    case is Data.Type:
        if case .blob(let data) = value { return data as? T }
    case is Date.Type:
        if let number = value.number { return Date(timeIntervalSinceReferenceDate: number) as? T }
    case is UUID.Type:
        if case .text(let text) = value, let uuid = UUID(uuidString: text) { return uuid as? T }
    case is URL.Type:
        if case .text(let text) = value, let url = URL(string: text) { return url as? T }
    default:
        return nil
    }
    throw DecodingError.typeMismatch(type, .init(codingPath: path, debugDescription: "Invalid SQLite column type or range."))
}

private func decodeRaw<R: RawRepresentable>(_ type: R.Type, _ value: Value, at path: [any CodingKey]) throws -> R? {
    guard let rawType = R.RawValue.self as? any Decodable.Type,
          let raw = try decodeScalar(rawType, value, at: path) as? R.RawValue else {
        return nil
    }
    guard let decoded = R(rawValue: raw) else {
        throw DecodingError.dataCorrupted(.init(codingPath: path, debugDescription: "Unknown raw value for the column type."))
    }
    return decoded
}

private func decodeColumn<T: Decodable>(_ type: T.Type, _ value: Value, at path: [any CodingKey]) throws -> T {
    if let optionalType = type as? any DecodableOptional.Type,
       let decoded = try optionalType.decodeOptionalColumn(value, at: path) as? T {
        return decoded
    }
    if value == .null {
        throw DecodingError.valueNotFound(type, .init(codingPath: path, debugDescription: "A required column is NULL."))
    }
    if let scalar = try decodeScalar(type, value, at: path) {
        return scalar
    }
    if let rawType = type as? any RawRepresentable.Type,
       let decoded = try decodeRaw(rawType, value, at: path) as? T {
        return decoded
    }
    guard case .text(let text) = value else {
        throw DecodingError.typeMismatch(type, .init(codingPath: path, debugDescription: "Expected JSON text for a Codable column."))
    }
    do {
        return try JSONDecoder().decode(type, from: Data(text.utf8))
    } catch {
        throw DecodingError.dataCorrupted(.init(codingPath: path, debugDescription: "Could not decode the JSON column."))
    }
}

private func unsupportedDecoding(at path: [any CodingKey]) -> DecodingError {
    .dataCorrupted(.init(codingPath: path, debugDescription: "A record must decode keyed columns. Decode each nested value as Codable at its column key."))
}

private struct RowDecoder: Decoder {
    let columns: [String: Value]
    let codingPath: [any CodingKey] = []
    let userInfo: [CodingUserInfoKey: Any] = [:]

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        KeyedDecodingContainer(RowReadContainer<Key>(columns: columns))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        throw unsupportedDecoding(at: codingPath)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer {
        throw unsupportedDecoding(at: codingPath)
    }
}

private struct RowReadContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let columns: [String: Value]
    let codingPath: [any CodingKey] = []
    var allKeys: [Key] { columns.keys.compactMap(Key.init(stringValue:)) }

    func contains(_ key: Key) -> Bool { columns[key.stringValue] != nil }

    private func get(_ key: Key) throws -> Value {
        guard let value = columns[key.stringValue] else {
            throw DecodingError.keyNotFound(key, .init(codingPath: codingPath, debugDescription: "Missing SQLite column."))
        }
        return value
    }

    func decodeNil(forKey key: Key) throws -> Bool { try get(key) == .null }

    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        try load(type, forKey: key)
    }

    private func load<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        try decodeColumn(type, get(key), at: codingPath + [key])
    }

    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try load(type, forKey: key) }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { try load(type, forKey: key) }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try load(type, forKey: key) }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { try load(type, forKey: key) }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try load(type, forKey: key) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try load(type, forKey: key) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try load(type, forKey: key) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try load(type, forKey: key) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try load(type, forKey: key) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try load(type, forKey: key) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try load(type, forKey: key) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try load(type, forKey: key) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try load(type, forKey: key) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try load(type, forKey: key) }
    @available(macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    func decode(_ type: Int128.Type, forKey key: Key) throws -> Int128 { try load(type, forKey: key) }
    @available(macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    func decode(_ type: UInt128.Type, forKey key: Key) throws -> UInt128 { try load(type, forKey: key) }

    func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type, forKey key: Key
    ) throws -> KeyedDecodingContainer<NestedKey> {
        throw unsupportedDecoding(at: codingPath + [key])
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        throw unsupportedDecoding(at: codingPath + [key])
    }

    func superDecoder() throws -> any Decoder { throw unsupportedDecoding(at: codingPath) }
    func superDecoder(forKey key: Key) throws -> any Decoder { throw unsupportedDecoding(at: codingPath + [key]) }
}
