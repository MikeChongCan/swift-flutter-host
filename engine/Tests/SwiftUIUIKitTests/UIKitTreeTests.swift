import CoreGraphics
import Foundation
import SwiftUIHeadless
@testable import SwiftUIUIKit
import Testing
import _SwiftUICore

@MainActor
private struct ExistingView: UIViewRepresentable {
    let view: UIView
    var fittedSize: CGSize?
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ uiView: UIView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? { fittedSize }
}

@MainActor
private struct ExistingController: UIViewControllerRepresentable {
    let controller: UIViewController
    var unload: () -> Void = {}
    func makeCoordinator() -> () -> Void { unload }
    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: UIViewController, coordinator: () -> Void) { coordinator() }
}

@MainActor
private final class LifecycleController: UIViewController {
    var events: [String] = []
    override func loadView() {
        events.append("load")
        view = UIView()
    }
    override func viewDidLoad() { events.append("loaded") }
    override func viewWillAppear(_ animated: Bool) { events.append("will appear") }
    override func viewDidAppear(_ animated: Bool) { events.append("appeared") }
    override func viewWillDisappear(_ animated: Bool) { events.append("will disappear") }
    override func viewDidDisappear(_ animated: Bool) { events.append("disappeared") }
}

@MainActor
private final class TextEvents: UITextFieldDelegate, UITextViewDelegate {
    var received: [String] = []
    func textFieldDidBeginEditing(_ textField: UITextField) { received.append("begin field") }
    func textFieldDidEndEditing(_ textField: UITextField) { received.append("end field") }
    func textViewDidChange(_ textView: UITextView) { received.append(textView.text ?? "") }
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        received.append("\(range.location),\(range.length): \(string)")
        return string != "!"
    }
}

@MainActor
private struct HostingCounter: View {
    let prefix: String
    @Environment(\.colorScheme) private var scheme
    @State private var count = 0
    var body: some View {
        Button("\(prefix) \(scheme == .dark ? "dark" : "light") \(count)") { count += 1 }
    }
}

extension Shared {
    @MainActor @Suite(.enabled(if: Shared.canShowViews)) struct UIKitTreeTests {
        @Test func laysOutFrameAndAnchorChildrenAndReactsToLateChanges() throws {
            let surface = UIView()
            surface.backgroundColor = .white
            surface.layer.cornerRadius = 9
            surface.layer.borderColor = UIColor.red.cgColor
            surface.layer.borderWidth = 2
            let label = UILabel()
            label.text = "Constrained"
            label.translatesAutoresizingMaskIntoConstraints = false
            surface.addSubview(label)
            let width = label.widthAnchor.constraint(equalTo: surface.widthAnchor, multiplier: 0.5)
            let leading = label.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 12)
            NSLayoutConstraint.activate([leading, width,
                 label.topAnchor.constraint(equalTo: surface.topAnchor, constant: 18),
                 label.heightAnchor.constraint(equalToConstant: 26)])
            let framed = UILabel(frame: CGRect(x: 17, y: 64, width: 120, height: 35))
            framed.text = "Framed"
            surface.addSubview(framed)

            let host = TestHost(ExistingView(view: surface, fittedSize: CGSize(width: 240, height: 120)))
            #expect(surface.bounds.size == CGSize(width: 240, height: 120))
            #expect(label.frame == CGRect(x: 12, y: 18, width: 120, height: 26))
            #expect(Set(host.texts) == ["Constrained", "Framed"])
            #expect(host.view(withText: "Framed")!.absoluteFrame.minX - surface.frame.minX == 17)

            leading.constant = 20
            label.text = "Updated"
            host.flush()
            #expect(label.frame.minX == 20)
            #expect(Set(host.texts) == ["Updated", "Framed"])
            #expect(try #require(host.view(withText: "Updated")).absoluteFrame.minX - surface.frame.minX == 20)
            #expect(host.backend.unsupported.isEmpty)
        }

        @Test func anchorsUseIntrinsicSizesAndResolveOptionalBounds() {
            let parent = UIView(frame: CGRect(x: 0, y: 0, width: 180, height: 100))
            parent.layoutMargins = UIEdgeInsets(top: 12, left: 14, bottom: 16, right: 18)
            let child = UIView()
            child.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(child)
            let preferred = child.widthAnchor.constraint(equalToConstant: 140)
            preferred.priority = .defaultHigh
            NSLayoutConstraint.activate([
                child.leadingAnchor.constraint(equalTo: parent.layoutMarginsGuide.leadingAnchor),
                child.centerYAnchor.constraint(equalTo: parent.centerYAnchor),
                child.widthAnchor.constraint(lessThanOrEqualToConstant: 100), preferred,
                child.heightAnchor.constraint(equalTo: child.widthAnchor, multiplier: 0.5)
            ])
            parent.layoutIfNeeded()
            #expect(child.frame == CGRect(x: 14, y: 25, width: 100, height: 50))
            #expect(parent.layoutMarginsGuide.layoutFrame == CGRect(x: 14, y: 12, width: 148, height: 72))
            child.removeFromSuperview()
            #expect(parent.constraints.isEmpty)
        }

