import Foundation
import SwiftUIHeadless
@testable import SwiftUIUIKit
import Testing
import UniformTypeIdentifiers
@testable import _SwiftUICore

/// What an app's view heard, in order.
@MainActor private final class Log { var lines: [String] = [] }

private final class Probe: UIView {
    let log: Log
    init(_ log: Log) { self.log = log; super.init(frame: .zero) }
    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }
    override func didMoveToWindow() { super.didMoveToWindow(); log.lines.append(window == nil ? "left the window" : "in a window") }
    override func layoutSubviews() { super.layoutSubviews(); log.lines.append("size \(Int(bounds.width))x\(Int(bounds.height))") }
}

private struct ProbeView: UIViewRepresentable {
    let log: Log
    var isColoured = false
    final class Coordinator { let made = "coordinator" }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> Probe { log.lines.append("make, \(context.coordinator.made)"); return Probe(log) }
    func updateUIView(_ view: Probe, context: Context) {
        log.lines.append("update")
        view.backgroundColor = isColoured ? .systemRed : .clear
    }
    static func dismantleUIView(_ view: Probe, coordinator: Coordinator) { MainActor.assumeIsolated { view.log.lines.append("dismantle") } }
}

private struct FolderPicker: UIViewControllerRepresentable {
    let log: Log
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.directoryURL = URL(fileURLWithPath: "/start")
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(log) }
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let log: Log
        init(_ log: Log) { self.log = log }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { log.lines.append("picked \(urls.map(\.path))") }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { log.lines.append("cancelled") }
    }
}

private struct Camera: UIViewControllerRepresentable {
    let log: Log
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(log) }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let log: Log
        init(_ log: Log) { self.log = log }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { log.lines.append("cancelled") }
    }
}

