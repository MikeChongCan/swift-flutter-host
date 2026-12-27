import Foundation
import Observation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor @Observable
private final class NestedEditorState {
    var editor = false
    var selection = 0
    var date = Date(timeIntervalSince1970: 1_706_659_200)
    var confirmed = false
    var saved = false
    var chosen = false
}

private struct NestedEditor: View {
    @Bindable var state: NestedEditorState
    @State private var alert = false
    @State private var child = false
    @State private var popover = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("List", selection: $state.selection) {
                        Text("First").tag(0)
                        Text("Second").tag(1)
                    }
                    .pickerStyle(.menu)
                    DatePicker("Due", selection: $state.date, displayedComponents: .date).datePickerStyle(.compact)
                    Button("Confirm") { alert = true }
                        .alert("Proceed?", isPresented: $alert) { Button("Yes") { state.confirmed = true } }
                    Button("More") { child = true }
                        .sheet(isPresented: $child) {
                            Button("Save") { state.saved = true; child = false }
                        }
                    Button("Options") { popover = true }
                        .popover(isPresented: $popover) {
                            Menu("Choose") { Button("Select") { state.chosen = true } }
                        }
                }
            }
            .navigationTitle("Editor")
            .toolbar { Button("Done") { state.editor = false } }
        }
    }
}

extension PhoneRestTests {
    @Test func presentationsInsideNavigationFormSheet() throws {
        struct Screen: View {
            @Bindable var state: NestedEditorState
            var body: some View {
                NavigationStack {
                    List { Button("Edit") { state.editor = true } }
                        .sheet(isPresented: $state.editor) { NestedEditor(state: state) }
                }
            }
        }
        let state = NestedEditorState()
        let host = TestHost(Screen(state: state)
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.calendar, Calendar(identifier: .gregorian))
            .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!),
            size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        func tap(_ text: String, depth: Int) throws {
            if let action = host.allViews.first(where: { $0.accessibility?.label == text && $0.node?.actions.primary != nil })?.node?.actions.primary {
                action()
                host.flush()
            } else {
                let labels = host.texts
                try #require(labels.contains(text), "Missing \(text)")
                host.tap(text)
            }
            host.finishAnimations(limit: 1)
            #expect(host.graph.presentations.entries.value.count == depth)
        }
        try tap("Edit", depth: 1)
        try tap("First", depth: 2)
        try tap("Second", depth: 1)
        #expect(state.selection == 1)
        try tap("Due, Date", depth: 2)
        try tap("Next month", depth: 2)
        try tap("Thursday, February 1, 2024", depth: 1)
        #expect(state.date == Date(timeIntervalSince1970: 1_706_745_600))
        try tap("Confirm", depth: 2)
        try tap("Yes", depth: 1)
        #expect(state.confirmed)
        try tap("More", depth: 2)
        try tap("Save", depth: 1)
        #expect(state.saved)
        try tap("Options", depth: 2)
        try tap("Choose", depth: 3)
        try tap("Select", depth: 2)
        #expect(state.chosen)
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations(limit: 1)
        #expect(state.editor)
        try tap("Done", depth: 0)
        #expect(!host.graph.canGoBack)
    }
}
