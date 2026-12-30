import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func accessibilityConditionsKeepExistingValuesAndCategorizedActionsWork() throws {
        var edits = 0
        let status = AccessibilityCustomContentKey("State", id: "state")
        let host = session(Text("Route")
            .accessibilityLabel { name in name; Text("East") }
            .accessibilityHint("Wrong", isEnabled: false)
            .accessibilityValue("Ready", isEnabled: true)
            .accessibilityInputLabels(["Begin"], isEnabled: true)
            .accessibilityInputLabels(["Wrong"], isEnabled: false)
            .accessibilityCustomContent(status, "Old")
            .accessibilityCustomContent(status, "Current", importance: .high)
            .accessibilityActions(category: .edit) { Button("Rename") { edits += 1 } })
        let batch = frame(host, 100)
        let (id, label) = try #require(batch.spoken.first)
        #expect(label.label == "Route, East" && label.value == "Ready" && label.hint == nil)
        #expect(batch.inputLabels[id] == ["Begin"])
        #expect(batch.customContent[id]?.map(\.value) == ["Current"])
        #expect(batch.customContent[id]?.first?.isImportant == true)
        #expect(label.actions == ["named Edit, Rename"])
        host.handle(.accessibilityAction, node: id, a: 0)
        #expect(edits == 1 && batch.reports.isEmpty)
    }

    @Test func assistiveTapUsesTheEnabledActivationPoint() throws {
        var received: CGPoint?
        let host = session(Color.red.frame(width: 100, height: 80)
            .onTapGesture { received = $0 }
            .accessibilityActivationPoint(UnitPoint(x: 0.25, y: 0.75), isEnabled: true)
            .accessibilityActivationPoint(CGPoint.zero, isEnabled: false))
        let batch = frame(host, 100)
        let id = try #require(batch.spoken.first { $0.value.actions.contains("activate ") }?.key)
        host.handle(.accessibilityAction, node: id, a: 0)
        #expect(received == CGPoint(x: 25, y: 60))
        #expect(batch.reports.isEmpty)
    }

    @Test func rotorDetailsAreAvailableWithAnExplicitNativeNavigationLimit() throws {
        struct Stop: Identifiable {
            let id: Int
            let name: String
        }
        let stops = [Stop(id: 1, name: "West"), Stop(id: 2, name: "East")]
        let line = "🚲 Ride"
        let range = try #require(line.range(of: "Ride"))
        let host = session(VStack {
            Text("Stops").accessibilityRotor("Routes", entries: stops, entryLabel: \.name)
            Text(line).accessibilityRotor(.headings, textRanges: [range])
        })
        let batch = frame(host, 100)
        #expect(batch.customContent.values.flatMap { $0.map(\.value) }.sorted() == ["East", "Ride", "West"])
        #expect(batch.reports == ["accessibilityRotor: native VoiceOver navigation"])
    }

    @Test func aCustomRotorExportsOnlyTheEntriesInItsCurrentBody() throws {
        struct Entries: AccessibilityRotorContent {
            var body: some AccessibilityRotorContent {
                Group {
                    AccessibilityRotorEntry("West", id: 1)
                    ForEach(2..<5) { index in
                        if index.isMultiple(of: 2) {
                            AccessibilityRotorEntry(Text("Stop \(index)"), id: index)
                        }
                    }
                }
            }
        }
        let host = session(Text("Trip").accessibilityRotor("Route") { Entries() })
        let batch = frame(host, 100)
        let details = try #require(batch.customContent.values.first)
        #expect(details.map(\.value) == ["West", "Stop 2", "Stop 4"])
        #expect(details.allSatisfy { $0.label == "Route" })
        #expect(batch.reports == ["accessibilityRotor: native VoiceOver navigation"])
    }
}
