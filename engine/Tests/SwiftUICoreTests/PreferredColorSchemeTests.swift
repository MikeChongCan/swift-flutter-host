import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct PreferredColorSchemeTests {
    struct Read: View {
        var name: String
        @Environment(\.colorScheme) var scheme
        var body: some View { Text(name + (scheme == .dark ? " dark" : " light")) }
    }

    @Test func reductionStopsAtTheFirstExplicitChoice() {
        var value = PreferredColorSchemeKey.defaultValue
        #expect(value == nil)
        PreferredColorSchemeKey.reduce(value: &value) { nil }
        PreferredColorSchemeKey.reduce(value: &value) { .dark }
        var requested = false
        PreferredColorSchemeKey.reduce(value: &value) { requested = true; return .light }
        #expect(value == .dark && !requested)
    }

    @Test func theKeyAndModifierShareOneWindowPreference() {
        struct Screen: View {
            @State var first = true
            var body: some View {
                VStack {
                    Read(name: "First").preference(key: PreferredColorSchemeKey.self, value: first ? .dark : nil)
                    Read(name: "Second").preferredColorScheme(.light)
                    Button("Change") { first.toggle() }
                }
            }
        }
        let host = TestHost(Screen(), interfaceFamily: .phone)
        #expect(host.texts.contains("First dark") && host.texts.contains("Second dark"))
        #expect(host.graph.windowConfiguration.preferredColorScheme == .dark)
        host.tap("Change")
        #expect(host.texts.contains("First light") && host.texts.contains("Second light"))
        #expect(host.graph.windowConfiguration.preferredColorScheme == .light)
        #expect(!host.graph.needsUpdate)
    }

    @Test func enclosingPreferenceCanOverrideTheInnerModifierAndCanBeObserved() {
        var observed: [ColorScheme?] = []
        let host = TestHost(VStack {
            Read(name: "Inner").preferredColorScheme(.dark)
            Read(name: "Sibling")
        }
        .preferredColorScheme(.light)
        .onPreferenceChange(PreferredColorSchemeKey.self) { observed.append($0) }, interfaceFamily: .phone)
        #expect(host.texts.contains("Inner light") && host.texts.contains("Sibling light"))
        #expect(observed == [.light])
    }

    @Test func aSheetReadsTheKeyWithoutChangingTheWindow() {
        let host = TestHost(Read(name: "Root").preferredColorScheme(.dark)
            .sheet(isPresented: .constant(true)) {
                Read(name: "Sheet").preference(key: PreferredColorSchemeKey.self, value: .light)
            }, interfaceFamily: .phone)
        host.finishAnimations()
        #expect(host.texts.contains("Root dark") && host.texts.contains("Sheet light"))
        #expect(host.graph.windowConfiguration.preferredColorScheme == .dark)
    }

    @Test func aPushedPageRetainsTheFirstPreferenceInTheStack() {
        let host = TestHost(NavigationStack {
            NavigationLink("Go", value: 1)
                .preferredColorScheme(.dark)
                .navigationDestination(for: Int.self) { _ in
                    Read(name: "Destination").preferredColorScheme(.light)
                }
        }, interfaceFamily: .phone)
        host.tap("Go")
        host.finishAnimations()
        #expect(host.texts.contains("Destination dark"))
    }

    @Test func switchingTabsIgnoresTheRetainedPage() {
        struct Screen: View {
            @State var selection = 1
            var body: some View {
                TabView(selection: $selection) {
                    VStack {
                        Read(name: "First")
                        Button("Change") { selection = 2 }
                    }
                    .preferredColorScheme(.dark).tabItem { Text("One") }.tag(1)
                    Read(name: "Second").preferredColorScheme(.light).tabItem { Text("Two") }.tag(2)
                }
            }
        }
        let host = TestHost(Screen(), interfaceFamily: .phone)
        #expect(host.texts.contains("First dark"))
        host.tap("Change")
        host.finishAnimations()
        #expect(host.texts.contains("Second light"))
        #expect(host.graph.windowConfiguration.preferredColorScheme == .light)
    }
}
