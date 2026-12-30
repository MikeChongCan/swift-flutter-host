import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

public struct UILayoutPriority: RawRepresentable, Comparable, Hashable, Sendable {
    public var rawValue: Float
    public init(rawValue: Float) { self.rawValue = rawValue }
    public static let required = Self(rawValue: 1_000)
    public static let defaultHigh = Self(rawValue: 750)
    public static let defaultLow = Self(rawValue: 250)
    public static let fittingSizeLevel = Self(rawValue: 50)
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

@MainActor
public class NSLayoutAnchor<AnchorType>: NSObject {
    weak var item: AnyObject?
    let attribute: NSLayoutConstraint.Attribute

    init(_ item: AnyObject, _ attribute: NSLayoutConstraint.Attribute) {
        self.item = item
        self.attribute = attribute
    }

    public func constraint(equalTo anchor: NSLayoutAnchor<AnchorType>, constant: CGFloat = 0) -> NSLayoutConstraint {
        constraint(.equal, anchor, 1, constant)
    }
    public func constraint(greaterThanOrEqualTo anchor: NSLayoutAnchor<AnchorType>, constant: CGFloat = 0) -> NSLayoutConstraint {
        constraint(.greaterThanOrEqual, anchor, 1, constant)
    }
    public func constraint(lessThanOrEqualTo anchor: NSLayoutAnchor<AnchorType>, constant: CGFloat = 0) -> NSLayoutConstraint {
        constraint(.lessThanOrEqual, anchor, 1, constant)
    }

    func constraint(_ relation: NSLayoutConstraint.Relation, _ other: NSLayoutAnchor<AnchorType>?,
                    _ multiplier: CGFloat, _ constant: CGFloat) -> NSLayoutConstraint {
        NSLayoutConstraint(first: item, attribute: attribute, relation: relation, second: other?.item,
                           secondAttribute: other?.attribute ?? .notAnAttribute, multiplier: multiplier, constant: constant)
    }
}

public final class NSLayoutXAxisAnchor: NSLayoutAnchor<NSLayoutXAxisAnchor> {}
public final class NSLayoutYAxisAnchor: NSLayoutAnchor<NSLayoutYAxisAnchor> {}

public final class NSLayoutDimension: NSLayoutAnchor<NSLayoutDimension> {
    public func constraint(equalToConstant constant: CGFloat) -> NSLayoutConstraint { constraint(.equal, nil, 1, constant) }
    public func constraint(greaterThanOrEqualToConstant constant: CGFloat) -> NSLayoutConstraint { constraint(.greaterThanOrEqual, nil, 1, constant) }
    public func constraint(lessThanOrEqualToConstant constant: CGFloat) -> NSLayoutConstraint { constraint(.lessThanOrEqual, nil, 1, constant) }

    public func constraint(equalTo anchor: NSLayoutDimension, multiplier: CGFloat, constant: CGFloat = 0) -> NSLayoutConstraint {
        constraint(.equal, anchor, multiplier, constant)
    }
    public func constraint(greaterThanOrEqualTo anchor: NSLayoutDimension, multiplier: CGFloat, constant: CGFloat = 0) -> NSLayoutConstraint {
        constraint(.greaterThanOrEqual, anchor, multiplier, constant)
    }
    public func constraint(lessThanOrEqualTo anchor: NSLayoutDimension, multiplier: CGFloat, constant: CGFloat = 0) -> NSLayoutConstraint {
        constraint(.lessThanOrEqual, anchor, multiplier, constant)
    }
}

@MainActor
open class NSLayoutConstraint: NSObject {
    public enum Axis: Int, Hashable, Sendable { case horizontal, vertical }
    public enum Relation: Int, Sendable { case lessThanOrEqual = -1, equal, greaterThanOrEqual }
    public enum Attribute: Int, Sendable {
        case notAnAttribute, left, right, top, bottom, leading, trailing, width, height, centerX, centerY
        case lastBaseline, firstBaseline, leftMargin, rightMargin, topMargin, bottomMargin
        case leadingMargin, trailingMargin, centerXWithinMargins, centerYWithinMargins
    }

