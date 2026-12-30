import Foundation
import SwiftUIPortability
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Consecutive modifiers share one attachment on the original content.
/// Apply outer modifiers first, just as when another view separates them.
@MainActor
extension ModifiedContent where Content: View, Modifier == AccessibilityAttachmentModifier {
    private func appending(_ next: Self) -> Self {
        var result = self
        result.modifier.edits.append(contentsOf: next.modifier.edits)
        result.modifier.actions.insert(contentsOf: next.modifier.actions, at: 0)
        return result
    }

    public func accessibilityLabel(_ label: Text) -> Self {
        appending(content.accessibilityLabel(label))
    }
    @_disfavoredOverload public func accessibilityLabel<S: StringProtocol>(_ label: S) -> Self {
        appending(content.accessibilityLabel(label))
    }
    public func accessibilityLabel(_ key: LocalizedStringKey) -> Self {
        appending(content.accessibilityLabel(key))
    }
    @_disfavoredOverload public func accessibilityLabel(_ resource: LocalizedStringResource) -> Self {
        appending(content.accessibilityLabel(resource))
    }
    @_disfavoredOverload public func accessibilityLabel(_ resource: LocalizedStringResource, isEnabled: Bool) -> Self {
        appending(content.accessibilityLabel(resource, isEnabled: isEnabled))
    }
    public func accessibilityLabel(_ key: LocalizedStringKey, isEnabled: Bool) -> Self {
        appending(content.accessibilityLabel(key, isEnabled: isEnabled))
    }
    public func accessibilityLabel(_ label: Text, isEnabled: Bool) -> Self {
        appending(content.accessibilityLabel(label, isEnabled: isEnabled))
    }
    @_disfavoredOverload public func accessibilityLabel<S: StringProtocol>(_ label: S, isEnabled: Bool) -> Self {
        appending(content.accessibilityLabel(label, isEnabled: isEnabled))
    }

    public func accessibilityValue(_ value: Text) -> Self {
        appending(content.accessibilityValue(value))
    }
    @_disfavoredOverload public func accessibilityValue<S: StringProtocol>(_ value: S) -> Self {
        appending(content.accessibilityValue(value))
    }
    public func accessibilityValue(_ key: LocalizedStringKey) -> Self {
        appending(content.accessibilityValue(key))
    }
    @_disfavoredOverload public func accessibilityValue(_ resource: LocalizedStringResource) -> Self {
        appending(content.accessibilityValue(resource))
    }
    @_disfavoredOverload public func accessibilityValue(_ resource: LocalizedStringResource, isEnabled: Bool) -> Self {
        appending(content.accessibilityValue(resource, isEnabled: isEnabled))
    }
    public func accessibilityValue(_ value: Text, isEnabled: Bool) -> Self {
        appending(content.accessibilityValue(value, isEnabled: isEnabled))
    }
    public func accessibilityValue(_ value: LocalizedStringKey, isEnabled: Bool) -> Self {
        appending(content.accessibilityValue(value, isEnabled: isEnabled))
    }
    @_disfavoredOverload public func accessibilityValue(_ value: some StringProtocol, isEnabled: Bool) -> Self {
        appending(content.accessibilityValue(value, isEnabled: isEnabled))
    }

    public func accessibilityHint(_ hint: Text) -> Self {
        appending(content.accessibilityHint(hint))
    }
    @_disfavoredOverload public func accessibilityHint<S: StringProtocol>(_ hint: S) -> Self {
        appending(content.accessibilityHint(hint))
    }
    public func accessibilityHint(_ key: LocalizedStringKey) -> Self {
        appending(content.accessibilityHint(key))
    }
    @_disfavoredOverload public func accessibilityHint(_ resource: LocalizedStringResource) -> Self {
        appending(content.accessibilityHint(resource))
    }
    @_disfavoredOverload public func accessibilityHint(_ resource: LocalizedStringResource, isEnabled: Bool) -> Self {
        appending(content.accessibilityHint(resource, isEnabled: isEnabled))
    }
    public func accessibilityHint(_ hint: Text, isEnabled: Bool) -> Self {
        appending(content.accessibilityHint(hint, isEnabled: isEnabled))
    }
    public func accessibilityHint(_ hint: LocalizedStringKey, isEnabled: Bool) -> Self {
        appending(content.accessibilityHint(hint, isEnabled: isEnabled))
    }
    @_disfavoredOverload public func accessibilityHint(_ hint: some StringProtocol, isEnabled: Bool) -> Self {
        appending(content.accessibilityHint(hint, isEnabled: isEnabled))
    }

