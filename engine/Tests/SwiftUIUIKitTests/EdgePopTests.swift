import Foundation
import SwiftUIHeadless
import SwiftUIUIKit
import Testing
import _SwiftUICore

private final class PopController: UIViewController, UIGestureRecognizerDelegate {
    var allow = false
    var depths: [Int] = []
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.interactivePopGestureRecognizer?.delegate = self
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        depths.append(navigationController?.viewControllers.count ?? 0)
        return allow
    }
}

private struct PopObserver: UIViewControllerRepresentable {
    let controller: PopController
    func makeUIViewController(context: Context) -> PopController { controller }
    func updateUIViewController(_ controller: PopController, context: Context) {}
}

extension Shared {
    @MainActor @Suite(.enabled(if: Shared.canShowViews)) struct EdgePopTests {
        @Test func edgeDragHonorsDelegate() {
            let controller = PopController()
            let host = TestHost(NavigationStack {
                NavigationLink("Push", value: 1)
                    .navigationDestination(for: Int.self) { _ in
                        Text("Detail").background(PopObserver(controller: controller))
                    }
            }, interfaceFamily: .phone)
            host.tap("Push")
            host.advance(by: 1)
            let root = controller.navigationController?.viewControllers.first
            host.graph.setEnvironment { $0.colorScheme = .dark }
            host.flush()
            #expect(root != nil && controller.navigationController?.viewControllers.first === root)
            var node = host.view(withText: "Detail")
            while let current = node, current.node?.actions.pointer == nil { node = current.superview }
            let pointer = node!.node!.actions.pointer!
            func swipe(_ x: CGFloat) {
                pointer(PointerEvent(phase: .began, location: CGPoint(x: x, y: 90), timestamp: 1))
                pointer(PointerEvent(phase: .moved, location: CGPoint(x: x + 80, y: 90), timestamp: 1.1))
                pointer(PointerEvent(phase: .ended, location: CGPoint(x: x + 120, y: 90), timestamp: 1.2))
                host.flush()
            }
            swipe(100)
            #expect(controller.depths.isEmpty)
            swipe(4)
            #expect(host.graph.canGoBack)
            controller.allow = true
            swipe(4)
            #expect(controller.depths == [2, 2])
            #expect(!host.graph.canGoBack)
        }
    }
}

extension Shared.EdgePopTests {
    @Test func systemBackPopsBeforeCallingAnOuterHandler() {
        var calls = 0
        let host = TestHost(NavigationStack {
            NavigationLink("Next", value: 1)
                .navigationDestination(for: Int.self) { _ in Text("Inside") }
        }._onSystemBack { calls += 1 }, interfaceFamily: .phone)
        host.tap("Next")
        #expect(host.graph.handleBack())
        host.flush()
        #expect(calls == 0)
        #expect(host.graph.handleBack())
        #expect(calls == 1)
    }
}
