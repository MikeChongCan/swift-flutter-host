import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

private enum ReaderHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

@MainActor
private final class BarEvents {
    var geometry: [CGFloat] = []
    var preferences: [CGFloat] = []
    var changes: [CGFloat] = []
    var appearances: [CGFloat] = []
    var presses = 0
}

@MainActor
struct PhoneBarSettlementTests {
    @Test func titleUsesTheSpaceLeftByItsOwnBar() {
        let host = TestHost(NavigationStack {
            GeometryReader { proxy in
                List { Text("Row") }
                    .navigationTitle("Height \(Int(proxy.size.height))")
                    .toolbar { Button("Edit") {} }
            }
        }, interfaceFamily: .phone)
        #expect(host.views(withText: "Height 494").count == 1)
        #expect(host.views(withText: "Edit").count == 1)
        host.resize(to: CGSize(width: 400, height: 700))
        #expect(host.views(withText: "Height 594").count == 1)
        #expect(!host.graph.needsUpdate)
    }

    @Test func initialAndPushedDestinationsMeasureTheirOwnBar() {
        struct Screen: View {
            @State var path = [1]
            var body: some View {
                NavigationStack(path: $path) {
                    Text("Root")
                        .navigationDestination(for: Int.self) { page in
                            GeometryReader { proxy in
                                Button("Next") { path.append(page + 1) }
                                    .navigationTitle("Page \(page) / \(Int(proxy.size.height))")
                                    .navigationBarTitleDisplayMode(.inline)
                            }
                        }
                }
            }
        }
        let host = TestHost(Screen(), interfaceFamily: .phone)
        #expect(host.texts.contains("Page 1 / 546"))
        guard host.texts.contains("Next") else { Issue.record("Initial destination missing"); return }
        host.tap("Next")
        #expect(host.texts.contains("Page 2 / 546"))
        host.finishAnimations()
        #expect(!host.graph.needsUpdate)
    }

    @Test func sheetCallbacksSeeOnlyTheSettledReader() {
        struct Screen: View {
            let events: BarEvents
            @State var open = false
            var body: some View {
                NavigationStack {
                    Button("Open") { open = true }
                        .navigationTitle("Home")
                        .sheet(isPresented: $open) {
                            NavigationStack {
                                GeometryReader { proxy in
                                    let height = proxy.size.height
                                    ScrollView {
                                        Text("Row")
                                            .anchorPreference(key: ReaderHeight.self, value: .bounds) { _ in height }
                                    }
                                    .navigationTitle("Sheet \(Int(height))")
                                    .toolbar { Button("Save") {} }
                                    .onChange(of: height, initial: true) { _, new in events.changes.append(new) }
                                    .onAppear { events.appearances.append(height) }
                                }
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { events.geometry.append($0) }
                                .onPreferenceChange(ReaderHeight.self) { events.preferences.append($0) }
                            }
                        }
                }
            }
        }
        let events = BarEvents()
        let host = TestHost(Screen(events: events), interfaceFamily: .phone)
        host.resetTrace()
        host.tap("Open")
        // The sheet reserves 16 points above a 44-point bar and a 62-point large title.
        #expect(host.views(withText: "Sheet 478").count == 1)
        #expect(host.views(withText: "Save").count == 1)
        #expect(host.bodyEvaluations(of: "_PhoneNavigationBar") < 8)
        #expect(events.geometry == [478])
        #expect(events.preferences == [478])
        #expect(events.changes == [478])
        #expect(events.appearances == [478])
        host.finishAnimations()
        #expect(host.view(withText: "Row")?.absoluteFrame.minY == 122)
        #expect(events.geometry == [478])
        #expect(!host.graph.needsUpdate)
    }