    public func accessibilityIdentifier(_ identifier: String) -> Self {
        appending(content.accessibilityIdentifier(identifier))
    }
    public func accessibilityIdentifier(_ identifier: String, isEnabled: Bool) -> Self {
        appending(content.accessibilityIdentifier(identifier, isEnabled: isEnabled))
    }

    public func accessibilityHidden(_ hidden: Bool) -> Self {
        appending(content.accessibilityHidden(hidden))
    }
    public func accessibilityHidden(_ hidden: Bool, isEnabled: Bool) -> Self {
        appending(content.accessibilityHidden(hidden, isEnabled: isEnabled))
    }

    public func accessibilityAddTraits(_ traits: AccessibilityTraits) -> Self {
        appending(content.accessibilityAddTraits(traits))
    }

    public func accessibilityRemoveTraits(_ traits: AccessibilityTraits) -> Self {
        appending(content.accessibilityRemoveTraits(traits))
    }

    public func accessibilitySortPriority(_ priority: Double) -> Self {
        appending(content.accessibilitySortPriority(priority))
    }

    public func accessibilityHeading(_ level: AccessibilityHeadingLevel) -> Self {
        appending(content.accessibilityHeading(level))
    }

    public func accessibilityInputLabels(_ labels: [Text]) -> Self {
        appending(content.accessibilityInputLabels(labels))
    }
    @_disfavoredOverload public func accessibilityInputLabels<S: StringProtocol>(_ labels: [S]) -> Self {
        appending(content.accessibilityInputLabels(labels))
    }
    public func accessibilityInputLabels(_ labels: [LocalizedStringKey]) -> Self {
        appending(content.accessibilityInputLabels(labels))
    }
    public func accessibilityInputLabels(_ labels: [Text], isEnabled: Bool) -> Self {
        appending(content.accessibilityInputLabels(labels, isEnabled: isEnabled))
    }
    public func accessibilityInputLabels(_ labels: [LocalizedStringKey], isEnabled: Bool) -> Self {
        appending(content.accessibilityInputLabels(labels, isEnabled: isEnabled))
    }
    @_disfavoredOverload public func accessibilityInputLabels<S: StringProtocol>(_ labels: [S], isEnabled: Bool) -> Self {
        appending(content.accessibilityInputLabels(labels, isEnabled: isEnabled))
    }

    public func accessibilityRespondsToUserInteraction(_ responds: Bool = true) -> Self {
        appending(content.accessibilityRespondsToUserInteraction(responds))
    }
    public func accessibilityRespondsToUserInteraction(_ responds: Bool, isEnabled: Bool) -> Self {
        appending(content.accessibilityRespondsToUserInteraction(responds, isEnabled: isEnabled))
    }

    public func accessibilityTextContentType(_ type: AccessibilityTextContentType) -> Self {
        appending(content.accessibilityTextContentType(type))
    }

    public func accessibilityCustomContent(_ label: Text, _ value: Text, importance: AccessibilityCustomContentImportance = .default) -> Self {
        appending(content.accessibilityCustomContent(label, value, importance: importance))
    }
    @_disfavoredOverload public func accessibilityCustomContent<S: StringProtocol, V: StringProtocol>(_ label: S, _ value: V, importance: AccessibilityCustomContentImportance = .default) -> Self {
        appending(content.accessibilityCustomContent(label, value, importance: importance))
    }
    public func accessibilityCustomContent(_ label: LocalizedStringKey, _ value: Text, importance: AccessibilityCustomContentImportance = .default) -> Self {
        appending(content.accessibilityCustomContent(label, value, importance: importance))
    }
    public func accessibilityCustomContent(_ key: AccessibilityCustomContentKey, _ value: Text?,
                                           importance: AccessibilityCustomContentImportance = .default) -> Self {
        appending(content.accessibilityCustomContent(key, value, importance: importance))
    }
    public func accessibilityCustomContent(_ key: AccessibilityCustomContentKey, _ value: some StringProtocol,
                                           importance: AccessibilityCustomContentImportance = .default) -> Self {
        appending(content.accessibilityCustomContent(key, value, importance: importance))
    }

