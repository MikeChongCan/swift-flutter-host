import Foundation

/// SQL made of literal text, explicitly raw fragments, and bound values.
public struct SQL: ExpressibleByStringInterpolation, Sendable, Equatable {
    var text: String
    var values: [Value]

    init(text: String, values: [Value]) {
        self.text = text
        self.values = values
    }

    public init(stringLiteral value: String) {
        self.init(text: value, values: [])
    }

    public init(stringInterpolation interpolation: StringInterpolation) {
        self.init(text: interpolation.text, values: interpolation.values)
    }

    public struct StringInterpolation: StringInterpolationProtocol {
        fileprivate var text = ""
        fileprivate var values: [Value] = []

        public init(literalCapacity: Int, interpolationCount: Int) {
            text.reserveCapacity(literalCapacity + interpolationCount)
            values.reserveCapacity(interpolationCount)
        }

        public mutating func appendLiteral(_ literal: String) {
            text.append(literal)
        }

        /// Include a trusted SQL fragment verbatim. Bind application data with ordinary interpolation.
        public mutating func appendInterpolation(raw fragment: String) {
            text.append(fragment)
        }

        public mutating func appendInterpolation(_ value: Int?) {
            bind(value.map { .integer(Int64($0)) })
        }

        public mutating func appendInterpolation(_ value: Int64?) {
            bind(value.map(Value.integer))
        }

        public mutating func appendInterpolation<T: BinaryInteger>(_ value: T?) throws {
            bind(try value.map { try encodeInteger($0, at: []) })
        }

        public mutating func appendInterpolation(_ value: Double?) {
            bind(value.map(Value.real))
        }

        public mutating func appendInterpolation(_ value: Float?) {
            bind(value.map { .real(Double($0)) })
        }

        public mutating func appendInterpolation(_ value: Bool?) {
            bind(value.map { .integer($0 ? 1 : 0) })
        }

        public mutating func appendInterpolation(_ value: String?) {
            bind(value.map(Value.text))
        }

        public mutating func appendInterpolation(_ value: Data?) {
            bind(value.map(Value.blob))
        }

        public mutating func appendInterpolation(_ value: Date?) {
            bind(value.map { .real($0.timeIntervalSinceReferenceDate) })
        }

        public mutating func appendInterpolation(_ value: UUID?) {
            bind(value.map { .text($0.uuidString) })
        }

        public mutating func appendInterpolation(_ value: URL?) {
            bind(value.map { .text($0.absoluteString) })
        }

        public mutating func appendInterpolation<T: RawRepresentable>(_ value: T?) throws {
            bind(try value.map { try encodeRawColumn($0) })
        }

        private mutating func bind(_ value: Value?) {
            text.append("?")
            values.append(value ?? .null)
        }
    }
}
