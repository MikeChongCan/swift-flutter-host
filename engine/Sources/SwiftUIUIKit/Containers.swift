import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

@MainActor
public protocol UIScrollViewDelegate: AnyObject {
    func scrollViewDidScroll(_ scrollView: UIScrollView)
}

extension UIScrollViewDelegate {
    public func scrollViewDidScroll(_ scrollView: UIScrollView) {}
}

open class UIScrollView: UIView {
    open weak var delegate: (any UIScrollViewDelegate)?
    open var contentSize = CGSize.zero { didSet { if oldValue != contentSize { setNeedsLayout() } } }
    open var contentInset = UIEdgeInsets.zero { didSet { if oldValue != contentInset { setNeedsLayout() } } }
    open var adjustedContentInset: UIEdgeInsets { contentInset }
    open var isScrollEnabled = true { didSet { if oldValue != isScrollEnabled { looksChanged() } } }
    open var showsVerticalScrollIndicator = true { didSet { if oldValue != showsVerticalScrollIndicator { looksChanged() } } }
    open var showsHorizontalScrollIndicator = true { didSet { if oldValue != showsHorizontalScrollIndicator { looksChanged() } } }
    open var bounces = true {
        didSet { if !bounces { note("UIScrollView.bounces: uses the Flutter scroll physics") } }
    }
    open var isPagingEnabled = false {
        didSet { if isPagingEnabled { note("UIScrollView.isPagingEnabled") } }
    }
    open var alwaysBounceHorizontal = false {
        didSet { if alwaysBounceHorizontal { note("UIScrollView.alwaysBounceHorizontal") } }
    }
    open var alwaysBounceVertical = false {
        didSet { if alwaysBounceVertical { note("UIScrollView.alwaysBounceVertical") } }
    }

    private var offset = CGPoint.zero
    private(set) var scrollRequest = 0
    private(set) var requestedContentOffset = CGPoint.zero
    private(set) var animateScroll = false

    public override init(frame: CGRect) { super.init(frame: frame); clipsToBounds = true }
    public required init?(coder: NSCoder) { super.init(coder: coder); clipsToBounds = true }

    open override var bounds: CGRect {
        get { CGRect(origin: contentOffset, size: super.bounds.size) }
        set {
            super.bounds = CGRect(origin: .zero, size: newValue.size)
            contentOffset = newValue.origin
        }
    }

    open var contentOffset: CGPoint {
        get { offset }
        set { setContentOffset(newValue, animated: false) }
    }

    open func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        guard contentOffset.x.isFinite, contentOffset.y.isFinite, contentOffset != offset else { return }
        offset = contentOffset
        requestedContentOffset = contentOffset
        scrollRequest &+= 1
        animateScroll = animated
        looksChanged()
        delegate?.scrollViewDidScroll(self)
    }

    func didScroll(to point: CGPoint) {
        guard offset != point else { return }
        offset = point
        delegate?.scrollViewDidScroll(self)
    }

    open func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
        var point = contentOffset
        if rect.minX < point.x { point.x = rect.minX }
        if rect.minY < point.y { point.y = rect.minY }
        if rect.maxX > point.x + bounds.width { point.x = rect.maxX - bounds.width }
        if rect.maxY > point.y + bounds.height { point.y = rect.maxY - bounds.height }
        setContentOffset(point, animated: animated)
    }

    open private(set) lazy var contentLayoutGuide: UILayoutGuide = {
        let guide = UILayoutGuide()
        guide.identifier = "scrollContent"
        addLayoutGuide(guide)
        return guide
    }()
    open var frameLayoutGuide: UILayoutGuide { boundsGuide("scrollFrame", insets: { _ in .zero }) }

    var laidOutContentSize: CGSize {
        let guideSize = layoutGuides.first(where: { $0.identifier == "scrollContent" })?.layoutFrame.size ?? .zero
        let width = max(contentSize.width, guideSize.width, subviews.map(\.frame.maxX).max() ?? 0)
        let height = max(contentSize.height, guideSize.height, subviews.map(\.frame.maxY).max() ?? 0)
        return CGSize(width: width, height: height)
    }
}

