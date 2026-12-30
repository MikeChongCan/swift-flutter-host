import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct MenuAccessibilityTests {
    @Test func aContextMenuDoesNotCombineIndependentRowActions() throws {
        let host = TestHost(List {
            HStack {
                Button("Finish") {}
                Text("Oak")
                Button("Pin") {}
            }
            .buttonStyle(.plain)
            .contextMenu { Button("Inspect") {} }
        }, size: CGSize(width: 320, height: 480), interfaceFamily: .phone)
        let menu = try #require(host.allViews.first { $0.node?.actions.secondaryClick != nil })
        let properties = try #require(menu.accessibility)
        #expect(properties.children == nil)
        #expect(properties.actions.contains { $0.kind == .standard(.showMenu) })
        #expect(menu.allDescendants.compactMap(\.text) == ["Finish", "Oak", "Pin"])
    }

    @Test func aContextMenuRespectsExplicitChildBehavior() throws {
        for behavior in [AccessibilityChildBehavior.combine, .contain, .ignore] {
            let host = TestHost(HStack { Text("East"); Text("West") }
                .contextMenu { Button("Inspect") {} }
                .accessibilityElement(children: behavior), interfaceFamily: .phone)
            let menu = try #require(host.allViews.first { $0.node?.actions.secondaryClick != nil })
            #expect(menu.accessibility?.children == behavior)
        }
    }

    @Test func namedMenuKeepsItsValueOnTheButtonWhenRebuilt() throws {
        struct Screen: View {
            @State var paper = "A4"
            var body: some View {
                Menu {
                    Button("Letter") { paper = "Letter" }
                } label: {
                    HStack {
                        Text("Paper")
                        Spacer()
                        Text(paper)
                    }
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                .id(paper)
                .accessibilityLabel("Paper")
                .accessibilityValue(paper)
            }
        }

        let host = TestHost(Screen(), size: CGSize(width: 320, height: 480), interfaceFamily: .phone)
        func check(_ value: String) throws {
            let named = host.allViews.filter { $0.accessibility?.label == "Paper" }
            try #require(named.count == 1)
            let control = named[0]
            guard case .button = control.content else {
                Issue.record("The menu name was consumed by a wrapper")
                return
            }
            #expect(control.accessibility?.value == value)
            #expect(control.node?.actions.primary != nil)
        }
        try check("A4")
        host.tap("Paper")
        try #require(host.texts.contains("Letter"))
        host.tap("Letter")
        host.finishAnimations()
        try check("Letter")
    }

    @Test func severalChildrenInOneBranchStillHaveAGroup() throws {
        let host = TestHost(Group {
            Text("Top")
            Text("Bottom")
        }.id(1).accessibilityElement(children: .combine).accessibilityLabel("Edges"), interfaceFamily: .phone)
        let group = try #require(host.allViews.first { $0.accessibility?.label == "Edges" })
        #expect(group.content == .effect(.group))
        #expect(group.accessibility?.children == .combine)
        #expect(group.allDescendants.compactMap(\.text) == ["Top", "Bottom"])
    }
}