    public private(set) weak var firstItem: AnyObject?
    public private(set) weak var secondItem: AnyObject?
    public let firstAttribute: Attribute
    public let secondAttribute: Attribute
    public let relation: Relation
    public let multiplier: CGFloat
    open var constant: CGFloat { didSet { if oldValue != constant { owner?.setNeedsLayout() } } }
    open var priority: UILayoutPriority = .required { didSet { if oldValue != priority { owner?.setNeedsLayout() } } }
    open var identifier: String?
    private weak var owner: UIView?
    var reportedConflict = false

    open var isActive: Bool {
        get { owner != nil }
        set {
            if newValue {
                guard owner == nil else { return }
                guard let first = itemView(firstItem) else { note("NSLayoutConstraint.activate: missing first item"); return }
                let second = itemView(secondItem)
                guard secondAttribute == .notAnAttribute || second != nil else {
                    note("NSLayoutConstraint.activate: missing second item")
                    return
                }
                var candidate: UIView? = first
                while let view = candidate, let second, !second.isDescendant(of: view) { candidate = view.superview }
                guard let candidate else { note("NSLayoutConstraint.activate: items have no common ancestor"); return }
                owner = candidate
                candidate.installedConstraints.append(self)
                candidate.setNeedsLayout()
            } else if let owner {
                self.owner = nil
                owner.installedConstraints.removeAll { $0 === self }
                owner.setNeedsLayout()
            }
        }
    }

    public convenience init(item view1: Any, attribute attr1: Attribute, relatedBy relation: Relation,
                            toItem view2: Any?, attribute attr2: Attribute, multiplier: CGFloat, constant: CGFloat) {
        self.init(first: view1 as AnyObject, attribute: attr1, relation: relation,
                  second: view2.map { $0 as AnyObject }, secondAttribute: attr2, multiplier: multiplier, constant: constant)
    }

    init(first: AnyObject?, attribute: Attribute, relation: Relation, second: AnyObject?,
         secondAttribute: Attribute, multiplier: CGFloat, constant: CGFloat) {
        firstItem = first
        secondItem = second
        firstAttribute = attribute
        self.secondAttribute = secondAttribute
        self.relation = relation
        self.multiplier = multiplier
        self.constant = constant
    }

    public static func activate(_ constraints: [NSLayoutConstraint]) { for constraint in constraints { constraint.isActive = true } }
    public static func deactivate(_ constraints: [NSLayoutConstraint]) { for constraint in constraints { constraint.isActive = false } }

    func referencesSubtree(_ view: UIView) -> Bool {
        [itemView(firstItem), itemView(secondItem)].contains { $0?.isDescendant(of: view) == true }
    }
}

@MainActor
private func itemView(_ item: AnyObject?) -> UIView? { (item as? UIView) ?? (item as? UILayoutGuide)?.owningView }

@MainActor
open class UILayoutGuide: NSObject {
    public internal(set) weak var owningView: UIView?
    open var identifier = ""
    open internal(set) var layoutFrame = CGRect.zero
    // A guide tied to its owner's bounds has no independent layout variables.
    var insets: ((UIView) -> UIEdgeInsets)?

    public var leadingAnchor: NSLayoutXAxisAnchor { .init(self, .leading) }
    public var trailingAnchor: NSLayoutXAxisAnchor { .init(self, .trailing) }
    public var leftAnchor: NSLayoutXAxisAnchor { .init(self, .left) }
    public var rightAnchor: NSLayoutXAxisAnchor { .init(self, .right) }
    public var topAnchor: NSLayoutYAxisAnchor { .init(self, .top) }
    public var bottomAnchor: NSLayoutYAxisAnchor { .init(self, .bottom) }
    public var centerXAnchor: NSLayoutXAxisAnchor { .init(self, .centerX) }
    public var centerYAnchor: NSLayoutYAxisAnchor { .init(self, .centerY) }
    public var widthAnchor: NSLayoutDimension { .init(self, .width) }
    public var heightAnchor: NSLayoutDimension { .init(self, .height) }
}

extension UIView {
    public var leadingAnchor: NSLayoutXAxisAnchor { .init(self, .leading) }
    public var trailingAnchor: NSLayoutXAxisAnchor { .init(self, .trailing) }
    public var leftAnchor: NSLayoutXAxisAnchor { .init(self, .left) }
    public var rightAnchor: NSLayoutXAxisAnchor { .init(self, .right) }
    public var topAnchor: NSLayoutYAxisAnchor { .init(self, .top) }
    public var bottomAnchor: NSLayoutYAxisAnchor { .init(self, .bottom) }
    public var centerXAnchor: NSLayoutXAxisAnchor { .init(self, .centerX) }
    public var centerYAnchor: NSLayoutYAxisAnchor { .init(self, .centerY) }
    public var widthAnchor: NSLayoutDimension { .init(self, .width) }
    public var heightAnchor: NSLayoutDimension { .init(self, .height) }
    public var firstBaselineAnchor: NSLayoutYAxisAnchor { .init(self, .firstBaseline) }
    public var lastBaselineAnchor: NSLayoutYAxisAnchor { .init(self, .lastBaseline) }