extension Shared {
    @MainActor @Suite(.enabled(if: Shared.canShowViews)) struct ViewTests {
        private func host(_ view: some View, width: CGFloat = 300) -> TestHost {
            TestHost(size: CGSize(width: width, height: 200)) { ViewGraph(rootView: view, backend: $0, proposedSize: ProposedViewSize(width: width, height: 200)) }
        }

        /// What was sent to the main queue before this has run.
        private func mainQueue() async { await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } } }

        private struct Switch: View {
            let log: Log
            var isShown = true, isColoured = false
            var body: some View { if isShown { ProbeView(log: log, isColoured: isColoured) } }
        }

        @Test func aViewLivesInItsWindow() throws {
            let log = Log(), host = host(Switch(log: log))
            host.graph.update()
            #expect(log.lines == ["make, coordinator", "update", "in a window", "size 300x200"])
            log.lines = []
            host.graph.setProposedSize(ProposedViewSize(width: 250, height: 100))
            host.graph.update()
            #expect(log.lines == ["size 250x100"])
            log.lines = []
            host.graph.setRootView(Switch(log: log, isShown: false))
            host.graph.update()
            #expect(log.lines == ["left the window", "dismantle"])
        }

        @Test func aVisibleViewDoesNotReportUnsupported() {
            let log = Log()
            var kept: TestHost?
            #expect(Shared.notes { kept = host(Switch(log: log)); kept?.graph.update() } == [])
            #expect(Shared.notes { kept?.graph.setRootView(Switch(log: log, isColoured: true)); kept?.graph.update() } == [])
        }

        @Test func theWindowKnowsItsSizeSceneAndPlace() throws {
            let first = host(Text("a")), second = host(Text("b"), width: 500)
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            #expect(scenes.count == 2)
            #expect(Set(scenes.map(\.session.persistentIdentifier)).count == 2)
            let keys = scenes.flatMap(\.windows).filter(\.isKeyWindow)
            #expect(keys.count == 2)
            let firstKey = UIWindow.of(first.graph)
            let key = UIWindow.of(second.graph)
            #expect(firstKey.windowScene?.keyWindow === firstKey)
            #expect(key.bounds.size == CGSize(width: 500, height: 200) && key.windowScene?.keyWindow === key)
            #expect(key.windowScene?.activationState == .foregroundActive)
            #expect(key.traitCollection.userInterfaceStyle == .light)
            second.graph.setEnvironment { ($0.colorScheme, $0.scenePhase) = (.dark, .background) }
            #expect(key.traitCollection.userInterfaceStyle == .dark && key.windowScene?.activationState == .background)
        }

        @Test func aWindowWithANativeViewGoesAway() {
            weak var window: UIWindow?
            weak var graph: ViewGraph?
            func show() {
                let host = host(Switch(log: Log()))
                host.graph.setRootView(Switch(log: Log(), isColoured: true))
                host.graph.update()
                (window, graph) = (UIWindow.of(host.graph), host.graph)
                #expect(window?.subviews.count == 1)
            }
            show()
            #expect(window == nil && graph == nil)
        }

        @Test func aPickerAsksTheSystemAndAnswersOnce() async {
            let log = Log()
            let host = TestHost { backend in
                (backend as? HeadlessBackend)?.pickedFiles = [URL(fileURLWithPath: "/books")]
                return ViewGraph(rootView: FolderPicker(log: log), backend: backend)
            }
            host.graph.update()
            await mainQueue()
            #expect(log.lines == ["picked [\"/books\"]"])
            #expect(host.backend.fileDialogs.map(\.canChooseDirectories) == [true])
            #expect(host.backend.fileDialogs.first?.options.defaultDirectory?.path == "/start")
        }

        @Test func aPickerWithoutAnAnswerIsCancelled() async {
            let log = Log(), host = host(FolderPicker(log: log))
            host.graph.update()
            await mainQueue()
            #expect(log.lines == ["cancelled"])
        }

        private struct Sheet: View {
            let log: Log
            @State private var isShown = true
            var body: some View {
                Text(isShown ? "open" : "closed").sheet(isPresented: $isShown) { FolderPicker(log: log) }
            }
        }

        @Test func aPickerClosesItsSheet() async {
            let log = Log(), host = host(Sheet(log: log))
            // The picker presents its dialog once the sheet's content commits.
            host.graph.update()
            await mainQueue()
            #expect(log.lines == ["cancelled"] && host.backend.fileDialogs.count == 1)
            host.finishAnimations()
            #expect(host.texts == ["closed"])
        }

        @Test func aHostedViewAndALateColourAreRendered() {
            struct Hosted: UIViewRepresentable {
                func makeUIView(context: Context) -> UIView { UIHostingController(rootView: Text("Hosted")).view }
                func updateUIView(_ view: UIView, context: Context) {}
            }
            var kept: TestHost?
            #expect(Shared.notes { kept = host(Hosted()); kept?.graph.update() } == [])
            #expect(kept?.texts == ["Hosted"])
            let log = Log()
            kept = host(ProbeView(log: log))
            kept?.graph.update()
            let probe = kept.flatMap { UIWindow.of($0.graph).subviews.first }
            let label = UILabel(frame: CGRect(x: 5, y: 5, width: 100, height: 40))
            #expect(Shared.notes { probe?.addSubview(label) } == [])
            #expect(Shared.notes { label.backgroundColor = .systemRed; label.text = "Late label" } == [])
            kept?.flush()
            #expect(kept?.texts == ["Late label"])
        }

        @Test func thereIsNoCamera() async {
            let log = Log()
            var isThere = true
            #expect(Shared.notes { isThere = UIImagePickerController.isSourceTypeAvailable(.camera) } == ["UIImagePickerController"])
            let host = host(Camera(log: log))
            host.graph.update()
            await mainQueue()
            #expect(!isThere && log.lines == ["cancelled"])
        }

        @Test func nothingIsPresentedAndThatIsReported() {
            let host = host(Text("a")), window = UIWindow.of(host.graph)
            let share = UIActivityViewController(activityItems: ["hello"], applicationActivities: nil)
            share.excludedActivityTypes = [.mail]
            var failed = false
            share.completionWithItemsHandler = { _, done, _, error in failed = !done && error != nil }
            let notes = Shared.notes { window.rootViewController?.present(share, animated: true) }
            #expect(failed && notes.contains("UIActivityViewController excludedActivityTypes") && notes.contains("share"))
            #expect(window.rootViewController?.presentedViewController == nil)
            let controller = UIHostingController(rootView: Text("b"))
            #expect(Shared.notes { UIViewController().present(controller, animated: true) }
                == ["UIViewController.present: no attached SwiftUI window"])
            #expect(Shared.notes { _ = UITextField.textDidBeginEditingNotification } == [])
        }

        @Test func editingReportsTheCurrentResponderInItsOwnWindow() throws {
            let log = Log()
            let host = host(VStack {
                TextField("Title", text: .constant(""))
                TextEditor(text: .constant(""))
            })
            host.graph.update()
            let window = UIWindow.of(host.graph)
            let names: [Notification.Name] = [
                UITextField.textDidBeginEditingNotification, UITextField.textDidEndEditingNotification,
                UITextView.textDidBeginEditingNotification, UITextView.textDidEndEditingNotification,
            ]
            let tokens = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { info in
                    guard let input = info.object as? UIView else { return }
                    MainActor.assumeIsolated {
                        guard input.window === window else { return }
                        let kind = input is UITextView ? "editor" : "field"
                        log.lines.append(kind + (input.isFirstResponder ? " begin" : " end"))
                    }
                }
            }
            defer { for token in tokens { NotificationCenter.default.removeObserver(token) } }
            let inputs = host.allViews.compactMap { view -> RenderNode? in
                if case .textField = view.content { return view.node }
                return nil
            }
            try #require(inputs.count == 2)
            host.graph.setFocusedNode(inputs[0])
            host.graph.setFocusedNode(inputs[0])
            #expect(window.subviews.filter { $0.isFirstResponder }.count == 1)
            host.graph.setFocusedNode(inputs[1])
            host.graph.tearDown()
            #expect(window.subviews.isEmpty)
            #expect(log.lines == ["field begin", "field end", "editor begin", "editor end"])
        }

        @Test func subviewsMove() {
            let log = Log(), host = host(Text("a")), parent = UIView(), child = Probe(log)
            parent.addSubview(child)
            #expect(log.lines == [])
            UIWindow.of(host.graph).addSubview(parent)
            #expect(log.lines == ["in a window"] && child.window === UIWindow.of(host.graph))
            child.removeFromSuperview()
            #expect(log.lines == ["in a window", "left the window"] && parent.subviews.isEmpty)
        }
    }
}
