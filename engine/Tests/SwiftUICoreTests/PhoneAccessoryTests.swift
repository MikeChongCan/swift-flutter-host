import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneAccessoryTests {
    @Test func changingFocusAndRemovingTheFieldReleaseTheBar() throws {
        struct Editor: View {
            @State var shown = true
            var body: some View {
                VStack {
                    TextField("A", text: .constant(""))
                        .toolbar { ToolbarItem(placement: .keyboard) { Button("First") {} } }
                    if shown {
                        TextField("B", text: .constant(""))
                            .toolbar { ToolbarItem(placement: .keyboard) { Button("Remove") { shown = false } } }
                    }
                }
            }
        }
        let host = TestHost(Editor(), interfaceFamily: .phone)
        let fields = host.allViews.compactMap { view -> (@MainActor (Bool) -> Void)? in
            guard case .textField = view.content else { return nil }
            return view.node?.actions.focusChanged
        }
        try #require(fields.count == 2)
        fields[0](true)
        host.flush()
        #expect(host.texts.contains("First"))
        fields[1](true)
        fields[0](false)
        host.flush()
        #expect(!host.texts.contains("First") && host.texts.contains("Remove"))
        host.tap("Remove")
        #expect(!host.texts.contains("Remove"))
        #expect(host.graph.safeAreas.value.keyboard.bottom == 0)
        #expect(!host.graph.needsUpdate)
    }

    @Test func upwardMenuInSheetKeepsActionsWithTheirLabels() throws {
        struct Page: View {
            @State var selected = "None"
            var body: some View {
                VStack {
                    Text(selected)
                    Spacer()
                    Menu("Choose") {
                        Button("A") { selected = "Picked A" }
                        Button("B") { selected = "Picked B" }
                    }
                }.menuOrder(.priority)
            }
        }
        let host = TestHost(Text("Page").sheet(isPresented: .constant(true)) { Page() },
                            size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        host.finishAnimations()
        host.tap("Choose")
        host.finishAnimations()
        let a = try #require(host.view(withText: "A"))
        let b = try #require(host.view(withText: "B"))
        #expect(b.absoluteFrame.midY < a.absoluteFrame.midY)
        host.tap("B")
        #expect(host.texts.contains("Picked B"))
        #expect(!host.graph.needsUpdate)
    }
}
