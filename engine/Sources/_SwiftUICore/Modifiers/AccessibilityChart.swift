import Foundation
#if canImport(Accessibility)
import Accessibility
#endif

@MainActor
public protocol AXChartDescriptorRepresentable {
    func makeChartDescriptor() -> AXChartDescriptor
    func updateChartDescriptor(_ descriptor: AXChartDescriptor)
}

extension AXChartDescriptorRepresentable {
    public func updateChartDescriptor(_ descriptor: AXChartDescriptor) {}
}

extension View {
    public func accessibilityChartDescriptor<R: AXChartDescriptorRepresentable>(_ representable: R) -> some View {
        modifier(ChartAccessibilityModifier(representable: representable))
    }
}

@MainActor
private final class ChartAccessibilityStorage {
    var descriptor: AXChartDescriptor?
}

private struct ChartAccessibilityModifier<R: AXChartDescriptorRepresentable>: ViewModifier {
    let representable: R
    @State private var storage = ChartAccessibilityStorage()
    @Environment(\.self) private var environment

    func body(content: Content) -> some View {
        let chart = EnvironmentValues.withAmbient(environment) {
            if let descriptor = storage.descriptor {
                representable.updateChartDescriptor(descriptor)
                return descriptor
            }
            let descriptor = representable.makeChartDescriptor()
            storage.descriptor = descriptor
            return descriptor
        }
        let title = chart.title
        let summary = chart.summary
        let points = EnvironmentValues.withAmbient(environment) {
            chart.series.flatMap { series in
                series.dataPoints.map { point in
                    var descriptions = [describe(point.xValue, along: chart.xAxis)]
                    if let y = point.yValue { descriptions.append(describe(y, along: chart.yAxis)) }
                    #if canImport(Accessibility)
                    let additional = point.value(forKey: "additionalValues") as? [AXDataPointValue] ?? []
                    #else
                    let additional = point.additionalValues
                    #endif
                    for (value, axis) in zip(additional, chart.additionalAxes) {
                        descriptions.append(describe(value, along: axis))
                    }
                    let label = [series.name, point.label].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
                    return AccessibilityCustomContentEntry(label: label, value: descriptions.joined(separator: ", "), isImportant: false)
                }
            }
        }
        return content._accessibility { properties in
            if properties.children == nil { properties.children = .contain }
            properties.label = properties.label ?? title
            properties.hint = properties.hint ?? summary
            properties.customContent.append(contentsOf: points)
        }
        ._unsupported(true, "accessibilityChartDescriptor: audio graphs")
    }

    private func describe(_ value: AXDataPointValue, along axis: (any AXDataAxisDescriptor)?) -> String {
        #if canImport(Accessibility)
        // These value accessors are public Objective-C properties and have no Swift overlay names.
        let category = value.value(forKey: "category") as? String
        let number = (value.value(forKey: "number") as? NSNumber)?.doubleValue
        #else
        let category: String? = value.category
        let number: Double? = value.number
        #endif
        let description: String
        if let category, !category.isEmpty {
            description = category
        } else if let number, number.isFinite {
            if let axis = axis as? AXNumericDataAxisDescriptor { description = axis.valueDescriptionProvider(number) }
            else { description = number.formatted(.number.locale(environment.locale)) }
        } else {
            description = ""
        }
        return [axis?.title ?? "", description].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