    public var constraints: [NSLayoutConstraint] { installedConstraints }
    public func addConstraint(_ constraint: NSLayoutConstraint) { constraint.isActive = true }
    public func addConstraints(_ constraints: [NSLayoutConstraint]) { NSLayoutConstraint.activate(constraints) }
    public func removeConstraint(_ constraint: NSLayoutConstraint) { constraint.isActive = false }
    public func removeConstraints(_ constraints: [NSLayoutConstraint]) { NSLayoutConstraint.deactivate(constraints) }

    public var safeAreaLayoutGuide: UILayoutGuide { boundsGuide("safeArea", insets: { $0.safeAreaInsets }) }
    public var layoutMarginsGuide: UILayoutGuide { boundsGuide("layoutMargins", insets: { $0.layoutMargins }) }
    public var readableContentGuide: UILayoutGuide {
        note("UIView.readableContentGuide: uses layout margins")
        return layoutMarginsGuide
    }

    func boundsGuide(_ identifier: String, insets: @escaping (UIView) -> UIEdgeInsets) -> UILayoutGuide {
        if let guide = layoutGuides.first(where: { $0.identifier == identifier && $0.insets != nil }) { return guide }
        let guide = UILayoutGuide()
        guide.identifier = identifier
        guide.insets = insets
        addLayoutGuide(guide)
        return guide
    }

    public func addLayoutGuide(_ guide: UILayoutGuide) {
        guard guide.owningView !== self else { return }
        guide.owningView?.removeLayoutGuide(guide)
        guide.owningView = self
        layoutGuides.append(guide)
        setNeedsLayout()
    }

    public func removeLayoutGuide(_ guide: UILayoutGuide) {
        guard guide.owningView === self else { return }
        var ancestor: UIView? = self
        while let view = ancestor {
            for constraint in view.installedConstraints where constraint.firstItem === guide || constraint.secondItem === guide {
                constraint.isActive = false
            }
            ancestor = view.superview
        }
        layoutGuides.removeAll { $0 === guide }
        guide.owningView = nil
        setNeedsLayout()
    }

    public func setContentHuggingPriority(_ priority: UILayoutPriority, for axis: NSLayoutConstraint.Axis) {
        guard priority != contentHugging[axis] else { return }
        contentHugging[axis] = priority
        invalidateIntrinsicContentSize()
    }

    public func contentHuggingPriority(for axis: NSLayoutConstraint.Axis) -> UILayoutPriority { contentHugging[axis] ?? .defaultLow }

    public func setContentCompressionResistancePriority(_ priority: UILayoutPriority, for axis: NSLayoutConstraint.Axis) {
        guard priority != compressionResistance[axis] else { return }
        compressionResistance[axis] = priority
        invalidateIntrinsicContentSize()
    }

    public func contentCompressionResistancePriority(for axis: NSLayoutConstraint.Axis) -> UILayoutPriority {
        compressionResistance[axis] ?? .defaultHigh
    }

    public func systemLayoutSizeFitting(_ targetSize: CGSize) -> CGSize {
        systemLayoutSizeFitting(targetSize, withHorizontalFittingPriority: .fittingSizeLevel, verticalFittingPriority: .fittingSizeLevel)
    }

    public func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority,
                                        verticalFittingPriority vertical: UILayoutPriority) -> CGSize {
        UIKitConstraintLayout(root: self).fit(targetSize, horizontal: horizontal, vertical: vertical)
    }

    public func isDescendant(of view: UIView) -> Bool {
        var ancestor: UIView? = self
        while let candidate = ancestor {
            if candidate === view { return true }
            ancestor = candidate.superview
        }
        return false
    }
}

