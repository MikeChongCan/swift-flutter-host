import Foundation

enum PhoneMetrics {
    static let inlineBarGap: CGFloat = 10
    static let sectionHeaderGap: CGFloat = 22
    static let rowContentHeight: CGFloat = 22
    static let rowInset: CGFloat = 15
    static let dateHeight: CGFloat = 34 + 1 / 3
    static let dateLayoutHeight: CGFloat = 34 + 2 / 3
    static let timeHeight: CGFloat = 36
    static let stepperHeight: CGFloat = 32
    static let tapHeight: CGFloat = 44
    static let groupRadius: CGFloat = 26
    static let separatorHeight: CGFloat = 1
    static let headerHeight: CGFloat = 40 + 1 / 3
    static let footerTop: CGFloat = 8
    static let footerBottom: CGFloat = 6
    static let afterFooter: CGFloat = 17 + 2 / 3
    static let groupSpacing: CGFloat = 35

    static let switchOverhang: CGFloat = 2
    static let linkStroke: CGFloat = 1.92
    static let linkChevron = CGSize(width: 7, height: 12)
    static let linkAccessoryWidth: CGFloat = 35 / 3
    static let menuChevronSize: CGFloat = 12
    static let menuChevron = CGSize(width: CGFloat(26) / 3, height: 5)
    static let menuChevronGap: CGFloat = 8 / 3
    static let menuAccessoryWidth: CGFloat = 38 / 3
    static let menuValueSpacing: CGFloat = 4

    enum Bar {
        static func largeTitleHeight(_ size: DynamicTypeSize) -> CGFloat {
            max(62, 41 * size._scale + 21)
        }
        static let buttonHeight: CGFloat = 44
        static let textPadding: CGFloat = 16
        static let symbolSize: CGFloat = 22
        static let searchHeight: CGFloat = 48
        static let searchMargin: CGFloat = 28
        static let magnifier = CGSize(width: CGFloat(49) / 3, height: CGFloat(50) / 3)
        static let searchInset: CGFloat = 14
        static let promptGap: CGFloat = 10
        static let magnifierLift: CGFloat = 1 / 3
        static let searchGap: CGFloat = 8

        // A thin bright upper edge, a trough at 1/4 height, then a broad
        // highlight. The three shadow bands also lie under the middle.
        static let face: LinearGradient = {
            let edge = Color.dynamic(Color.rgb(252 / 255, 252 / 255, 1, 0.67), Color.rgb(1, 1, 1, 37 / 255))
            let low = Color.dynamic(Color.rgb(245 / 255, 245 / 255, 249 / 255, 0.67), Color.rgb(1, 1, 1, 30 / 255))
            let middle = Color.dynamic(Color.rgb(252 / 255, 252 / 255, 1, 0.67), Color.rgb(1, 1, 1, 31 / 255))
            return LinearGradient(stops: [
                .init(color: edge, location: 0),
                .init(color: edge, location: 6 / 132),
                .init(color: low, location: 0.16),
                .init(color: low, location: 0.25),
                .init(color: middle, location: 0.5),
                .init(color: middle, location: 0.87),
                .init(color: edge, location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }()
        static let disabledLabel = Color.dynamic(Color.rgb(176 / 255, 176 / 255, 176 / 255), Color.rgb(83 / 255, 83 / 255, 83 / 255))
        // These colors are drawn under the sheet scrim.
        static let dimmedFace = Color.dynamic(Color.rgb(230 / 255, 230 / 255, 232 / 255, 0.59), Color.rgb(1, 1, 1, 20 / 255))
        static let dimmedLabel = Color.dynamic(Color.rgb(58 / 255, 58 / 255, 58 / 255), Color.rgb(200 / 255, 200 / 255, 200 / 255))
        static let dimmedDisabledLabel = Color.dynamic(Color.rgb(163 / 255, 163 / 255, 163 / 255), Color.rgb(71 / 255, 71 / 255, 71 / 255))
        static let searchFace = Color.dynamic(Color.rgb(248 / 255, 247 / 255, 252 / 255), Color.rgb(32 / 255, 32 / 255, 32 / 255))
        static let hairline: CGFloat = 1 / 3
        static let shadow = Color.black.opacity(1 / 255)
        static let shadowBands: [(spread: CGFloat, drop: CGFloat)] = [(1 / 3, 14 / 3), (1, 7), (5 / 3, 9)]

        // Transverse edges reflect the surroundings. The sides have a
        // darker outer contour and little reflected light on the inside.
        static func contour(_ strength: Double) -> LinearGradient {
            let end = Color.black.opacity(0.10 * strength)
            let bend = Color.black.opacity(0.21 * strength)
            let side = Color.black.opacity(0.33 * strength)
            return profile(end, bend, side)
        }

        static func reflection(_ strength: Double) -> LinearGradient {
            let end = Color.dynamic(Color.rgb(1, 1, 1, strength), Color.rgb(1, 1, 1, 0.22 * strength))
            return profile(end, end.opacity(0.30), end.opacity(0))
        }

        private static func profile(_ end: Color, _ bend: Color, _ side: Color) -> LinearGradient {
            LinearGradient(stops: [.init(color: end, location: 0), .init(color: bend, location: 0.15),
                                   .init(color: side, location: 0.5), .init(color: bend, location: 0.85),
                                   .init(color: end, location: 1)], startPoint: .top, endPoint: .bottom)
        }
    }
}
