#if !canImport(Accessibility)
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public protocol AXDataAxisDescriptor: NSCopying {
    var title: String { get set }
    var attributedTitle: NSAttributedString { get set }
}

public final class AXNumericDataAxisDescriptor: NSObject, AXDataAxisDescriptor {
    public enum ScaleType: Int, Sendable { case linear, ln, log10 }

    public var attributedTitle: NSAttributedString
    public var title: String {
        get { attributedTitle.string }
        set { attributedTitle = NSAttributedString(string: newValue) }
    }
    public var range: ClosedRange<Double>
    public var gridlinePositions: [Double]
    public var scaleType = ScaleType.linear
    public var valueDescriptionProvider: (Double) -> String

    public convenience init(title: String, range: ClosedRange<Double>, gridlinePositions: [Double],
                            valueDescriptionProvider: @escaping (Double) -> String) {
        self.init(attributedTitle: NSAttributedString(string: title), range: range, gridlinePositions: gridlinePositions,
                  valueDescriptionProvider: valueDescriptionProvider)
    }

    public init(attributedTitle: NSAttributedString, range: ClosedRange<Double>, gridlinePositions: [Double],
                valueDescriptionProvider: @escaping (Double) -> String) {
        self.attributedTitle = attributedTitle
        self.range = range
        self.gridlinePositions = gridlinePositions
        self.valueDescriptionProvider = valueDescriptionProvider
    }

    public func copy(with zone: NSZone? = nil) -> Any {
        let axis = AXNumericDataAxisDescriptor(attributedTitle: attributedTitle, range: range,
                                               gridlinePositions: gridlinePositions, valueDescriptionProvider: valueDescriptionProvider)
        axis.scaleType = scaleType
        return axis
    }
}

public final class AXCategoricalDataAxisDescriptor: NSObject, AXDataAxisDescriptor {
    public var attributedTitle: NSAttributedString
    public var title: String {
        get { attributedTitle.string }
        set { attributedTitle = NSAttributedString(string: newValue) }
    }
    public var categoryOrder: [String]

    public convenience init(title: String, categoryOrder: [String]) {
        self.init(attributedTitle: NSAttributedString(string: title), categoryOrder: categoryOrder)
    }

    public init(attributedTitle: NSAttributedString, categoryOrder: [String]) {
        self.attributedTitle = attributedTitle
        self.categoryOrder = categoryOrder
    }

    public func copy(with zone: NSZone? = nil) -> Any {
        AXCategoricalDataAxisDescriptor(attributedTitle: attributedTitle, categoryOrder: categoryOrder)
    }
}

public final class AXDataPointValue: NSObject, NSCopying {
    public var category: String?
    public var number: Double

    public init(category: String) { self.category = category; number = .nan }
    public init(number: Double) { self.number = number }

    public func copy(with zone: NSZone? = nil) -> Any {
        if let category { return AXDataPointValue(category: category) }
        return AXDataPointValue(number: number)
    }
}

public final class AXDataPoint: NSObject, NSCopying {
    public enum Value: Sendable {
        case category(String)
        case number(Double)

        fileprivate var object: AXDataPointValue {
            switch self {
            case .category(let category): AXDataPointValue(category: category)
            case .number(let number): AXDataPointValue(number: number)
            }
        }
    }

    public var xValue: AXDataPointValue
    public var yValue: AXDataPointValue?
    public var additionalValues: [AXDataPointValue]
    public var attributedLabel: NSAttributedString?
    public var label: String? {
        get { attributedLabel?.string }
        set { attributedLabel = newValue.map(NSAttributedString.init(string:)) }
    }

    public convenience init(x: String, y: Double? = nil, additionalValues: [Value] = [], label: String? = nil) {
        self.init(xValue: AXDataPointValue(category: x), yValue: y.map(AXDataPointValue.init(number:)),
                  values: additionalValues.map(\.object), label: label.map(NSAttributedString.init(string:)))
    }

    public convenience init(x: Double, y: Double? = nil, additionalValues: [Value] = [], label: String? = nil) {
        self.init(xValue: AXDataPointValue(number: x), yValue: y.map(AXDataPointValue.init(number:)),
                  values: additionalValues.map(\.object), label: label.map(NSAttributedString.init(string:)))
    }

