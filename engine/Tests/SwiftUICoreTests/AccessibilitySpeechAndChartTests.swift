import Foundation
import SwiftUIHeadless
import Testing
import _SwiftUICore
#if canImport(Accessibility)
import Accessibility
#endif

@MainActor
@Suite(.serialized)
struct AccessibilitySpeechAndChartTests {
    @Test func invalidationUsesRedactionOnlyForMarkedContent() {
        let host = TestHost(VStack {
            Text("Pending").invalidatableContent()
            Text("Controls").invalidatableContent(false)
            Text("Fresh").invalidatableContent().unredacted()
        }.redacted(reason: .invalidated), interfaceFamily: .phone)
        let resolved = host.allViews.compactMap { view -> ResolvedText? in
            if case .text(let content) = view.content { return content }; return nil
        }
        #expect(resolved.count == 3)
        #expect(resolved.filter(\.isRedacted).count == 1)
        #expect(resolved.filter { !$0.isRedacted }.map(\.string) == ["Controls", "Fresh"])
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test func spellingRangesFollowTheRenderedUTF16Text() {
        let text = Text(verbatim: "Code ") + Text(verbatim: "A📘B").speechSpellsOutCharacters()
        let host = TestHost(text, interfaceFamily: .phone)
        let resolved = host.allViews.compactMap { view -> ResolvedText? in
            if case .text(let content) = view.content { return content }; return nil
        }
        #expect(resolved.first?.string == "Code A📘B")
        #expect(resolved.first?._spellOutRanges == [5..<9])
    }

    @Test func systemSpeechAndDisplayLimitsAreReportedWhenRequested() {
        let host = TestHost(Text("Notice")
            .padding(4)
            .accessibilityIgnoresInvertColors()
            .speechAdjustedPitch(0.4)
            .speechAlwaysIncludesPunctuation()
            .speechAnnouncementsQueued(false))
        #expect(Set(host.backend.unsupported) == [
            "accessibilityIgnoresInvertColors: display inversion applies to the entire surface",
            "speechAdjustedPitch", "speechAlwaysIncludesPunctuation", "speechAnnouncementsQueued",
        ])
    }

    @MainActor private final class Recorder {
        var makes = 0
        var updates = 0
    }

    private struct WeeklyChart: AXChartDescriptorRepresentable {
        let count: Double
        let recorder: Recorder

        func makeChartDescriptor() -> AXChartDescriptor {
            recorder.makes += 1
            let weekday = AXCategoricalDataAxisDescriptor(title: "Day", categoryOrder: ["Monday"])
            let count = AXNumericDataAxisDescriptor(title: "Units", range: 0...50, gridlinePositions: [10, 20]) {
                "\(Int($0)) available"
            }
            return AXChartDescriptor(title: "Stock", summary: "Weekly inventory", xAxis: weekday, yAxis: count,
                                     series: [series])
        }

        func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
            recorder.updates += 1
            descriptor.series = [series]
        }

        private var series: AXDataSeriesDescriptor {
            AXDataSeriesDescriptor(name: "Inventory", isContinuous: false,
                                   dataPoints: [AXDataPoint(x: "Monday", y: count, label: "Report")])
        }
    }

    @Test func chartMakesAnAccessibleDescriptionAndUpdatesTheExistingDescriptor() throws {
        let recorder = Recorder()
        func content(_ count: Double) -> some View {
            Rectangle().fill(.blue).accessibilityChartDescriptor(WeeklyChart(count: count, recorder: recorder))
        }
        let host = TestHost(content(12), interfaceFamily: .phone)
        let first = try #require(host.allViews.first { $0.accessibility?.label == "Stock" }?.accessibility)
        #expect(first.hint == "Weekly inventory")
        #expect(first.customContent.first?.label == "Inventory, Report")
        #expect(first.customContent.first?.value == "Day, Monday, Units, 12 available")
        #expect(host.backend.unsupported.contains("accessibilityChartDescriptor: audio graphs"))

        host.graph.setRootView(content(27))
        host.flush()
        #expect(recorder.makes == 1 && recorder.updates > 0)
        let updated = try #require(host.allViews.first { $0.accessibility?.label == "Stock" }?.accessibility)
        #expect(updated.customContent.first?.value == "Day, Monday, Units, 27 available")
    }
}
