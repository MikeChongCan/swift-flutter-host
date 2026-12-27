import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneListButtonTests {
    private func buttons(in host: TestHost) -> [HeadlessView] {
        host.allViews.filter { if case .button = $0.content { return true }; return false }
    }

    private func cell(containing button: HeadlessView) throws -> HeadlessView {
        var view = button.superview
        while let parent = view {
            if case .effect(.clip) = parent.content { return parent }
            view = parent.superview
        }
        return try #require(view, "Missing clipped row")
    }

    private func spokenWords(in view: HeadlessView) -> [String] {
        if view.accessibility?.isHidden == true { return [] }
        if let label = view.accessibility?.label { return [label] }
        if let text = view.text { return [text] }
        return view.children.flatMap { spokenWords(in: $0) }
    }

    @Test(arguments: [false, true])
    func automaticButtonOwnsTheCell(inForm: Bool) throws {
        var calls = 0
        let button = Button("Run") { calls += 1 }
            .accessibilityLabel("Run task")
            .listRowInsets(.leading, 28)
        let host = inForm ? TestHost(Form { button }, interfaceFamily: .phone)
                          : TestHost(List { button }.listStyle(.insetGrouped), interfaceFamily: .phone)
        let target = try #require(buttons(in: host).first)
        let row = try cell(containing: target)
        let label = try #require(host.view(withText: "Run"))
        #expect(target.absoluteFrame == row.absoluteFrame)
        #expect(label.absoluteFrame.minX >= row.absoluteFrame.minX + 28)

        let blank = CGPoint(x: row.absoluteFrame.maxX - 3, y: row.absoluteFrame.midY)
        #expect(!label.absoluteFrame.contains(blank))
        let hit = try #require(buttons(in: host).first { $0.absoluteFrame.contains(blank) })
        #expect(hit === target)
        let press = try #require(hit.node?.actions.pressed)
        let activate = try #require(hit.node?.actions.primary)
        press(true)
        host.flush()
        let highlight = try #require(target.allDescendants.first { if case .color = $0.content { return true }; return false })
        #expect(highlight.absoluteFrame == row.absoluteFrame)
        #expect(calls == 0)
        press(false)
        host.flush()
        #expect(!target.allDescendants.contains { if case .color = $0.content { return true }; return false })
        activate()
        #expect(calls == 1)

        #expect(buttons(in: host).count == 1)
        #expect(_Inspection.decide(target.content, accessibility: target.accessibility, hasPrimaryAction: true) {
            spokenWords(in: target).joined(separator: ", ")
        } == .element(role: "button", label: "Run task", value: "", leaf: true))
    }

    @Test func oneButtonInAStackOwnsTheCellAndIncludesItsCaption() throws {
        var calls: [String] = []
        let host = TestHost(List {
            VStack(alignment: .leading) {
                Text("Details")
                Button("Nested") { calls.append("Nested") }
            }
            HStack {
                Button("Single") { calls.append("Single") }
                Spacer()
            }
        }, interfaceFamily: .phone)
        let targets = buttons(in: host)
        #expect(targets.count == 2)
        for (name, words) in [("Nested", ["Details", "Nested"]), ("Single", ["Single"])] {
            let target = try #require(targets.first { spokenWords(in: $0) == words })
            let row = try cell(containing: target)
            #expect(target.absoluteFrame == row.absoluteFrame)
            let label = try #require(host.view(withText: name))
            let blank = CGPoint(x: row.absoluteFrame.maxX - 3, y: row.absoluteFrame.midY)
            #expect(!label.absoluteFrame.contains(blank))
            #expect(target.absoluteFrame.contains(blank))
            let press = try #require(target.node?.actions.pressed)
            press(true)
            host.flush()
            let highlight = try #require(target.children.first)
            guard case .color = highlight.content else {
                Issue.record("Missing highlight behind the row contents")
                continue
            }
            #expect(highlight.absoluteFrame == row.absoluteFrame)
            press(false)
            host.flush()
            let activate = try #require(target.node?.actions.primary)
            activate()
            #expect(calls.last == name)
            #expect(_Inspection.decide(target.content, accessibility: target.accessibility, hasPrimaryAction: true) {
                spokenWords(in: target).joined(separator: ", ")
            } == .element(role: "button", label: words.joined(separator: ", "), value: "", leaf: true))
        }
        #expect(calls == ["Nested", "Single"])
    }

    @Test func explicitStylesAndCompoundRowsKeepIndividualTargets() throws {
        var calls: [String] = []
        let host = TestHost(List {
            Button("Plain") { calls.append("Plain") }.buttonStyle(.plain)
            Button("Borderless") { calls.append("Borderless") }.buttonStyle(.borderless)
            Button("Bordered") { calls.append("Bordered") }.buttonStyle(.bordered)
            HStack {
                Button("First") { calls.append("First") }
                Button("Second") { calls.append("Second") }
            }
            HStack {
                Button("Automatic") { calls.append("Automatic") }
                Button("Explicit") { calls.append("Explicit") }.buttonStyle(.borderless)
            }
        }, interfaceFamily: .phone)
        let targets = buttons(in: host)
        #expect(targets.count == 7)
        for target in targets {
            let row = try cell(containing: target)
            let blank = CGPoint(x: row.absoluteFrame.maxX - 3, y: row.absoluteFrame.midY)
            #expect(!target.absoluteFrame.contains(blank))
            guard case .button(let resolved) = target.content else { continue }
            #expect(!resolved.isListRow)
        }
        host.tap("Second")
        #expect(calls == ["Second"])
        host.tap("Automatic")
        #expect(calls == ["Second", "Automatic"])
    }

    @Test func ordinaryCellLeavesTextAndToggleAccessible() throws {
        let host = TestHost(List {
            Text("Read only")
            Toggle("Feature", isOn: .constant(false))
        }, interfaceFamily: .phone)
        #expect(buttons(in: host).isEmpty)
        for label in ["Read only", "Feature"] {
            let text = try #require(host.view(withText: label))
            let row = try cell(containing: text)
            let groups = row.allDescendants.filter { $0.content == .empty && $0.absoluteFrame == row.absoluteFrame }
            try #require(!groups.isEmpty)
            for group in groups {
                #expect(_Inspection.decide(group.content, accessibility: group.accessibility,
                                           hasPrimaryAction: group.node?.actions.primary != nil) { label } == .pass)
            }
        }
    }

    @Observable fileprivate final class MixedControls {
        var showsToggle = true
        var enabled = false
        var calls = 0
    }

    private struct MixedControlRow: View {
        let controls: MixedControls

        var body: some View {
            HStack {
                Button("Run") { controls.calls += 1 }
                if controls.showsToggle {
                    Toggle("Feature", isOn: Binding(get: { controls.enabled }, set: { controls.enabled = $0 }))
                }
            }
        }
    }

    @Test func aSiblingToggleKeepsItsOwnTarget() throws {
        let controls = MixedControls()
        let host = TestHost(List { MixedControlRow(controls: controls) }, interfaceFamily: .phone)
        let target = try #require(buttons(in: host).first)
        let row = try cell(containing: target)
        #expect(target.absoluteFrame.width < row.absoluteFrame.width)
        host.tap("Feature")
        #expect(controls.enabled)
        #expect(controls.calls == 0)
        host.tap("Run")
        #expect(controls.calls == 1)

        controls.showsToggle = false
        host.flush()
        let promoted = try #require(buttons(in: host).first)
        #expect(promoted.absoluteFrame == row.absoluteFrame)
    }

    @Test func disabledAutomaticButtonKeepsTheCellAndIgnoresPresses() throws {
        var calls = 0
        let host = TestHost(List { Button("Run") { calls += 1 }.disabled(true) }, interfaceFamily: .phone)
        let target = try #require(buttons(in: host).first)
        let row = try cell(containing: target)
        #expect(target.absoluteFrame == row.absoluteFrame)
        #expect(!_Inspection.takesInput(target.content))
        host.tap("Run")
        #expect(calls == 0)
        let press = try #require(target.node?.actions.pressed)
        press(true)
        host.flush()
        #expect(!target.allDescendants.contains { if case .color = $0.content { return true }; return false })
    }

    @Test func changingStyleClearsAFormerRowPress() throws {
        let host = TestHost(List { Button("Run") {} }, interfaceFamily: .phone)
        let target = try #require(buttons(in: host).first)
        let row = try cell(containing: target)
        let press = try #require(target.node?.actions.pressed)
        press(true)
        host.flush()

        // Once the style changes the wire stops sending press events for this button.
        host.graph.setEnvironment { $0.buttonStyle = .plain }
        host.flush()
        let explicit = try #require(buttons(in: host).first)
        #expect(explicit.absoluteFrame.width < row.absoluteFrame.width)
        host.graph.setEnvironment { $0.buttonStyle = .automatic }
        host.flush()
        #expect(target.absoluteFrame == row.absoluteFrame)
        #expect(!target.allDescendants.contains { if case .color = $0.content { return true }; return false })
    }
}
