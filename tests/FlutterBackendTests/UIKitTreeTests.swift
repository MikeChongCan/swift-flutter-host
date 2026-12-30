import Foundation
import SwiftUIUIKit
import Testing
@testable import FlutterBackend
import _SwiftUICore

@MainActor
private struct UIKitWireView: UIViewRepresentable {
    let root: UIView
    func makeUIView(context: Context) -> UIView { root }
    func updateUIView(_ uiView: UIView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        CGSize(width: 240, height: 180)
    }
}

@MainActor
private struct UIKitWireController: UIViewControllerRepresentable {
    let controller: UIViewController
    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

@MainActor
private struct UIKitWireCounter: View {
    @State private var count = 0
    var body: some View {
        Button("Hosted \(count)") { count += 1 }
    }
}

extension SessionTests {
    @Test func uiKitContentEmitsFlutterNodesAndDispatchesControlActions() throws {
        let root = UIView()
        root.backgroundColor = .systemGreen
        root.layer.cornerRadius = 12
        root.layer.borderWidth = 2
        root.layer.borderColor = UIColor.black.cgColor

        let label = UILabel(frame: CGRect(x: 10, y: 8, width: 160, height: 32))
        label.text = "Graph label"
        root.addSubview(label)

        let image = UIImageView(image: UIImage(systemName: "heart.fill"))
        image.frame = CGRect(x: 184, y: 8, width: 35, height: 35)
        root.addSubview(image)

        let field = UITextField(frame: CGRect(x: 10, y: 50, width: 150, height: 40))
        field.text = "Initial"
        field.placeholder = "Input"
        root.addSubview(field)

        let button = UIButton(type: .system)
        button.frame = CGRect(x: 10, y: 112, width: 150, height: 44)
        button.setTitle("Change", for: .normal)
        button.addAction(UIAction { [weak label] _ in label?.text = "Changed" }, for: .touchUpInside)
        root.addSubview(button)

        let host = session(UIKitWireView(root: root))
        defer { host.tearDown() }
        let first = frame(host, 100)
        #expect(first.reports.isEmpty)
        #expect(first.texts.values.contains("Graph label") && first.texts.values.contains("Change"))
        #expect(first.fields.contains { first.texts[$0] == "Initial" })
        #expect(!first.symbols.isEmpty)
        #expect(first.shapes.contains { $0.lineWidth == 2 } || first.drawingTags.contains(2))
        let node = try #require(first.spoken.first { $0.value.label == "Change" }?.key)
        #expect(first.buttons.contains(node))
        host.handle(.primary, node: node, a: 0)
        #expect(frame(host, 101).texts.values.contains("Changed"))
    }

    @Test func uiHostingControllerHasStatefulFlutterContent() throws {
        let controller = UIHostingController(rootView: UIKitWireCounter())
        let host = session(UIKitWireController(controller: controller))
        let first = frame(host, 100)
        #expect(first.reports.isEmpty)
        // An ordinary SwiftUI button carries its default label as a text
        // child. The Flutter control combines that child into its semantics.
        #expect(first.texts.values.contains("Hosted 0"))
        #expect(first.buttons.count == 1)
        let node = try #require(first.buttons.first)
        host.handle(.primary, node: node, a: 0)
        #expect(frame(host, 101).texts.values.contains("Hosted 1"))
        host.tearDown()
        #expect(controller.view.window == nil)
    }
}
