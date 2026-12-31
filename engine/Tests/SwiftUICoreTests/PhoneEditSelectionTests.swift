import Foundation
import Observation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor
struct PhoneEditSelectionTests {
    @Observable final class Model {
        var selected: Set<Int> = []
        var mode = EditMode.inactive
        var presses = 0
    }

    private struct Page: View {
        @Bindable var model: Model
        var body: some View {
            List(selection: $model.selected) {
                Text("First").tag(1)
                Text("Second").tag(2)
                Text("Blocked").tag(3).selectionDisabled()
                Text("No tag")
                Text("Other type").tag("5")
                Button("Action") { model.presses += 1 }.tag(4)
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, $model.mode)
        }
    }

    @Test func togglesOnlyTaggedRowsInEditModeAndClearsOnTransitions() throws {
        let model = Model()
        let host = TestHost(Page(model: model), size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        func x(_ label: String) throws -> CGFloat { try #require(host.view(withText: label)).absoluteFrame.minX }
        #expect(try x("First") == 36)
        host.tap("First")
        host.tap("Second")
        #expect(model.selected == [2])
        model.mode = .active
        host.flush()
        host.finishAnimations()
        #expect(model.selected.isEmpty)
        #expect(try x("First") == 76)
        #expect(try x("Blocked") == 36)
        #expect(try x("No tag") == 36)
        #expect(try x("Other type") == 36)
        host.tap("First")
        host.tap("Second")
        #expect(model.selected == [1, 2])
        host.tap("First")
        #expect(model.selected == [2])
        try tapButtonCell(host)
        #expect(model.presses == 0 && model.selected == [2, 4])
        model.mode = .inactive
        host.flush()
        host.finishAnimations()
        #expect(model.selected.isEmpty)
        #expect(try x("First") == 36)
        try tapButtonCell(host)
        #expect(model.presses == 1)
    }

    // A single automatic button is promoted to the boundary of the cell.
    // Send the action to the rendered button, including in the blank area.
    private func tapButtonCell(_ host: TestHost) throws {
        let button = try #require(host.allViews.first {
            if case .button(let state) = $0.content { return state.isListRow }
            return false
        })
        #expect(button.absoluteFrame.width == 370)
        let activate = try #require(button.node?.actions.primary)
        activate()
        host.flush()
    }

    @Test func singleSelectionKeepsItsNormalIndentWhileEditing() throws {
        let model = Model()
        var selected: Int?
        let choice = Binding(get: { selected }, set: { selected = $0 })
        let mode = Binding(get: { model.mode }, set: { model.mode = $0 })
        let host = TestHost(List(selection: choice) {
            Text("One").tag(1)
            Text("Two").tag(2)
        }.listStyle(.insetGrouped).environment(\.editMode, mode),
                            size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        host.tap("One")
        #expect(selected == 1)
        model.mode = .active
        host.flush()
        #expect(selected == nil)
        #expect(try #require(host.view(withText: "One")).absoluteFrame.minX == 36)
        host.tap("Two")
        #expect(selected == 2)
    }

    @Test func plainDisclosureUsesTheRowAndLeavesALabelButtonIndependent() throws {
        var adds = 0
        let host = TestHost(List {
            DisclosureGroup {
                Text("Inside")
            } label: {
                HStack {
                    Text("Branch")
                    Button("Add") { adds += 1 }.buttonStyle(.borderless)
                }
            }
            Text("Other")
        }.listStyle(.insetGrouped), size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        let branch = try #require(host.view(withText: "Branch"))
        let toggle = try #require(host.allViews.first { $0.accessibility?.label == "Expand" })
        #expect(branch.absoluteFrame.minX == 36)
        #expect(toggle.absoluteFrame.width >= 44 && toggle.absoluteFrame.height >= 44)
        #expect(abs(toggle.absoluteFrame.midX - 360) < 1)
        host.tap("Add")
        #expect(adds == 1 && !host.texts.contains("Inside"))
        // A coordinate tap on the row should also work when it has no selection.
        let point = CGPoint(x: 216, y: branch.absoluteFrame.midY)
        let row = try #require(host.allViews.first {
            if case .effect(.tapTarget) = $0.content { return $0.absoluteFrame.contains(point) }
            return false
        })
        #expect(row.absoluteFrame.width == 370)
        let activate = try #require(row.node?.actions.primary)
        activate()
        host.flush()
        host.finishAnimations()
        #expect(try #require(host.view(withText: "Inside")).absoluteFrame.minX == 56)
        host.tap("Branch")
        host.finishAnimations()
        #expect(!host.texts.contains("Inside") && adds == 1)
    }
}
