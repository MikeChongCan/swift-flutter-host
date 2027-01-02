import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension Text {
    public enum Scale: Hashable, Sendable { case `default`, secondary }

    /// How multiline text picks its alignment (layout direction vs. writing direction).
    public struct AlignmentStrategy: Hashable, Sendable {
        let value: Int
        public static let layoutBased = AlignmentStrategy(value: 0)
        public static let writingDirectionBased = AlignmentStrategy(value: 1)
        public static let `default` = AlignmentStrategy(value: 2)
    }

    /// How the writing direction of text is determined.
    public struct WritingDirectionStrategy: Hashable, Sendable {
        let value: Int
        public static let layoutBased = WritingDirectionStrategy(value: 0)
        public static let contentBased = WritingDirectionStrategy(value: 1)
        public static let `default` = contentBased
    }

    public func textScale(_ scale: Text.Scale, isEnabled: Bool = true) -> Text { isEnabled ? adding(.textScale(scale)) : self }
    public func typesettingLanguage(_ language: Locale.Language, isEnabled: Bool = true) -> Text {
        typesettingLanguage(.explicit(language), isEnabled: isEnabled)
    }
    public func typesettingLanguage(_ language: TypesettingLanguage, isEnabled: Bool = true) -> Text {
        isEnabled ? adding(.typesettingLanguage(language)) : self
    }
}

/// The language used for line breaking and hyphenation (layout uses the system's rules).
public struct TypesettingLanguage: Hashable, Sendable {
    let language: Locale.Language?
    public static let automatic = TypesettingLanguage(language: nil)
    public static func explicit(_ language: Locale.Language) -> TypesettingLanguage { TypesettingLanguage(language: language) }
}

extension View {
    /// The width of the environment font (condensed / expanded faces).
    public func fontWidth(_ width: Font.Width?) -> some View {
        transformEnvironment(\.font) { font in font = (font ?? .body).width(width ?? .standard) }
    }

    public func typesettingLanguage(_ language: TypesettingLanguage, isEnabled: Bool = true) -> some View {
        transformEnvironment(\._textTypography) { if isEnabled { $0.language = language } }
    }

    public func multilineTextAlignment(strategy: Text.AlignmentStrategy) -> some View {
        transformEnvironment(\._textTypography) { $0.alignment = strategy }
    }

    public func writingDirection(strategy: Text.WritingDirectionStrategy) -> some View {
        transformEnvironment(\._textTypography) { $0.direction = strategy }
    }

    /// Updates a preference from an anchor of this view.
    public func transformAnchorPreference<A, K: PreferenceKey>(key: K.Type = K.self, value: Anchor<A>.Source, transform: @escaping (inout K.Value, Anchor<A>) -> Void) -> some View {
        modifier(_AnchorPreferenceTransformModifier<A, K>(source: value, transform: transform))
    }
}

public struct _AnchorPreferenceTransformModifier<A, Key: PreferenceKey>: ViewModifier {
    let source: Anchor<A>.Source
    let transform: (inout Key.Value, Anchor<A>) -> Void
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        var outputs = body(inputs)
        if inputs.requests(Key.self) {
            let geometry = inputs.geometry
            let source = modifier.attribute
            let inner = outputs.preferences.attribute(for: Key.self, in: inputs.subgraph)
            outputs.preferences[Key.self] = Attribute<Key.Value>(inputs.subgraph) {
                let current = source.value
                var value = inner?.value ?? Key.defaultValue
                current.transform(&value, Anchor(value: current.source.resolve(geometry.value)))
                return value
            }
        }
        return outputs
    }
}

extension Text {
    public init<Subject: ReferenceConvertible>(_ subject: Subject, formatter: Formatter) {
        let object: Any = subject
        self.init(verbatim: formatter.string(for: object) ?? String(describing: subject))
    }

    public init<Subject: NSObject>(_ subject: Subject, formatter: Formatter) {
        self.init(verbatim: formatter.string(for: subject) ?? subject.description)
    }

    #if !canImport(ObjectiveC)
    public init(_ subject: Date, formatter: Formatter) {
        let formatted = (formatter as? DateFormatter)?.string(from: subject) ?? formatter.string(for: subject)
        self.init(verbatim: formatted ?? String(describing: subject))
    }
    #endif
}
