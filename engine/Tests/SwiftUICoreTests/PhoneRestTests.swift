import Foundation
import Observation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor @Observable
private final class RestModel {
    var presented = false
    var loading = true
    var expanded = false
}

@MainActor
struct PhoneRestTests {
    @Test func removingRepeatingContentStopsItsFrames() {
        struct Screen: View {
            let model: RestModel
            var body: some View {
                if model.loading {
                    Color.blue.frame(width: model.expanded ? 100 : 50, height: 20)
                        .animation(.linear(duration: 1).repeatForever(), value: model.expanded)
                }
            }
        }
        let model = RestModel()
        let host = TestHost(Screen(model: model), interfaceFamily: .phone)
        model.expanded = true
        host.flush()
        host.advance(by: 0.1)
        #expect(host.graph.hasActiveAnimations)
        model.loading = false
        host.flush()
        host.advance(by: 2)
        #expect(!host.graph.hasActiveAnimations)
        #expect(!host.graph.needsUpdate)
    }

    @Test func settingsStopsRequestingUpdates() throws {
        struct Settings: View {
            let model: RestModel
            var body: some View {
                NavigationStack {
                    Form {
                        Section("Reminders") {
                            if model.loading { ProgressView() }
                            else { Text("Allowed") }
                        }
                    }
                    .navigationTitle("Settings")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { model.presented = false }
                        }
                    }
                }
            }
        }
        struct Screen: View {
            @Bindable var model: RestModel
            var body: some View {
                NavigationStack {
                    List { Text("Home") }
                        .navigationTitle("Lists")
                        .toolbar { Button("Open") { model.presented = true } }
                        .sheet(isPresented: $model.presented) { Settings(model: model) }
                }
            }
        }
        let model = RestModel()
        let host = TestHost(Screen(model: model), interfaceFamily: .phone)
        host.tap("Open")
        host.advance(by: 0.1)
        #expect(host.graph.hasActiveAnimations)
        model.loading = false
        host.flush()
        try #require(host.texts.contains("Allowed"))
        checkRest(host)
        try #require(host.texts.contains("Done"))
        host.tap("Done")
        #expect(!model.presented)
        checkRest(host)
    }

    private func checkRest(_ host: TestHost) {
        host.finishAnimations(limit: 1)
        if host.needsFlush { host.flush() }
        #expect(!host.graph.hasActiveAnimations)
        #expect(!host.graph.needsUpdate)
        #expect(!host.needsFlush)
        host.advance(by: 1)
        #expect(!host.needsFlush)
    }
}
