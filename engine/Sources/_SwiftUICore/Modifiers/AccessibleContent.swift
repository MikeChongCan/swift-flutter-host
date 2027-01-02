import Foundation
import SwiftUIPortability
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct AccessibilityActionCategory: Hashable, Sendable {
    let name: String
    public static let `default` = Self(name: "")
    public static let edit = Self(name: "Edit")
    private init(name: String) { self.name = name }
    public init(_ name: Text) { self.name = name.plainString }
    public init(_ name: LocalizedStringKey) { self.init(Text(name)) }
    @_disfavoredOverload public init(_ name: some StringProtocol) { self.name = String(name) }
}

public struct AccessibilityCustomContentKey: Hashable, Sendable {
    let name: String
    let id: String

    public init(_ label: LocalizedStringKey) { self.init(Text(label), id: label.key) }
    public init(_ label: LocalizedStringKey, id: String) { self.init(Text(label), id: id) }
    public init(_ label: Text, id: String) {
        name = label.plainString
        self.id = id
    }
}

extension PlaceholderContentView: _MenuLabelConvertible {
    var _menuLabel: (String, String?) { MenuItems.title(of: content) }
}

extension View {
    public func accessibilityLabel<V: View>(@ViewBuilder content: (PlaceholderContentView<Self>) -> V) -> some View {
        let names = _accessibilityLabels(of: content(PlaceholderContentView(content: self)))
        return accessibilityLabel(names.joined(separator: ", "))
    }

    public func accessibilityHint(_ hint: Text, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        _accessibility { if isEnabled && $0.explicitHint == nil { $0.hint = hint.plainString } }
    }

    public func accessibilityHint(_ hint: LocalizedStringKey, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityHint(Text(hint), isEnabled: isEnabled)
    }

    @_disfavoredOverload public func accessibilityHint(_ hint: some StringProtocol, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityHint(Text(hint), isEnabled: isEnabled)
    }

    public func accessibilityValue(_ value: Text, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        _accessibility { if isEnabled && $0.value == nil { $0.value = value.plainString } }
    }

    public func accessibilityValue(_ value: LocalizedStringKey, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityValue(Text(value), isEnabled: isEnabled)
    }

    @_disfavoredOverload public func accessibilityValue(_ value: some StringProtocol, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityValue(Text(value), isEnabled: isEnabled)
    }

    public func accessibilityInputLabels(_ labels: [Text], isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        _accessibility { if isEnabled { $0.inputLabels = labels.map(\.plainString) } }
    }

    public func accessibilityInputLabels(_ labels: [LocalizedStringKey], isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityInputLabels(labels.map { Text($0) }, isEnabled: isEnabled)
    }

    @_disfavoredOverload public func accessibilityInputLabels<S: StringProtocol>(_ labels: [S], isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityInputLabels(labels.map { Text($0) }, isEnabled: isEnabled)
    }

    public func accessibilityCustomContent(_ key: AccessibilityCustomContentKey, _ value: Text?,
                                           importance: AccessibilityCustomContentImportance = .default) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        _accessibility { properties in
            // Modifiers are visited outside in. The last value, including nil, wins.
            guard properties.customContentKeys.insert(key.id).inserted, let value else { return }
            properties.customContent.append(.init(label: key.name, value: value.plainString, isImportant: importance == .high))
        }
    }

    public func accessibilityCustomContent(_ key: AccessibilityCustomContentKey, _ value: some StringProtocol,
                                           importance: AccessibilityCustomContentImportance = .default) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityCustomContent(key, Text(value), importance: importance)
    }

    public func accessibilityActivationPoint(_ point: UnitPoint, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        _accessibility { if isEnabled { $0.activationPoint = point; $0.absoluteActivationPoint = nil } }
    }

    public func accessibilityActivationPoint(_ point: CGPoint, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        _accessibility { if isEnabled { $0.absoluteActivationPoint = point; $0.activationPoint = nil } }
    }

    public func accessibilityDragPoint(_ point: UnitPoint, description: Text, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        _accessibility {
            if isEnabled {
                $0.dragPoint = point
                $0.dragDescription = description.plainString
            }
        }
    }

    public func accessibilityDragPoint(_ point: UnitPoint, description: some StringProtocol, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityDragPoint(point, description: Text(description), isEnabled: isEnabled)
    }

    public func accessibilityDropPoint(_ point: UnitPoint, description: Text, isEnabled: Bool) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        _accessibility {
            if isEnabled {
                $0.dropPoint = point
                $0.dropDescription = description.plainString
            }
        }
    }

    public func accessibilityDropPoint(_ point: UnitPoint, description: some StringProtocol, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityDropPoint(point, description: Text(description), isEnabled: isEnabled)
    }

    public func accessibilityActions<Content: View>(category: AccessibilityActionCategory, @ViewBuilder _ content: () -> Content) -> some View {
        _accessibilityActions(MenuItems.items(content()).compactMap { item in
            guard case let .button(title, _, _, _, _, action) = item else { return nil }
            let name = category.name.isEmpty ? title : "\(category.name), \(title)"
            return .init(kind: .named(name), perform: action)
        })
    }
}

