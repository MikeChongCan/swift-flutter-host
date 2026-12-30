import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneAlertInputTests {
    private func button(_ title: String, in host: TestHost) throws -> HeadlessView {
        let label = try #require(host.view(withText: title))
        return try #require(sequence(first: label, next: { $0.superview }).first { $0.node?.actions.primary != nil })
    }

    @Test func alertKeepsTheEditableRowAboveTwoTapTargets() throws {
        struct Prompt: View {
            var save: (String) -> Void
            @State private var shown = false
            @State private var name = ""
            var body: some View {
                Button("Open") { shown = true }
                    .alert("Rename", isPresented: $shown) {
                        TextField("Name", text: $name).accessibilityIdentifier("entry")
                        Button("Cancel", role: .cancel) {}
                        Button("Save") { save(name) }.accessibilityIdentifier("commit")
                    }
            }
        }
        var saved = ""
        let host = TestHost(Prompt(save: { saved = $0 }), size: CGSize(width: 375, height: 830), interfaceFamily: .phone)
        host.tap("Open")
        host.finishAnimations()
        let field = try #require(host.allViews.first { $0.accessibility?.identifier == "entry" })
        guard case .textField(let input) = field.content else { Issue.record("Missing editor"); return }
        #expect(input.style == .roundedBorder)
        let save = try button("Save", in: host)
        let cancel = try button("Cancel", in: host)
        #expect(save.accessibility?.identifier == "commit")
        let frame = field.absoluteFrame
        #expect(frame.width == 240 && frame.height >= 34)
        #expect(cancel.absoluteFrame.midY == save.absoluteFrame.midY)
        #expect(cancel.absoluteFrame.maxX <= save.absoluteFrame.minX)
        for target in [cancel.absoluteFrame, save.absoluteFrame] {
            #expect(frame.maxY < target.minY)
            #expect(target.width >= 44 && target.height >= 44)
        }
        host.type("Blue", intoFieldAt: 0)
        host.tap("Save")
        host.finishAnimations()
        #expect(saved == "Blue")
        #expect(!host.texts.contains("Rename"))
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test func presentingDataKeepsEachFieldOnItsOwnRow() throws {
        let prompt = Color.clear.alert(Text("Connect"), isPresented: .constant(true), presenting: "Address") { title in
            TextField(title, text: .constant(""))
            SecureField("Code", text: .constant(""))
            Button("Continue") {}
        }
        let host = TestHost(prompt, interfaceFamily: .phone)
        host.finishAnimations()
        let fields = host.allViews.filter { if case .textField = $0.content { return true }; return false }
        try #require(fields.count == 2)
        #expect(fields[0].absoluteFrame.maxY < fields[1].absoluteFrame.minY)
        #expect(fields[0].absoluteFrame.width == fields[1].absoluteFrame.width)
        guard case .textField(let input) = fields[1].content else { return }
        #expect(input.isSecure)
        let action = try button("Continue", in: host)
        #expect(fields[1].absoluteFrame.maxY < action.absoluteFrame.minY)
    }

    @Test func ordinaryAlertsKeepTheirRowAndConfirmationsTheirColumn() throws {
        let alert = Color.clear.alert("Choose", isPresented: .constant(true)) {
            Button("One") {}
            Button("Two") {}
        }
        let dialog = Color.clear.confirmationDialog("Choose", isPresented: .constant(true)) {
            Button("One") {}
            Button("Two") {}
        }
        for (content, vertical) in [(AnyView(alert), false), (AnyView(dialog), true)] {
            let host = TestHost(content, interfaceFamily: .phone)
            host.finishAnimations()
            let first = try button("One", in: host).absoluteFrame
            let second = try button("Two", in: host).absoluteFrame
            if vertical {
                #expect(first.maxY <= second.minY)
            } else {
                #expect(first.midY == second.midY)
            }
        }
    }
}