@MainActor
func solveUIKitConstraints(in root: UIView) {
    let solver = UIKitConstraintLayout(root: root)
    solver.layout()
}

// Active constraints and the intrinsic and frame suggestions are linear relations
// over each guide/view's position and size in the represented tree.
@MainActor
private struct UIKitConstraintLayout {
    private struct Expression {
        var factors: [Int: CGFloat] = [:]
        var constant: CGFloat = 0
        mutating func add(_ other: Self, scale: CGFloat = 1) {
            for (column, factor) in other.factors { factors[column, default: 0] += scale * factor }
            constant += scale * other.constant
        }
        func value(in values: [CGFloat]) -> CGFloat {
            factors.reduce(constant) { $0 + $1.value * values[$1.key] }
        }
    }

    private struct Rule {
        var expression: Expression
        var relation: NSLayoutConstraint.Relation = .equal
        var priority: Float
        var source: NSLayoutConstraint?
    }

    private struct Basis {
        // Each row solves its pivot in terms of larger column indices.
        var rows: [Int: Expression] = [:]
        mutating func insert(_ input: Expression) -> Bool {
            var row = input
            for column in input.factors.keys.sorted() where abs(row.factors[column] ?? 0) > 0.0001 {
                guard let solved = rows[column] else { continue }
                row.add(solved, scale: -(row.factors[column] ?? 0))
                // Reduction can add columns that did not appear in the original rule.
                return insert(row)
            }
            guard let pivot = row.factors.keys.filter({ abs(row.factors[$0] ?? 0) > 0.0001 }).min(),
                  let divisor = row.factors[pivot] else { return abs(row.constant) < 0.001 }
            row.factors = row.factors.mapValues { $0 / divisor }
            row.constant /= divisor
            rows[pivot] = row
            return true
        }
        func solution(count: Int) -> [CGFloat] {
            var values = Array(repeating: CGFloat.zero, count: count)
            for column in rows.keys.sorted(by: >) {
                if let row = rows[column] { values[column] = -row.value(in: values) }
            }
            return values
        }
    }

    let root: UIView
    private let objects: [AnyObject]
    private let indices: [ObjectIdentifier: Int]
    private let constraints: [NSLayoutConstraint]
    private let guides: [UILayoutGuide]

    init(root: UIView) {
        self.root = root
        var views: [UIView] = []
        func collect(_ view: UIView) {
            views.append(view)
            for child in view.drawingSubviews { collect(child) }
        }
        collect(root)
        guides = views.flatMap(\.layoutGuides)
        constraints = views.flatMap(\.installedConstraints)
        let constrained = Set(constraints.flatMap { [$0.firstItem, $0.secondItem].compactMap { $0 }.map(ObjectIdentifier.init) })
        objects = [root] + views.dropFirst().filter { constrained.contains(ObjectIdentifier($0)) }
            + guides.filter { $0.insets == nil && constrained.contains(ObjectIdentifier($0)) }
        indices = Dictionary(uniqueKeysWithValues: objects.enumerated().map { (ObjectIdentifier($1), $0 * 4) })
    }

    func layout() {
        if !constraints.isEmpty {
            let value = solve(rootSize: root.bounds.size, horizontal: 2_000, vertical: 2_000, reports: true)
            for (index, object) in objects.enumerated().dropFirst() {
                let origin = position(object, values: value)
                let parent = (object as? UIView)?.superview ?? (object as? UILayoutGuide)?.owningView
                let parentOrigin = parent.map { position($0, values: value) } ?? .zero
                let frame = CGRect(x: origin.x - parentOrigin.x, y: origin.y - parentOrigin.y,
                                   width: max(0, value[index * 4 + 2]), height: max(0, value[index * 4 + 3]))
                if let view = object as? UIView { view.frame = frame }
                if let guide = object as? UILayoutGuide { guide.layoutFrame = frame }
            }
        }
        for guide in guides {
            guard let owner = guide.owningView, let insets = guide.insets?(owner) else { continue }
            let rect = owner.bounds
            guide.layoutFrame = CGRect(x: rect.minX + insets.left, y: rect.minY + insets.top,
                                       width: max(0, rect.width - insets.left - insets.right),
                                       height: max(0, rect.height - insets.top - insets.bottom))
        }
    }