/// Flutter exposes rotor entries as individually readable details. It has
/// no VoiceOver rotor or prepare-and-focus callback for a custom rotor.
extension View {
    private func rotorDetails(_ label: String, _ names: [String]) -> some View {
        _accessibility { properties in
            properties.customContent.append(contentsOf: names.map {
                AccessibilityCustomContentEntry(label: label, value: $0, isImportant: false)
            })
        }._unsupported(!names.isEmpty, "accessibilityRotor: native VoiceOver navigation")
    }

    public func accessibilityRotor<Content: AccessibilityRotorContent>(_ label: Text,
        @AccessibilityRotorContentBuilder entries: () -> Content) -> some View {
        var names: [String] = []
        entries()._rotorLabels(into: &names)
        return rotorDetails(label.plainString, names)
    }

    public func accessibilityRotor<Content: AccessibilityRotorContent>(_ label: LocalizedStringKey,
        @AccessibilityRotorContentBuilder entries: () -> Content) -> some View {
        accessibilityRotor(Text(label), entries: entries)
    }

    @_disfavoredOverload public func accessibilityRotor<Content: AccessibilityRotorContent>(_ label: LocalizedStringResource,
        @AccessibilityRotorContentBuilder entries: () -> Content) -> some View {
        accessibilityRotor(Text(label), entries: entries)
    }

    @_disfavoredOverload public func accessibilityRotor<Content: AccessibilityRotorContent>(_ label: some StringProtocol,
        @AccessibilityRotorContentBuilder entries: () -> Content) -> some View {
        accessibilityRotor(Text(label), entries: entries)
    }

    public func accessibilityRotor<Content: AccessibilityRotorContent>(_ systemRotor: AccessibilitySystemRotor,
        @AccessibilityRotorContentBuilder entries: () -> Content) -> some View {
        accessibilityRotor(Text(systemRotor.name), entries: entries)
    }

    public func accessibilityRotor<Entry, ID: Hashable>(_ label: Text, entries: [Entry], entryID: KeyPath<Entry, ID>,
                                                        entryLabel: KeyPath<Entry, String>) -> some View {
        var seen: Set<ID> = []
        let names = entries.compactMap { seen.insert($0[keyPath: entryID]).inserted ? $0[keyPath: entryLabel] : nil }
        return rotorDetails(label.plainString, names)
    }

    public func accessibilityRotor<Entry, ID: Hashable>(_ label: some StringProtocol, entries: [Entry], entryID: KeyPath<Entry, ID>,
                                                        entryLabel: KeyPath<Entry, String>) -> some View {
        accessibilityRotor(Text(label), entries: entries, entryID: entryID, entryLabel: entryLabel)
    }

    public func accessibilityRotor<Entry, ID: Hashable>(_ rotor: AccessibilitySystemRotor, entries: [Entry], entryID: KeyPath<Entry, ID>,
                                                        entryLabel: KeyPath<Entry, String>) -> some View {
        accessibilityRotor(rotor.name, entries: entries, entryID: entryID, entryLabel: entryLabel)
    }

    public func accessibilityRotor<Entry: Identifiable>(_ label: Text, entries: [Entry],
                                                       entryLabel: KeyPath<Entry, String>) -> some View {
        accessibilityRotor(label, entries: entries, entryID: \.id, entryLabel: entryLabel)
    }

    public func accessibilityRotor<Entry: Identifiable>(_ label: some StringProtocol, entries: [Entry],
                                                       entryLabel: KeyPath<Entry, String>) -> some View {
        accessibilityRotor(label, entries: entries, entryID: \.id, entryLabel: entryLabel)
    }

    public func accessibilityRotor<Entry: Identifiable>(_ rotor: AccessibilitySystemRotor, entries: [Entry],
                                                       entryLabel: KeyPath<Entry, String>) -> some View {
        accessibilityRotor(rotor.name, entries: entries, entryID: \.id, entryLabel: entryLabel)
    }

    public func accessibilityRotor(_ label: Text, textRanges: [Range<String.Index>]) -> some View {
        let text = _accessibilityLabels(of: self).joined(separator: ", ")
        let labels = textRanges.compactMap { range -> String? in
            guard let start = range.lowerBound.samePosition(in: text),
                  let end = range.upperBound.samePosition(in: text), start < end else { return nil }
            return String(text[start..<end])
        }
        return rotorDetails(label.plainString, labels)
            ._unsupported(labels.count != textRanges.count, "accessibilityRotor: text ranges outside accessible text")
    }

    public func accessibilityRotor(_ label: some StringProtocol, textRanges: [Range<String.Index>]) -> some View {
        accessibilityRotor(Text(label), textRanges: textRanges)
    }

    public func accessibilityRotor(_ rotor: AccessibilitySystemRotor, textRanges: [Range<String.Index>]) -> some View {
        accessibilityRotor(rotor.name, textRanges: textRanges)
    }
}