open class UIStackView: UIView {
    public enum Distribution: Int, Sendable { case fill, fillEqually, fillProportionally, equalSpacing, equalCentering }
    public enum Alignment: Int, Sendable { case fill, leading, firstBaseline, center, trailing, lastBaseline }
    open private(set) var arrangedSubviews: [UIView] = []
    open var axis: NSLayoutConstraint.Axis = .horizontal { didSet { if oldValue != axis { invalidateIntrinsicContentSize() } } }
    open var distribution: Distribution = .fill { didSet { if oldValue != distribution { setNeedsLayout() } } }
    open var alignment: Alignment = .fill { didSet { if oldValue != alignment { setNeedsLayout() } } }
    open var spacing: CGFloat = 0 { didSet { if oldValue != spacing { invalidateIntrinsicContentSize() } } }
    open var isLayoutMarginsRelativeArrangement = false {
        didSet { if oldValue != isLayoutMarginsRelativeArrangement { invalidateIntrinsicContentSize() } }
    }

    public static let spacingUseDefault = CGFloat.greatestFiniteMagnitude
    public static let spacingUseSystem = -CGFloat.greatestFiniteMagnitude
    private var customSpacing: [ObjectIdentifier: CGFloat] = [:]

    public convenience init(arrangedSubviews: [UIView]) {
        self.init(frame: .zero)
        for view in arrangedSubviews { addArrangedSubview(view) }
    }

    open func addArrangedSubview(_ view: UIView) { insertArrangedSubview(view, at: arrangedSubviews.count) }

    open func insertArrangedSubview(_ view: UIView, at stackIndex: Int) {
        guard view !== self, !isDescendant(of: view) else { note("UIStackView.addArrangedSubview: cyclic hierarchy"); return }
        removeArrangedSubview(view)
        arrangedSubviews.insert(view, at: max(0, min(stackIndex, arrangedSubviews.count)))
        if view.superview !== self { addSubview(view) }
        invalidateIntrinsicContentSize()
    }

    open func removeArrangedSubview(_ view: UIView) {
        guard let index = arrangedSubviews.firstIndex(where: { $0 === view }) else { return }
        arrangedSubviews.remove(at: index)
        customSpacing.removeValue(forKey: ObjectIdentifier(view))
        invalidateIntrinsicContentSize()
    }

    open override func willRemoveSubview(_ subview: UIView) {
        removeArrangedSubview(subview)
        super.willRemoveSubview(subview)
    }

    open func setCustomSpacing(_ spacing: CGFloat, after arrangedSubview: UIView) {
        guard arrangedSubviews.contains(where: { $0 === arrangedSubview }) else { return }
        customSpacing[ObjectIdentifier(arrangedSubview)] = spacing
        invalidateIntrinsicContentSize()
    }

    open func customSpacing(after arrangedSubview: UIView) -> CGFloat {
        customSpacing[ObjectIdentifier(arrangedSubview)] ?? Self.spacingUseDefault
    }

    private var margins: UIEdgeInsets { isLayoutMarginsRelativeArrangement ? layoutMargins : .zero }
    private var horizontal: Bool { axis == .horizontal }

    open override var intrinsicContentSize: CGSize {
        let views = arrangedSubviews.filter { !$0.isHidden }
        let sizes = views.map(ideal)
        let inset = margins
        let main = sizes.reduce(0) { $0 + primary($1) } + gaps(views).reduce(0, +)
        let cross = sizes.map(secondary).max() ?? 0
        let result = size(main, cross)
        return CGSize(width: result.width + inset.left + inset.right, height: result.height + inset.top + inset.bottom)
    }