        @Test func aMinimumCanBecomeSlackAfterAnotherBound() {
            let parent = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
            let child = UIView()
            child.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(child)
            NSLayoutConstraint.activate([
                child.widthAnchor.constraint(greaterThanOrEqualToConstant: 100),
                child.heightAnchor.constraint(greaterThanOrEqualToConstant: 100),
                child.widthAnchor.constraint(equalTo: child.heightAnchor, multiplier: 2)
            ])
            #expect(Shared.notes { parent.layoutIfNeeded() }.isEmpty)
            #expect(child.frame.size == CGSize(width: 200, height: 100))
        }

        @Test func scrollStackAndButtonShareTheGraph() throws {
            let scroll = UIScrollView()
            scroll.contentSize = CGSize(width: 200, height: 300)
            let stack = UIStackView(frame: CGRect(x: 0, y: 0, width: 200, height: 60))
            stack.distribution = .fillEqually
            stack.spacing = 8
            var activated = 0
            let button = UIButton(type: .system)
            button.setTitle("Count", for: .normal)
            button.addAction(UIAction { action in
                #expect(action.sender === button)
                activated += 1
            }, for: .touchUpInside)
            let label = UILabel()
            label.text = "Second"
            stack.addArrangedSubview(button)
            stack.addArrangedSubview(label)
            scroll.addSubview(stack)

            let host = TestHost(ExistingView(view: scroll, fittedSize: CGSize(width: 200, height: 100)), interfaceFamily: .phone)
            #expect(button.frame.width == 96 && label.frame.minX == 104)
            host.tap("Count")
            #expect(activated == 1)
            host.scroll(to: CGPoint(x: 0, y: 70))
            #expect(scroll.contentOffset.y == 70)
            scroll.setContentOffset(CGPoint(x: 0, y: 110), animated: false)
            host.flush()
            let scroller = try #require(host.allViews.first { if case .scrollView = $0.content { true } else { false } })
            #expect(scroller.contentOffset.y == 110)
        }

        @Test func fieldAndEditorUseTheGraphForEditingAndFocus() throws {
            let root = UIView()
            let field = UITextField(frame: CGRect(x: 0, y: 0, width: 160, height: 40))
            let editor = UITextView(frame: CGRect(x: 0, y: 48, width: 160, height: 80))
            let events = TextEvents()
            field.placeholder = "A field"
            field.delegate = events
            editor.delegate = events
            root.addSubview(field)
            root.addSubview(editor)
            let host = TestHost(ExistingView(view: root), interfaceFamily: .phone)
            let fields = host.allViews.filter { if case .textField = $0.content { true } else { false } }
            #expect(fields.count == 2)

            #expect(field.becomeFirstResponder())
            host.flush()
            #expect(field.isFirstResponder)
            host.type("🦋")
            host.type("🦋a")
            host.type("🦋a!")
            #expect(field.text == "🦋a")
            #expect(editor.becomeFirstResponder())
            host.flush()
            #expect(editor.isFirstResponder && !field.isFirstResponder)
            host.type("One\nTwo", intoFieldAt: 1)
            #expect(editor.text == "One\nTwo")
            #expect(events.received == ["begin field", "0,0: 🦋", "2,0: a", "3,0: !", "end field", "One\nTwo"])
            host.graph.tearDown()
            #expect(!editor.isFirstResponder)
        }