    func fit(_ size: CGSize, horizontal: UILayoutPriority, vertical: UILayoutPriority) -> CGSize {
        let result = solve(rootSize: size, horizontal: horizontal.rawValue, vertical: vertical.rawValue, reports: false)
        return CGSize(width: max(0, result[2]), height: max(0, result[3]))
    }

    private func position(_ object: AnyObject, values: [CGFloat]) -> CGPoint {
        CGPoint(x: expression(object, index: 0).value(in: values), y: expression(object, index: 1).value(in: values))
    }

    private func expression(_ object: AnyObject, index: Int) -> Expression {
        if let id = indices[ObjectIdentifier(object)] { return Expression(factors: [id + index: 1]) }
        guard let view = object as? UIView else { return Expression() }
        let properties = [view.frame.minX, view.frame.minY, view.frame.width, view.frame.height]
        var result = Expression(constant: properties[index])
        if index < 2, let parent = view.superview { result.add(expression(parent, index: index)) }
        return result
    }

    private func anchor(_ item: AnyObject?, _ attribute: NSLayoutConstraint.Attribute) -> Expression {
        guard let item, let owner = itemView(item) else { return Expression() }
        let guide = item as? UILayoutGuide
        let anchorItem: AnyObject = guide?.insets != nil ? owner : item
        var insets = guide?.insets?(owner) ?? .zero
        let direction = owner.environmentValues.layoutDirection
        var attribute = attribute
        switch attribute {
        case .leftMargin, .rightMargin, .topMargin, .bottomMargin, .leadingMargin, .trailingMargin,
             .centerXWithinMargins, .centerYWithinMargins:
            insets = owner.layoutMargins
            switch attribute {
            case .leftMargin: attribute = .left
            case .rightMargin: attribute = .right
            case .topMargin: attribute = .top
            case .bottomMargin: attribute = .bottom
            case .leadingMargin: attribute = .leading
            case .trailingMargin: attribute = .trailing
            case .centerXWithinMargins: attribute = .centerX
            default: attribute = .centerY
            }
        default: break
        }
        if attribute == .leading { attribute = direction == .leftToRight ? .left : .right }
        if attribute == .trailing { attribute = direction == .leftToRight ? .right : .left }
        var result: Expression
        switch attribute {
        case .left, .right, .centerX:
            result = expression(anchorItem, index: 0)
            result.constant += insets.left
            let fraction: CGFloat = attribute == .right ? 1 : attribute == .centerX ? 0.5 : 0
            result.add(expression(anchorItem, index: 2), scale: fraction)
            result.constant -= fraction * (insets.left + insets.right)
        case .top, .bottom, .centerY, .firstBaseline, .lastBaseline:
            result = expression(anchorItem, index: 1)
            result.constant += insets.top
            if let label = owner as? UILabel, attribute == .firstBaseline || attribute == .lastBaseline {
                if attribute == .lastBaseline { result.add(expression(anchorItem, index: 3)) }
                result.constant += attribute == .firstBaseline ? label.displayFont.ascender : label.displayFont.descender
            } else {
                let fraction: CGFloat = attribute == .top ? 0 : attribute == .centerY ? 0.5 : 1
                result.add(expression(anchorItem, index: 3), scale: fraction)
                result.constant -= fraction * (insets.top + insets.bottom)
            }
        case .width:
            result = expression(anchorItem, index: 2)
            result.constant -= insets.left + insets.right
        case .height:
            result = expression(anchorItem, index: 3)
            result.constant -= insets.top + insets.bottom
        default: return Expression()
        }
        return result
    }

