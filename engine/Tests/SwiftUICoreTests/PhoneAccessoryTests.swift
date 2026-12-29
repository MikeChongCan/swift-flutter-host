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
}
