import Foundation
import SwiftUIPortability

/// The entries of a custom rotor. Read the body when the containing view
/// updates so filtered collections and conditional entries stay current.
@MainActor @preconcurrency
public protocol AccessibilityRotorContent {
    associatedtype Body: AccessibilityRotorContent
    @AccessibilityRotorContentBuilder var body: Body { get }
    func _rotorLabels(into labels: inout [String])
}

extension AccessibilityRotorContent {
    public func _rotorLabels(into labels: inout [String]) {
        body._rotorLabels(into: &labels)
    }
}

extension Never: AccessibilityRotorContent {}

/// The platform can expose the label as custom content. It cannot navigate
/// to a range or ID. In particular, reading a label must never call prepare.
public struct AccessibilityRotorEntry<ID: Hashable>: AccessibilityRotorContent {
    let label: String

    public init(_ label: Text, id: ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) {
        self.label = label.plainString
    }
    public init(_ label: LocalizedStringKey, id: ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) {
        self.init(Text(label), id: id, textRange: textRange, prepare: prepare)
    }
    @_disfavoredOverload public init(_ label: LocalizedStringResource, id: ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) {
        self.init(Text(label), id: id, textRange: textRange, prepare: prepare)
    }
    @_disfavoredOverload public init<S: StringProtocol>(_ label: S, id: ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) {
        self.init(Text(label), id: id, textRange: textRange, prepare: prepare)
    }

    public init(_ label: Text, id: ID, in namespace: Namespace.ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) {
        self.init(label, id: id, textRange: textRange, prepare: prepare)
    }
    public init(_ label: LocalizedStringKey, id: ID, in namespace: Namespace.ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) {
        self.init(Text(label), id: id, in: namespace, textRange: textRange, prepare: prepare)
    }
    @_disfavoredOverload public init(_ label: LocalizedStringResource, id: ID, in namespace: Namespace.ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) {
        self.init(Text(label), id: id, in: namespace, textRange: textRange, prepare: prepare)
    }
    @_disfavoredOverload public init<S: StringProtocol>(_ label: S, id: ID, in namespace: Namespace.ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) {
        self.init(Text(label), id: id, in: namespace, textRange: textRange, prepare: prepare)
    }

    public var body: Never { primitiveBody(Self.self) }
    public func _rotorLabels(into labels: inout [String]) { labels.append(label) }
}

extension TupleContent: AccessibilityRotorContent where repeat each Content: AccessibilityRotorContent {
    public func _rotorLabels(into labels: inout [String]) {
        repeat (each content)._rotorLabels(into: &labels)
    }
}

extension Group: AccessibilityRotorContent where Content: AccessibilityRotorContent {
    public init(@AccessibilityRotorContentBuilder content: () -> Content) { self.content = content() }
    public var body: Never { primitiveBody(Self.self) }
    public func _rotorLabels(into labels: inout [String]) { content._rotorLabels(into: &labels) }
}

extension ForEach: AccessibilityRotorContent where Content: AccessibilityRotorContent {
    public init(_ data: Data, id: KeyPath<Data.Element, ID>,
                @AccessibilityRotorContentBuilder content: @escaping (Data.Element) -> Content) {
        self.init(_unchecked: data, id: id, content: content)
    }

    public init(_ data: Data, @AccessibilityRotorContentBuilder content: @escaping (Data.Element) -> Content)
    where Data.Element: Identifiable, Data.Element.ID == ID {
        self.init(_unchecked: data, id: \.id, content: content)
    }

    public init(_ data: Range<Int>, @AccessibilityRotorContentBuilder content: @escaping (Int) -> Content)
    where Data == Range<Int>, ID == Int {
        self.init(_unchecked: data, id: \.self, content: content)
    }

    public var body: Never { primitiveBody(Self.self) }
    public func _rotorLabels(into labels: inout [String]) {
        for item in data { content(item)._rotorLabels(into: &labels) }
    }
}

extension Optional: AccessibilityRotorContent where Wrapped: AccessibilityRotorContent {
    public var body: Never { primitiveBody(Self.self) }
    public func _rotorLabels(into labels: inout [String]) { self?._rotorLabels(into: &labels) }
}

extension _ConditionalContent: AccessibilityRotorContent where TrueContent: AccessibilityRotorContent, FalseContent: AccessibilityRotorContent {
    public var body: Never { primitiveBody(Self.self) }
    public func _rotorLabels(into labels: inout [String]) {
        switch storage {
        case .trueContent(let content): content._rotorLabels(into: &labels)
        case .falseContent(let content): content._rotorLabels(into: &labels)
        }
    }
}

private struct RotorArray<Element: AccessibilityRotorContent>: AccessibilityRotorContent {
    let elements: [Element]
    var body: Never { primitiveBody(Self.self) }
    func _rotorLabels(into labels: inout [String]) {
        for item in elements { item._rotorLabels(into: &labels) }
    }
}

@resultBuilder @MainActor
public enum AccessibilityRotorContentBuilder {
    public static func buildExpression<C: AccessibilityRotorContent>(_ content: C) -> C { content }
    public static func buildBlock<C: AccessibilityRotorContent>(_ content: C) -> C { content }
    public static func buildBlock<each C: AccessibilityRotorContent>(_ content: repeat each C) -> TupleContent<repeat each C> {
        TupleContent((repeat each content))
    }
    public static func buildArray<C: AccessibilityRotorContent>(_ values: [C]) -> some AccessibilityRotorContent {
        RotorArray(elements: values)
    }
    public static func buildIf<C: AccessibilityRotorContent>(_ content: C?) -> C? { content }
    public static func buildEither<T: AccessibilityRotorContent, F: AccessibilityRotorContent>(first: T) -> _ConditionalContent<T, F> {
        _ConditionalContent(storage: .trueContent(first))
    }
    public static func buildEither<T: AccessibilityRotorContent, F: AccessibilityRotorContent>(second: F) -> _ConditionalContent<T, F> {
        _ConditionalContent(storage: .falseContent(second))
    }
}