    open override func layoutSubviews() {
        super.layoutSubviews()
        let views = arrangedSubviews.filter { !$0.isHidden }
        guard !views.isEmpty else { return }
        let idealSizes = views.map(ideal)
        let inset = margins
        let availableSize = CGSize(width: max(0, bounds.width - inset.left - inset.right),
                                   height: max(0, bounds.height - inset.top - inset.bottom))
        var lengths = idealSizes.map(primary)
        var gaps = gaps(views)
        let available = max(0, primary(availableSize) - gaps.reduce(0, +))
        let idealLength = lengths.reduce(0, +)
        let excess = available - idealLength
        switch distribution {
        case .fill:
            if excess > 0, let index = views.indices.min(by: { views[$0].contentHuggingPriority(for: axis) < views[$1].contentHuggingPriority(for: axis) }) {
                lengths[index] += excess
            } else if excess < 0 {
                var deficit = -excess
                for index in views.indices.sorted(by: {
                    views[$0].contentCompressionResistancePriority(for: axis) < views[$1].contentCompressionResistancePriority(for: axis)
                }) {
                    let reduction = min(lengths[index], deficit)
                    lengths[index] -= reduction
                    deficit -= reduction
                }
            }
        case .fillEqually:
            lengths = Array(repeating: available / CGFloat(views.count), count: views.count)
        case .fillProportionally:
            lengths = idealLength == 0 ? Array(repeating: available / CGFloat(views.count), count: views.count)
                                       : lengths.map { available * $0 / idealLength }
        case .equalSpacing, .equalCentering:
            if excess >= 0 && !gaps.isEmpty {
                if distribution == .equalSpacing {
                    gaps = gaps.map { $0 + excess / CGFloat(gaps.count) }
                } else {
                    let between = (primary(availableSize) - (lengths.first! + lengths.last!) / 2) / CGFloat(gaps.count)
                    gaps = gaps.indices.map { max(gaps[$0], between - (lengths[$0] + lengths[$0 + 1]) / 2) }
                }
            } else if idealLength > 0 && excess < 0 {
                lengths = lengths.map { $0 * available / idealLength }
            }
        }

        let rtl = horizontal && environmentValues.layoutDirection == .rightToLeft
        var position: CGFloat = 0
        let baselines = views.map { ($0 as? UILabel)?.displayFont.ascender ?? secondary(ideal($0)) }
        let baseline = baselines.max() ?? 0
        for index in views.indices {
            let crossAvailable = secondary(availableSize)
            let crossLength = alignment == .fill ? crossAvailable : min(crossAvailable, secondary(idealSizes[index]))
            var cross: CGFloat
            switch alignment {
            case .center: cross = (crossAvailable - crossLength) / 2
            case .trailing: cross = crossAvailable - crossLength
            case .firstBaseline: cross = horizontal ? max(0, baseline - baselines[index]) : 0
            case .lastBaseline: cross = crossAvailable - crossLength
            case .fill, .leading: cross = 0
            }
            if !horizontal && environmentValues.layoutDirection == .rightToLeft { cross = crossAvailable - crossLength - cross }
            let along = rtl ? primary(availableSize) - position - lengths[index] : position
            let offset = size(along, cross)
            views[index].frame = CGRect(origin: CGPoint(x: offset.width + bounds.minX + inset.left, y: offset.height + bounds.minY + inset.top),
                                        size: size(lengths[index], crossLength))
            position += lengths[index] + (index < gaps.count ? gaps[index] : 0)
        }
    }

    private func ideal(_ view: UIView) -> CGSize {
        let size = view.intrinsicContentSize
        return CGSize(width: size.width < 0 ? view.frame.width : size.width, height: size.height < 0 ? view.frame.height : size.height)
    }

    private func gaps(_ views: [UIView]) -> [CGFloat] {
        views.dropLast().map {
            switch customSpacing(after: $0) {
            case Self.spacingUseDefault: spacing == Self.spacingUseSystem ? 8 : spacing
            case Self.spacingUseSystem: 8
            case let custom: custom
            }
        }
    }

    private func primary(_ size: CGSize) -> CGFloat { horizontal ? size.width : size.height }
    private func secondary(_ size: CGSize) -> CGFloat { horizontal ? size.height : size.width }
    private func size(_ main: CGFloat, _ cross: CGFloat) -> CGSize {
        horizontal ? CGSize(width: main, height: cross) : CGSize(width: cross, height: main)
    }
}