    public func accessibilityActivationPoint(_ point: UnitPoint) -> Self {
        appending(content.accessibilityActivationPoint(point))
    }
    public func accessibilityActivationPoint(_ point: CGPoint) -> Self {
        appending(content.accessibilityActivationPoint(point))
    }
    public func accessibilityActivationPoint(_ point: UnitPoint, isEnabled: Bool) -> Self {
        appending(content.accessibilityActivationPoint(point, isEnabled: isEnabled))
    }
    public func accessibilityActivationPoint(_ point: CGPoint, isEnabled: Bool) -> Self {
        appending(content.accessibilityActivationPoint(point, isEnabled: isEnabled))
    }

    public func accessibilityDragPoint(_ point: UnitPoint, description: Text) -> Self {
        appending(content.accessibilityDragPoint(point, description: description))
    }
    public func accessibilityDragPoint(_ point: UnitPoint, description: Text, isEnabled: Bool) -> Self {
        appending(content.accessibilityDragPoint(point, description: description, isEnabled: isEnabled))
    }
    public func accessibilityDragPoint(_ point: UnitPoint, description: some StringProtocol, isEnabled: Bool = true) -> Self {
        appending(content.accessibilityDragPoint(point, description: description, isEnabled: isEnabled))
    }

    public func accessibilityDropPoint(_ point: UnitPoint, description: Text) -> Self {
        appending(content.accessibilityDropPoint(point, description: description))
    }
    public func accessibilityDropPoint(_ point: UnitPoint, description: Text, isEnabled: Bool) -> Self {
        appending(content.accessibilityDropPoint(point, description: description, isEnabled: isEnabled))
    }
    public func accessibilityDropPoint(_ point: UnitPoint, description: some StringProtocol, isEnabled: Bool = true) -> Self {
        appending(content.accessibilityDropPoint(point, description: description, isEnabled: isEnabled))
    }

    public func accessibilityScrollStatus(_ status: Text, isEnabled: Bool = true) -> Self {
        appending(content.accessibilityScrollStatus(status, isEnabled: isEnabled))
    }

    public func accessibilityAction(_ actionKind: AccessibilityActionKind = .default, _ handler: @escaping @MainActor () -> Void) -> Self {
        appending(content.accessibilityAction(actionKind, handler))
    }
    @_disfavoredOverload public func accessibilityAction<S: StringProtocol>(named name: S, _ handler: @escaping @MainActor () -> Void) -> Self {
        appending(content.accessibilityAction(named: name, handler))
    }
    public func accessibilityAction(named name: LocalizedStringKey, _ handler: @escaping @MainActor () -> Void) -> Self {
        appending(content.accessibilityAction(named: name, handler))
    }
    public func accessibilityAction(named name: Text, _ handler: @escaping @MainActor () -> Void) -> Self {
        appending(content.accessibilityAction(named: name, handler))
    }

    public func accessibilityAdjustableAction(_ handler: @escaping @MainActor (AccessibilityAdjustmentDirection) -> Void) -> Self {
        appending(content.accessibilityAdjustableAction(handler))
    }

    public func accessibilityScrollAction(_ handler: @escaping @MainActor (Edge) -> Void) -> Self {
        appending(content.accessibilityScrollAction(handler))
    }

    public func accessibilityZoomAction(_ handler: @escaping @MainActor (AccessibilityZoomGestureAction) -> Void) -> Self {
        appending(content.accessibilityZoomAction(handler))
    }
}
