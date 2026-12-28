import SwiftUIHeadless
import SwiftUIUIKit
import Testing
import _SwiftUICore

private final class MenuButton: UIButton {
    var events: [String] = []

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                         animator: (any UIContextMenuInteractionAnimating)?) {
        events.append("open")
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
                                         animator: (any UIContextMenuInteractionAnimating)?) {
        events.append("end")
        animator?.addCompletion { self.events.append("closed") }
    }
}

private struct OptionsView: UIViewRepresentable {
    let button: MenuButton
    let choice: String

    func makeUIView(context: Context) -> MenuButton {
        var config = UIButton.Configuration.plain()
        config.title = "Options"
        button.configuration = config
        button.showsMenuAsPrimaryAction = true
        return button
    }

    func updateUIView(_ view: MenuButton, context: Context) {
        view.isEnabled = context.environment.isEnabled
        view.menu = UIMenu(children: [UIMenu(title: "Group", options: .displayInline, children: [
            UIAction(title: choice) { [weak view, choice] _ in view?.events.append(choice) }
        ])])
    }
}

extension Shared {
    @MainActor @Suite(.enabled(if: Shared.canShowViews)) struct ButtonTests {
        @Test func primaryMenuKeepsItsItemsUntilDismissal() {
            let button = MenuButton()
            let host = TestHost(OptionsView(button: button, choice: "First"), interfaceFamily: .phone)
            host.tap("Options")
            host.graph.setRootView(OptionsView(button: button, choice: "Second"))
            host.flush()
            host.tap("First")
            #expect(button.events == ["open", "First", "end", "closed"])
            host.tap("Options")
            #expect(host.view(withText: "Second") != nil)
            #expect(host.graph.handleBack())
            host.flush()
            #expect(button.events == ["open", "First", "end", "closed", "open", "end", "closed"])
        }
    }
}
