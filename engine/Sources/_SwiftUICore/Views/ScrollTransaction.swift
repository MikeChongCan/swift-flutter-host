public struct ScrollContentOffsetAdjustmentBehavior: Equatable, Sendable {
    private let enabled: Bool
    public static let automatic = Self(enabled: true)
    public static let disabled = Self(enabled: false)
}

private enum OffsetAdjustmentKey: TransactionKey {
    static let defaultValue = ScrollContentOffsetAdjustmentBehavior.automatic
}

private enum TargetAnchorKey: TransactionKey {
    static let defaultValue: UnitPoint? = nil
}

extension Transaction {
    public var scrollContentOffsetAdjustmentBehavior: ScrollContentOffsetAdjustmentBehavior {
        get { self[OffsetAdjustmentKey.self] }
        set { self[OffsetAdjustmentKey.self] = newValue }
    }

    public var scrollTargetAnchor: UnitPoint? {
        get { self[TargetAnchorKey.self] }
        set { self[TargetAnchorKey.self] = newValue }
    }
}

// Bound position changes are delivered after the graph resets its transaction.
// Capture the anchor while evaluating the modifier whose binding changed.
struct ScrollTransactionAnchor: _DynamicPropertyInstallable {
    static var _holdsState: Bool { false }
    var value: UnitPoint?

    mutating func _install(slot: inout AnyObject?, context: DynamicPropertyContext) {
        value = context.host.currentTransaction.scrollTargetAnchor
    }
}
