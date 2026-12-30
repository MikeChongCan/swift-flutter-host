import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct AccessibilityRotorTests {
    struct Stop: Identifiable {
        var id: Int
        var name: String
        var isOpen: Bool
    }

    struct Route: AccessibilityRotorContent {
        let stops: [Stop]
        var body: some AccessibilityRotorContent {
            AccessibilityRotorEntry("Start", id: 0)
            Group {
                ForEach(stops) { stop in
                    if stop.isOpen {
                        AccessibilityRotorEntry(stop.name, id: stop.id)
                    }
                }
                ForEach(1..<3) { index in
                    AccessibilityRotorEntry(Text("Leg \(index)"), id: "leg-\(index)")
                }
            }
        }
    }

    @Test func aCustomRotorUpdatesInOrderWithoutInvokingPrepare() throws {
        let log = ScrollLog()
        struct Screen: View {
            var log: ScrollLog
            @State var extra = false
            @Namespace var stops
            var body: some View {
                VStack {
                    Button("Change") { extra.toggle() }
                    Text("Trip").accessibilityRotor("Route") {
                        Route(stops: [Stop(id: 1, name: "Oak", isOpen: true),
                                      Stop(id: 2, name: "Elm", isOpen: extra)])
                        if extra {
                            AccessibilityRotorEntry("Finish", id: 3, in: stops) { log.events.append("finish") }
                        } else {
                            AccessibilityRotorEntry(LocalizedStringResource("Short"), id: "short")
                        }
                    }
                }
            }
        }
        let host = TestHost(Screen(log: log))
        func details() throws -> [String] {
            let values = try #require(host.view(withText: "Trip")?.accessibility?.customContent)
            #expect(values.allSatisfy { $0.label == "Route" })
            return values.map(\.value)
        }
        #expect(try details() == ["Start", "Oak", "Leg 1", "Leg 2", "Short"])
        host.tap("Change")
        #expect(try details() == ["Start", "Oak", "Elm", "Leg 1", "Leg 2", "Finish"])
        #expect(log.events.isEmpty)
    }

    @Test func keyedCollectionSupportsMultipleEntriesPerElement() throws {
        let host = TestHost(Text("Map").accessibilityRotor(.headings) {
            ForEach(["West", "East"], id: \.self) { area in
                AccessibilityRotorEntry(area, id: area)
                AccessibilityRotorEntry("Exit \(area)", id: "end-\(area)")
            }
        })
        let values = try #require(host.view(withText: "Map")?.accessibility?.customContent)
        #expect(values.map(\.value) == ["West", "Exit West", "East", "Exit East"])
    }

    @Test func loopsPreserveRepeatedEntriesAndEmptyGroupsAddNothing() throws {
        let host = TestHost(Text("Track").accessibilityRotor(LocalizedStringResource("Laps")) {
            for lap in 1...2 {
                AccessibilityRotorEntry("Finish", id: lap)
            }
            ForEach([Stop]()) { stop in AccessibilityRotorEntry(stop.name, id: stop.id) }
        })
        let values = try #require(host.view(withText: "Track")?.accessibility?.customContent)
        #expect(values.map(\.label) == ["Laps", "Laps"])
        #expect(values.map(\.value) == ["Finish", "Finish"])
    }
}
