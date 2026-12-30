import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct EnvironmentalModifierTests {
    struct Caption: ViewModifier {
        let name: String
        func body(content: Content) -> some View {
            content.accessibilityHint(name).padding(.horizontal, 4)
        }
    }

    struct Context: EnvironmentalModifier {
        var prefix: String
        func resolve(in environment: EnvironmentValues) -> Caption {
            Caption(name: prefix + (environment.layoutDirection == .rightToLeft ? " right" : " left"))
        }
    }

    @Test func updatesInPlaceWhenTheEnvironmentChanges() throws {
        struct Counter: View {
            @State var count = 0
            var body: some View {
                Button("Count \(count)") { count += 1 }
            }
        }
        let host = TestHost(Counter().modifier(Context(prefix: "Start")))
        #expect(host.allViews.contains { $0.accessibility?.hint == "Start left" })
        host.tap("Count 0")
        host.graph.setEnvironment { $0.layoutDirection = .rightToLeft }
        host.flush()
        #expect(host.texts == ["Count 1"])
        #expect(host.allViews.contains { $0.accessibility?.hint == "Start right" })
        #expect(!host.graph.needsUpdate)
    }

    @Test func aGroupResolvesAtTheModifierSiteAndTracksItsArguments() throws {
        struct Screen: View {
            @State var extra = false
            var body: some View {
                VStack {
                    Group {
                        Text("Oak")
                        Text("Elm")
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .modifier(Context(prefix: extra ? "End" : "Start"))
                    .environment(\.layoutDirection, .rightToLeft)
                    Button("Change") { extra.toggle() }
                }
            }
        }
        let host = TestHost(Screen())
        func hints() -> [String] { host.allViews.compactMap { $0.accessibility?.hint } }
        #expect(hints() == ["Start right", "Start right"])
        host.tap("Change")
        #expect(hints() == ["End right", "End right"])
        let oak = try #require(host.view(withText: "Oak"))
        let elm = try #require(host.view(withText: "Elm"))
        #expect(elm.absoluteFrame.minY > oak.absoluteFrame.minY)
    }
}
