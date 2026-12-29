import CHost
import Foundation
import Testing
@testable import FlutterBackend
@testable import _SwiftUICore

@MainActor
private struct BarForm: View {
    @FocusState var typing: Bool
    var body: some View {
        VStack {
            TextField("Amount", text: .constant(""))
                #if !canImport(ObjectiveC)
                .keyboardType(.decimalPad)
                #endif
                .focused($typing)
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("OK") { typing = false }
                    }
                }
            TextField("Plain", text: .constant(""))
            Spacer()
        }
    }
}

extension SessionTests {
    private func windowFrame(_ host: Session, _ id: Int32) throws -> CGRect {
        let leaf = try #require(host.backend.node(id))
        var rect = leaf.frame
        var current = leaf.parent
        while let node = current {
            if node.kind == .platform { rect = rect.offsetBy(dx: node.frame.minX, dy: node.frame.minY) }
            current = node.parent
        }
        return rect
    }

    @Test func keyboardBarFollowsTheFieldAndTheKeyboardInset() throws {
        let host = session(BarForm())
        defer { host.tearDown() }
        var metrics = sf_view_metrics()
        metrics.font_scale = 1
        metrics.container.bottom = 16
        host.setMetrics(metrics)
        let first = frame(host, 100)
        #expect(first.reports.isEmpty)
        #expect(!first.texts.values.contains("OK"))
        let field = try #require(first.fields.first)
        let plain = try #require(first.fields.last)
        host.handle(.focusGained, node: field, a: 0)
        let bar = frame(host, 101)
        let button = try #require(bar.spoken.first { $0.value.label == "OK" }?.key)
        #expect(bar.buttons.contains(button))
        #expect(try windowFrame(host, button).maxY == 584)
        #expect(host.graph.rootFrame.maxY == 536)
        metrics.keyboard.bottom = 180
        host.setMetrics(metrics)
        _ = frame(host, 102)
        let rect = try windowFrame(host, button)
        #expect(rect.maxY == 420 && rect.height == 48 && rect.maxX == 284)
        #expect(host.graph.rootFrame.maxY == 372)
        metrics.is_rtl = 1
        host.setMetrics(metrics)
        _ = frame(host, 102.5)
        #expect(try windowFrame(host, button).minX == 16)
        if case .textField(let value) = host.backend.node(field)?.content {
            #expect(value.wantsFocus)
        } else { Issue.record("Lost the field") }
        host.handle(.primary, node: button, a: 0)
        _ = frame(host, 103)
        if case .textField(let value) = host.backend.node(field)?.content {
            #expect(!value.wantsFocus)
        } else { Issue.record("Lost the field") }
        host.handle(.focusLost, node: field, a: 0)
        _ = frame(host, 104)
        #expect(host.backend.node(button) == nil)
        #expect(host.graph.rootFrame.maxY == 420)
        host.handle(.focusGained, node: field, a: 0)
        #expect(frame(host, 105).texts.values.contains("OK"))
        host.handle(.focusGained, node: plain, a: 0)
        host.handle(.focusLost, node: field, a: 0)
        _ = frame(host, 106)
        #expect(host.graph.rootFrame.maxY == 420)
    }

    @Test func keyboardBarStaysAboveSheetAndIgnoringPage() throws {
        for sheet in [false, true] {
            let host = session(Group {
                if sheet { Text("Base").sheet(isPresented: .constant(true)) { NavigationStack { BarForm() } } }
                else { BarForm().ignoresSafeArea(.keyboard) }
            })
            defer { host.tearDown() }
            func capture(_ time: Double) -> [UInt8] {
                host.frame(time: time, size: CGSize(width: 300, height: 600), pixelRatio: 2)
                return host.takeBatch() ?? []
            }
            let initial = capture(100)
            let field = try #require(Batch(initial).fields.first)
            host.handle(.focusGained, node: field, a: 0)
            var metrics = sf_view_metrics()
            metrics.font_scale = 1
            metrics.keyboard.bottom = 180
            host.setMetrics(metrics)
            let bytes = initial + capture(101) + capture(102)
            let shown = Batch(bytes)
            if let directory = ProcessInfo.processInfo.environment["BAR_TRACE"] {
                let name = sheet ? "bar-sheet.bin" : "bar-page.bin"
                try Data(bytes).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
            }
            #expect(shown.reports.isEmpty)
            let button = try #require(shown.spoken.first { $0.value.label == "OK" }?.key)
            #expect(try windowFrame(host, button).maxY == 420)
        }
    }

    @Test func keyboardBarReportsOnlyUnconsumedPlacements() {
        let host = session(BarForm().toolbar { ToolbarItem(placement: .bottomBar) { Button("Other") {} } })
        defer { host.tearDown() }
        #expect(frame(host, 100).reports == ["toolbar(.bottomBar)"])
    }

    @Test func menuOrderUsesTheOpeningDirection() throws {
        for order in [MenuOrder.automatic, .priority, .fixed] {
            for above in [false, true] {
                let host = session(VStack {
                    if above { Spacer() }
                    Menu("Actions") {
                        Button("First") {}
                        Button("Second") {}
                        Button("Third") {}
                    }.menuOrder(order)
                    if !above { Spacer() }
                })
                defer { host.tearDown() }
                let first = frame(host, 100)
                #expect(first.reports.isEmpty)
                host.handle(.primary, node: try #require(first.buttons.first), a: 0)
                let opened = frame(host, 101)
                #expect(opened.reports.isEmpty)
                func y(_ name: String) throws -> CGFloat {
                    try windowFrame(host, #require(opened.texts.first { $0.value == name }?.key)).minY
                }
                let rows = try ["First", "Second", "Third"].map(y)
                #expect(rows == (above && order != .fixed ? rows.sorted(by: >) : rows.sorted()))
            }
        }
    }
}
