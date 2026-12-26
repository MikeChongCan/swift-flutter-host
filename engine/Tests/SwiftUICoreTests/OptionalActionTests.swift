import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

/// `isOn ? { ... } : nil`: Apple's SwiftUI takes it for every closure that can be nil. The file also compiles against that one.
@MainActor @Suite struct OptionalActionTests {
    private struct Screen: View {
        let isOn: Bool
        let log: (String) -> Void
        @State private var isOpen = false
        private var rows: ForEach<Range<Int>, Int, Text> { ForEach(0..<2, id: \.self) { Text("row \($0)") } }

        var body: some View {
            List {
                rows.onMove(perform: isOn ? { from, to in log("move \(from.count) \(to)") } : nil)
                rows.onDelete(perform: isOn ? { rows in log("delete \(rows.count)") } : nil)
                rows.onDelete { _ in }.onMove(perform: isOn ? { _, _ in log("move") } : nil)
                rows.onMove { _, _ in }.onDelete(perform: isOn ? { _ in log("delete") } : nil)
            }
            Text("a").onAppear(perform: isOn ? { log("appear") } : nil)
                .onDisappear(perform: isOn ? { log("disappear") } : nil)
                .onExitCommand(perform: isOn ? { log("exit") } : nil)
                .onMoveCommand(perform: isOn ? { _ in log("arrow") } : nil)
                .onDeleteCommand(perform: isOn ? { log("delete key") } : nil)
                .onLongPressGesture(perform: {}, onPressingChanged: isOn ? { _ in log("press") } : nil)
            Stepper("b", onIncrement: isOn ? { log("up") } : nil, onDecrement: isOn ? { log("down") } : nil)
        }

        private var alert: Alert {
            Alert(title: Text("c"), primaryButton: .default(Text("d"), action: isOn ? { log("ok") } : nil), secondaryButton: .cancel(isOn ? { log("cancel") } : nil))
        }
    }

    @Test func theyRunWhenThereIsOne() {
        for isOn in [true, false] {
            var log: [String] = []
            let host = TestHost(Screen(isOn: isOn) { log.append($0) })
            host.flush()
            #expect(log == (isOn ? ["appear"] : []))
        }
    }
}
