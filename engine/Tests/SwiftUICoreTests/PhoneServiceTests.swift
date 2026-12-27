import Foundation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct PhoneServiceTests {
    private struct Scheme: View {
        @Environment(\.colorScheme) var scheme
        let name: String
        var body: some View { Text(name + (scheme == .dark ? " dark" : " light")) }
    }

    private struct Screen: View {
        @State private var wantsDark = true
        @State private var presented = false
        var body: some View {
            VStack {
                Scheme(name: "first").preferredColorScheme(wantsDark ? .dark : nil)
                Scheme(name: "second")
                Button("toggle") { wantsDark.toggle() }
                Button("show") { presented = true }
            }
            .sheet(isPresented: $presented) {
                VStack {
                    Scheme(name: "sheet")
                    Scheme(name: "inner").preferredColorScheme(.light)
                }
            }
        }
    }

    @Test func preferenceReachesSiblingsAndStopsAtThePresentationBoundary() {
        let host = TestHost(Screen(), interfaceFamily: .phone)
        #expect(host.view(withText: "first dark") != nil)
        #expect(host.view(withText: "second dark") != nil)
        host.tap("show")
        host.flush()
        #expect(host.view(withText: "sheet light") != nil)
        #expect(host.view(withText: "second dark") != nil)
        #expect(host.graph.windowConfiguration.preferredColorScheme == .dark)
        #expect(host.graph.dismissTopPresentation())
        host.flush()
        host.tap("toggle")
        host.flush()
        #expect(host.view(withText: "second light") != nil)
        #expect(host.graph.windowConfiguration.preferredColorScheme == nil)
        #expect(!host.graph.needsUpdate)
    }

    @Test func desktopKeepsTheLocalOverride() {
        let host = TestHost(Screen())
        #expect(host.view(withText: "first dark") != nil)
        #expect(host.view(withText: "second light") != nil)
    }

    @Test func aSubmitLabelIsInheritedAndCanBeOverridden() {
        let host = TestHost(VStack {
            TextField("one", text: .constant(""))
            TextField("two", text: .constant("")).submitLabel(.next)
        }.submitLabel(.search), interfaceFamily: .phone)
        let labels = host.allViews.compactMap { view -> SubmitLabel? in
            if case .textField(let field) = view.content { return field.submitLabel }
            return nil
        }
        #expect(labels == [.search, .next])
    }
}
