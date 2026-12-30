/// The order in which toolbar items move into the overflow menu.
public struct ToolbarItemVisibilityPriority: Comparable, Hashable, Sendable {
    // Even bands hold system priorities. Relative priorities stay in the
    // interval between system values, with an independent step in that interval.
    private let band: Int
    private let step: Int

    private init(band: Int, step: Int = 0) {
        self.band = band
        self.step = step
    }

    public static let low = Self(band: -2)
    public static let automatic = Self(band: 0)
    public static let high = Self(band: 2)

    public init(lowerThan other: Self) {
        if other.band.isMultiple(of: 2) { self.init(band: other.band - 1, step: 1) }
        else { self.init(band: other.band, step: other.step - 1) }
    }

    public init(higherThan other: Self) {
        if other.band.isMultiple(of: 2) { self.init(band: other.band + 1, step: -1) }
        else { self.init(band: other.band, step: other.step + 1) }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { (lhs.band, lhs.step) < (rhs.band, rhs.step) }
}