    @Test func toolbarUpdatesItsLabelAndEnabledStateThenRests() throws {
        struct Screen: View {
            let events: BarEvents
            @State var ready = false
            var body: some View {
                NavigationStack {
                    GeometryReader { _ in
                        Button("Prepare") { ready = true }
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button(ready ? "Save" : "Wait") { events.presses += 1 }
                                        .disabled(!ready)
                                }
                            }
                    }
                }
            }
        }
        let events = BarEvents()
        let host = TestHost(Screen(events: events), interfaceFamily: .phone)
        try #require(host.texts.contains("Wait"))
        host.tap("Wait")
        #expect(events.presses == 0)
        let before = host.graph.updateSequence
        host.resetTrace()
        host.tap("Prepare")
        #expect(host.graph.updateSequence - before <= 2)
        #expect(host.bodyEvaluations(of: "_PhoneNavigationBar") <= 2)
        #expect(!host.texts.contains("Wait"))
        try #require(host.views(withText: "Save").count == 1)
        #expect(!host.graph.needsUpdate)
        #expect(!host.needsFlush)
        host.tap("Save")
        #expect(events.presses == 1)
        #expect(!host.graph.needsUpdate)
    }

    @Test func alternatingBarHeightStopsAtThePassLimit() {
        let host = TestHost(NavigationStack {
            GeometryReader { proxy in
                // Large leaves 494 points and inline leaves 546. Neither can settle.
                Text("Body")
                    .navigationTitle("Unstable")
                    .navigationBarTitleDisplayMode(proxy.size.height > 520 ? .large : .inline)
            }
        }, interfaceFamily: .phone)
        let evaluations = host.bodyEvaluations(of: "_PhoneNavigationBar")
        #expect((8...9).contains(evaluations))
        #expect(host.texts.contains("Unstable"))
        #expect(host.view(withText: "Body")?.absoluteFrame.minY == 106)
        #expect(!host.graph.needsUpdate)
        #expect(!host.needsFlush)
    }
}

extension PhoneBarSettlementTests {
    @Test func popoverContentCanReadItsSheetGeometryDuringResize() {
        struct Screen: View {
            @State var sheet = false
            @State var popover = false
            var body: some View {
                Button("Open") { sheet = true }
                    .sheet(isPresented: $sheet) {
                        GeometryReader { proxy in
                            Button("Options") { popover = true }
                                .popover(isPresented: $popover) {
                                    Text("Height \(Int(proxy.size.height))")
                                }
                        }
                    }
            }
        }
        let host = TestHost(Screen(), interfaceFamily: .phone)
        host.tap("Open")
        host.finishAnimations()
        host.tap("Options")
        host.finishAnimations()
        #expect(host.texts.contains("Height 600"))
        host.resize(to: CGSize(width: 400, height: 700))
        host.finishAnimations()
        #expect(host.texts.contains("Height 700"))
        #expect(!host.graph.needsUpdate)
    }

    @Test func provisionalRowsDoNotAppearOrSendChanges() {
        let events = BarEvents()
        let host = TestHost(NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    LazyVStack {
                        if proxy.size.height > 520 {
                            Text("Temporary")
                                .onAppear { events.appearances.append(0) }
                                .onChange(of: 0, initial: true) { _, value in events.changes.append(CGFloat(value)) }
                        } else {
                            Text("Final").onAppear { events.appearances.append(1) }
                        }
                    }
                }
                .navigationTitle("Rows")
            }
        }, interfaceFamily: .phone)
        #expect(host.texts.contains("Final"))
        #expect(events.appearances == [1])
        #expect(events.changes.isEmpty)
    }
}

extension PhoneBarSettlementTests {
    @Test func unsupportedObservationWaitsForLayoutWiring() {
        struct Probe: View {
            var body: Never { primitiveBody(Self.self) }
            static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
                // Like a bar's preferences, this value depends on geometry installed
                // only after the subtree has been constructed.
                let geometry = inputs.makeChildGeometry()
                let source = Attribute<_UnsupportedModifier>(inputs.subgraph) {
                    _UnsupportedModifier(name: geometry.value.size == .zero ? "probe" : nil)
                }
                let output = _UnsupportedModifier._makeView(modifier: _GraphValue(source), inputs: inputs) { child in
                    EmptyView._makeView(view: _GraphValue(child.constant(EmptyView())), inputs: child)
                }
                geometry.setRule { .zero }
                return output
            }
        }
        let host = TestHost(Probe(), interfaceFamily: .phone)
        #expect(host.backend.unsupported == ["probe"])
    }
}