    private func solve(rootSize: CGSize, horizontal: Float, vertical: Float, reports: Bool) -> [CGFloat] {
        var rules: [Rule] = []
        for constraint in constraints {
            guard constraint.constant.isFinite, constraint.multiplier.isFinite, constraint.priority.rawValue.isFinite else {
                if reports { note("NSLayoutConstraint: nonfinite value") }
                continue
            }
            var lhs = anchor(constraint.firstItem, constraint.firstAttribute)
            lhs.add(anchor(constraint.secondItem, constraint.secondAttribute), scale: -constraint.multiplier)
            lhs.constant -= constraint.constant
            rules.append(Rule(expression: lhs, relation: constraint.relation, priority: constraint.priority.rawValue, source: constraint))
        }
        func suggest(_ column: Int, _ value: CGFloat, priority: Float, relation: NSLayoutConstraint.Relation = .equal) {
            guard value.isFinite else { return }
            rules.append(Rule(expression: Expression(factors: [column: 1], constant: -value), relation: relation, priority: priority))
        }
        suggest(0, 0, priority: 2_000)
        suggest(1, 0, priority: 2_000)
        suggest(2, rootSize.width, priority: horizontal)
        suggest(3, rootSize.height, priority: vertical)
        for (index, object) in objects.enumerated() {
            let column = index * 4
            suggest(column + 2, 0, priority: 1_500, relation: .greaterThanOrEqual)
            suggest(column + 3, 0, priority: 1_500, relation: .greaterThanOrEqual)
            if let view = object as? UIView, view === root || !view.translatesAutoresizingMaskIntoConstraints {
                let size = view.intrinsicContentSize
                for (axis, length) in [(NSLayoutConstraint.Axis.horizontal, size.width), (.vertical, size.height)] where length >= 0 {
                    let dimension = column + (axis == .horizontal ? 2 : 3)
                    suggest(dimension, length, priority: view.contentHuggingPriority(for: axis).rawValue, relation: .lessThanOrEqual)
                    suggest(dimension, length, priority: view.contentCompressionResistancePriority(for: axis).rawValue, relation: .greaterThanOrEqual)
                }
            }
            guard index > 0 else { continue }
            let rect = (object as? UIView)?.frame ?? (object as? UILayoutGuide)?.layoutFrame ?? .zero
            let parent = (object as? UIView)?.superview ?? (object as? UILayoutGuide)?.owningView
            for (offset, value) in [rect.minX, rect.minY, rect.width, rect.height].enumerated() {
                guard value.isFinite else { continue }
                var stay = Expression(factors: [column + offset: 1], constant: -value)
                if offset < 2, let parent { stay.add(expression(parent, index: offset), scale: -1) }
                rules.append(Rule(expression: stay, priority: 0))
            }
        }
        let order = rules.indices.sorted { lhs, rhs in
            if rules[lhs].priority != rules[rhs].priority { return rules[lhs].priority > rules[rhs].priority }
            let lhsEquality = rules[lhs].relation == .equal
            let rhsEquality = rules[rhs].relation == .equal
            if lhsEquality != rhsEquality { return lhsEquality }
            return lhs < rhs
        }
        func violates(_ rule: Rule, in values: [CGFloat]) -> Bool {
            let value = rule.expression.value(in: values)
            switch rule.relation {
            case .equal: return abs(value) > 0.001
            case .greaterThanOrEqual: return value < -0.001
            case .lessThanOrEqual: return value > 0.001
            }
        }

        func solve(_ bounds: Set<Int>) -> [CGFloat] {
            var basis = Basis()
            for index in order where rules[index].relation == .equal || bounds.contains(index) {
                _ = basis.insert(rules[index].expression)
            }
            return basis.solution(count: objects.count * 4)
        }

        var bounds: Set<Int> = []
        var result = solve(bounds)
        while let next = order.first(where: {
            rules[$0].relation != .equal && !bounds.contains($0) && violates(rules[$0], in: result)
        }) {
            bounds.insert(next)
            result = solve(bounds)
        }

        // A bound may stop being tight after another bound is introduced. For
        // example, a minimum height and an aspect ratio can imply a width
        // larger than its earlier minimum. Release the earlier boundary if
        // doing so satisfies a higher-priority rule without losing another.
        if bounds.contains(where: { violates(rules[$0], in: result) }) {
            for boundary in order.reversed() where bounds.contains(boundary) {
                let relaxed = bounds.subtracting([boundary])
                let candidate = solve(relaxed)
                guard !violates(rules[boundary], in: candidate),
                      let firstDifference = order.first(where: {
                          violates(rules[$0], in: candidate) != violates(rules[$0], in: result)
                      }),
                      !violates(rules[firstDifference], in: candidate) else { continue }
                bounds = relaxed
                result = candidate
            }
        }
        if reports {
            for rule in rules {
                guard let constraint = rule.source, constraint.priority == .required else { continue }
                let conflict = violates(rule, in: result)
                if conflict && !constraint.reportedConflict { note("NSLayoutConstraint: unsatisfiable required constraints") }
                constraint.reportedConflict = conflict
            }
        }
        return result
    }
}
