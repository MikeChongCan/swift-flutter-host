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
    static let groupSpacing: CGFloat = 35

    static let switchOverhang: CGFloat = 2
    static let linkChevronSize: CGFloat = 14
    static let linkChevron = CGSize(width: 7, height: 12)
    static let linkAccessoryWidth: CGFloat = 35 / 3
    static let menuChevronSize: CGFloat = 12
    static let menuChevron = CGSize(width: CGFloat(26) / 3, height: 5)
    static let menuChevronGap: CGFloat = 8 / 3
    static let menuAccessoryWidth: CGFloat = 38 / 3
    static let menuValueSpacing: CGFloat = 14 / 3

    enum Bar {
        static func largeTitleHeight(_ size: DynamicTypeSize) -> CGFloat {
            max(62, 41 * size._scale + 21)
        }
        static let buttonHeight: CGFloat = 44
        static let textPadding: CGFloat = 16
        static let symbolSize: CGFloat = 22
        static let searchHeight: CGFloat = 48
        static let searchMargin: CGFloat = 28
        static let searchGap: CGFloat = 8

        static let face = Color.dynamic(Color.rgb(244 / 255, 244 / 255, 248 / 255), Color.rgb(31 / 255, 31 / 255, 31 / 255))
        static let searchFace = Color.dynamic(Color.rgb(248 / 255, 247 / 255, 252 / 255), Color.rgb(32 / 255, 32 / 255, 32 / 255))
        static let rim = Color.dynamic(Color.rgb(0, 0, 0, 0.1), Color.rgb(1, 1, 1, 0.07))
        static let highlight = Color.dynamic(Color.rgb(1, 1, 1), Color.rgb(1, 1, 1, 0.22))
        static let rimWidth: CGFloat = 2 / 3
    }
}