        @Test func representedFieldsDoNotAnnounceAnExtraWindowInput() throws {
            let field = UITextField(frame: CGRect(x: 0, y: 0, width: 160, height: 40))
            let host = TestHost(ExistingView(view: field), interfaceFamily: .phone)
            let node = try #require(host.allViews.first { if case .textField = $0.content { true } else { false } }?.node)
            let window = try #require(field.window)
            let events = TextEvents()
            let names = [UITextField.textDidBeginEditingNotification, UITextField.textDidEndEditingNotification]
            let observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { notification in
                    guard let input = notification.object as? UITextField else { return }
                    MainActor.assumeIsolated {
                        guard input.window === window else { return }
                        #expect(input === field)
                        events.received.append(input.isFirstResponder ? "begin" : "end")
                    }
                }
            }
            defer { for token in observers { NotificationCenter.default.removeObserver(token) } }
            #expect(field.becomeFirstResponder())
            host.graph.setFocusedNode(node)
            host.flush()
            #expect(field.isFirstResponder)
            host.graph.setFocusedNode(nil)
            #expect(field.resignFirstResponder())
            host.graph.tearDown()
            #expect(events.received == ["begin", "end"])
        }

        @Test func recognizersGetEventsAndAStableCoordinator() throws {
            @MainActor final class Probe {
                var makes = 0
                var updates = 0
                var locations: [CGPoint] = []
            }
            struct Tap: UIGestureRecognizerRepresentable {
                let probe: Probe
                let enabled: Bool
                func makeCoordinator(converter: CoordinateSpaceConverter) -> Int { probe.makes += 1; return 12 }
                func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer { UITapGestureRecognizer() }
                func updateUIGestureRecognizer(_ recognizer: UITapGestureRecognizer, context: Context) {
                    #expect(context.coordinator == 12)
                    probe.updates += 1
                    recognizer.isEnabled = enabled
                }
                func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) {
                    #expect(recognizer.state == .recognized)
                    probe.locations.append(context.converter.localLocation)
                }
            }
            struct Surface: View {
                let probe: Probe
                var enabled = true
                var body: some View {
                    Text("Tap").frame(width: 100, height: 50).contentShape(Rectangle())
                        .gesture(Tap(probe: probe, enabled: enabled))
                }
            }
            let probe = Probe(), host = TestHost(Surface(probe: probe))
            host.tap("Tap")
            let location = try #require(probe.locations.first)
            #expect(location == CGPoint(x: 50, y: 25))
            host.graph.setRootView(Surface(probe: probe, enabled: false))
            host.flush()
            #expect(probe.makes == 1 && probe.updates >= 2)
        }

        @Test func hostingStateSurvivesRootUpdatesEnvironmentAndPresentation() {
            let controller = UIHostingController(rootView: HostingCounter(prefix: "Hosted"))
            let fixture = ExistingController(controller: controller)
            let host = TestHost(fixture, interfaceFamily: .phone)
            #expect(host.texts == ["Hosted light 0"])
            host.tap("Hosted light 0")
            #expect(host.texts == ["Hosted light 1"])
            controller.rootView = HostingCounter(prefix: "Renamed")
            host.graph.setEnvironment { $0.colorScheme = .dark }
            host.flush()
            #expect(host.texts == ["Renamed dark 1"])
            let size = controller.sizeThatFits(in: CGSize(width: 350, height: 240))
            #expect(size.width > 0 && size.height > 0)

            let modal = UIHostingController(rootView: HostingCounter(prefix: "Modal"))
            var presented = false, dismissed = false
            controller.present(modal, animated: false) { presented = true }
            host.flush()
            #expect(!host.graph.hasActiveAnimations)
            host.finishAnimations()
            #expect(presented && controller.presentedViewController === modal)
            host.tap("Modal dark 0")
            #expect(host.texts.contains("Modal dark 1"))
            modal.dismiss(animated: false) { dismissed = true }
            host.flush()
            #expect(!host.graph.hasActiveAnimations)
            host.finishAnimations()
            #expect(dismissed && controller.presentedViewController == nil)
            #expect(host.texts == ["Renamed dark 1"])
        }

        @Test func aUIKitViewInsideHostedSwiftUIJoinsTheHostingViewOnce() throws {
            let label = UILabel()
            label.text = "Nested label"
            let controller = UIHostingController(rootView: ExistingView(view: label))
            let host = TestHost(ExistingController(controller: controller))
            #expect(host.texts == ["Nested label"])
            #expect(label.superview === controller.view)
            #expect(label.window === controller.view.window)
            label.text = "Updated label"
            host.flush()
            #expect(host.texts == ["Updated label"])
            host.graph.tearDown()
            #expect(label.window == nil && label.superview == nil)
        }

        @Test func hostingControllerMeasuresItsMountedState() {
            struct Content: View {
                @State private var large = false
                var body: some View {
                    Button("Resize") { large.toggle() }
                        .frame(width: large ? 180 : 100, height: large ? 75 : 40)
                }
            }
            let controller = UIHostingController(rootView: Content())
            let host = TestHost(ExistingController(controller: controller))
            let proposal = CGSize(width: 300, height: 200)
            #expect(controller.sizeThatFits(in: proposal) == CGSize(width: 100, height: 40))
            host.tap("Resize")
            #expect(controller.sizeThatFits(in: proposal) == CGSize(width: 180, height: 75))
            #expect(controller.view.bounds.size == CGSize(width: 180, height: 75))
        }

        @Test func containmentRunsControllerLifecycleAndTearsDown() {
            let controller = LifecycleController()
            let child = UIHostingController(rootView: Text("Child"))
            controller.addChild(child)
            child.view.frame = CGRect(x: 10, y: 10, width: 120, height: 50)
            controller.view.addSubview(child.view)
            child.didMove(toParent: controller)
            var dismantled = 0
            let host = TestHost(ExistingController(controller: controller, unload: { dismantled += 1 }))
            #expect(host.texts == ["Child"])
            #expect(controller.events == ["load", "loaded", "will appear", "appeared"])
            host.graph.tearDown()
            #expect(dismantled == 1)
            #expect(controller.events == ["load", "loaded", "will appear", "appeared", "will disappear", "disappeared"])
            #expect(child.view.window == nil)
        }

        @Test func hostingConfigurationMeasuresAndUpdatesItsContent() throws {
            let first = UIHostingConfiguration { Text("First") }.margins(.all, 4).minSize(width: 160, height: 55)
            let view = first.makeContentView()
            let host = TestHost(ExistingView(view: view))
            #expect(host.texts == ["First"])
            #expect(view.bounds.size == CGSize(width: 160, height: 55))
            view.configuration = UIHostingConfiguration { Text("Second") }.margins(.all, 4)
            host.flush()
            #expect(host.texts == ["Second"])
            #expect(view.bounds.width < 160)
        }
    }
}
