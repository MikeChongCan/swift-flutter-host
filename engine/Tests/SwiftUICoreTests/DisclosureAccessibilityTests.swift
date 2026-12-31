import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct DisclosureAccessibilityTests {
    private struct Catalog: View {
        let select: (Int) -> Void
        @State private var expanded = true
        @State private var changed = false
        @State private var hidden = false

        var body: some View {
            let names = changed ? ["Maple", "Pine"] : ["Oak", "Pine"]
            VStack {
                Button("Update") { changed.toggle() }
                Button("Visibility") { hidden.toggle() }
                List {
                    Section {
                        DisclosureGroup(isExpanded: $expanded) {
                            ForEach(names.indices, id: \.self) { index in
                                Button(names[index]) { select(index) }
                                    .disabled(index == 1 && !changed)
                                    .accessibilityLabel(names[index])
                                    .accessibilityIdentifier("tree-\(index)")
                                    .padding(.vertical, 1)
                                    .accessibilityIdentifier("revised-\(index)", isEnabled: changed)
                            }
                        } label: {
                            Label("Trees", systemImage: "leaf")
                        }
                        .accessibilityLabel(changed ? "Collection" : "Trees")
                        .accessibilityIdentifier("section")
                        .accessibilityHidden(hidden)
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    private func element(_ identifier: String, in host: TestHost) throws -> HeadlessView {
        let matches = host.allViews.filter { $0.accessibility?.identifier == identifier }
        try #require(matches.count == 1)
        return matches[0]
    }

    @Test func expandedActionsKeepTheirNamesAndIdentifiers() throws {
        var selections: [Int] = []
        let host = TestHost(Catalog(select: { selections.append($0) }), interfaceFamily: .phone)
        let header = try element("section", in: host)
        let first = try element("tree-0", in: host)
        let second = try element("tree-1", in: host)
        #expect(header.accessibility?.label == "Trees")
        #expect(first.accessibility?.label == "Oak" && second.accessibility?.label == "Pine")
        let selectFirst = try #require(first.node?.actions.primary)
        let selectDisabled = try #require(second.node?.actions.primary)
        selectFirst()
        selectDisabled()
        #expect(selections == [0])
        host.tap("Update")
        let updated = try element("revised-0", in: host)
        let enabled = try element("revised-1", in: host)
        #expect(updated.accessibility?.label == "Maple")
        #expect(try element("section", in: host).accessibility?.label == "Collection")
        let selectEnabled = try #require(enabled.node?.actions.primary)
        selectEnabled()
        #expect(selections == [0, 1])

        for label in ["Collapse", "Expand"] {
            let toggle = try #require(host.allViews.first { $0.accessibility?.label == label && $0.node?.actions.primary != nil })
            toggle.node?.actions.primary?()
            host.flush()
            host.finishAnimations()
            #expect(host.texts.contains("Maple") == (label == "Expand"))
        }
        #expect(try element("revised-0", in: host).accessibility?.label == "Maple")
        host.tap("Visibility")
        #expect(try element("revised-0", in: host).accessibility?.isHidden == true)
        host.tap("Visibility")
        #expect(try element("revised-0", in: host).accessibility?.isHidden == false)
    }

    @Test func nestedHeadersKeepTheirOwnAttachmentsAndRespectAHiddenAncestor() throws {
        let host = TestHost(List {
            Group {
                DisclosureGroup("Places", isExpanded: .constant(true)) {
                    DisclosureGroup("Cities", isExpanded: .constant(true)) {
                        Button("Rome") {}
                            .accessibilityLabel("Rome")
                            .accessibilityIdentifier("old")
                            .accessibilityIdentifier("city")
                    }
                    .accessibilityIdentifier("cities")
                }
                .accessibilityIdentifier("places")
            }
            .accessibilityHidden(true)
        }.listStyle(.insetGrouped), interfaceFamily: .phone)
        for id in ["places", "cities", "city"] {
            #expect(try element(id, in: host).accessibility?.isHidden == true)
        }
    }
}