    private init(xValue: AXDataPointValue, yValue: AXDataPointValue?, values: [AXDataPointValue], label: NSAttributedString?) {
        self.xValue = xValue
        self.yValue = yValue
        additionalValues = values
        attributedLabel = label
    }

    public func copy(with zone: NSZone? = nil) -> Any {
        AXDataPoint(xValue: xValue.copy() as! AXDataPointValue, yValue: yValue?.copy() as? AXDataPointValue,
                    values: additionalValues.map { $0.copy() as! AXDataPointValue }, label: attributedLabel)
    }
}

public final class AXDataSeriesDescriptor: NSObject, NSCopying {
    public var attributedName: NSAttributedString
    public var name: String {
        get { attributedName.string }
        set { attributedName = NSAttributedString(string: newValue) }
    }
    public var isContinuous: Bool
    public var dataPoints: [AXDataPoint]

    public convenience init(name: String, isContinuous: Bool, dataPoints: [AXDataPoint]) {
        self.init(attributedName: NSAttributedString(string: name), isContinuous: isContinuous, dataPoints: dataPoints)
    }

    public init(attributedName: NSAttributedString, isContinuous: Bool, dataPoints: [AXDataPoint]) {
        self.attributedName = attributedName
        self.isContinuous = isContinuous
        self.dataPoints = dataPoints
    }

    public func copy(with zone: NSZone? = nil) -> Any {
        AXDataSeriesDescriptor(attributedName: attributedName, isContinuous: isContinuous,
                               dataPoints: dataPoints.map { $0.copy() as! AXDataPoint })
    }
}

public final class AXChartDescriptor: NSObject, NSCopying {
    public enum ContentDirection: Int, Sendable {
        case leftToRight, rightToLeft, bottomToTop, topToBottom, radialClockwise, radialCounterClockwise
    }

    public var attributedTitle: NSAttributedString?
    public var title: String? {
        get { attributedTitle?.string }
        set { attributedTitle = newValue.map(NSAttributedString.init(string:)) }
    }
    public var summary: String?
    public var xAxis: any AXDataAxisDescriptor
    public var yAxis: AXNumericDataAxisDescriptor?
    public var additionalAxes: [any AXDataAxisDescriptor]
    public var series: [AXDataSeriesDescriptor]
    public var contentFrame: CGRect = .zero
    public var contentDirection = ContentDirection.leftToRight

    public convenience init(title: String? = nil, summary: String? = nil, xAxis: any AXDataAxisDescriptor,
                            yAxis: AXNumericDataAxisDescriptor? = nil, additionalAxes: [any AXDataAxisDescriptor] = [],
                            series: [AXDataSeriesDescriptor]) {
        self.init(attributedTitle: title.map(NSAttributedString.init(string:)), summary: summary, xAxis: xAxis, yAxis: yAxis,
                  additionalAxes: additionalAxes, series: series)
    }

    public init(attributedTitle: NSAttributedString?, summary: String? = nil, xAxis: any AXDataAxisDescriptor,
                yAxis: AXNumericDataAxisDescriptor? = nil, additionalAxes: [any AXDataAxisDescriptor] = [],
                series: [AXDataSeriesDescriptor]) {
        self.attributedTitle = attributedTitle
        self.summary = summary
        self.xAxis = xAxis
        self.yAxis = yAxis
        self.additionalAxes = additionalAxes
        self.series = series
    }

    public func copy(with zone: NSZone? = nil) -> Any {
        let chart = AXChartDescriptor(attributedTitle: attributedTitle, summary: summary, xAxis: xAxis.copy(with: zone) as! any AXDataAxisDescriptor,
                                      yAxis: yAxis?.copy() as? AXNumericDataAxisDescriptor,
                                      additionalAxes: additionalAxes.map { $0.copy(with: zone) as! any AXDataAxisDescriptor },
                                      series: series.map { $0.copy() as! AXDataSeriesDescriptor })
        chart.contentFrame = contentFrame
        chart.contentDirection = contentDirection
        return chart
    }
}
#endif
