import SwiftUIHeadless
import SwiftUIUIKit
import Testing
import _SwiftUICore

private struct Counter: View {
    var change = false
    @State private var n = 0
    var body: some View { Text("\(n)").onAppear { if change { n += 1 } } }
}

private struct ClosedSheet: View {
    @State private var shown = false
    var body: some View { Text("Root").sheet(isPresented: $shown) { Text("Sheet") } }
}

@MainActor private final class Lifetime {
    final class Token {}
    weak var state: Token?
    weak var view: UIView?
    var dismantled = false
    var started = false
    var cancelled = false
}

private struct Surface: UIViewRepresentable {
    let lifetime: Lifetime
    func makeCoordinator() -> Lifetime { lifetime }
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        lifetime.view = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
    static func dismantleUIView(_ view: UIView, coordinator: Lifetime) { coordinator.dismantled = true }
}

private struct Child: View {
    let lifetime: Lifetime
    @State private var token: Lifetime.Token?
    var body: some View {
        Surface(lifetime: lifetime).frame(width: 40, height: 40)
            .onAppear { token = Lifetime.Token(); lifetime.state = token }
            .task { [lifetime] in
                lifetime.started = true
                try? await Task.sleep(for: .seconds(60))
                lifetime.cancelled = Task.isCancelled
            }
    }
}

extension Shared {
    @MainActor @Suite(.enabled(if: Shared.canShowViews)) struct GraphLifetimeTests {
        enum Example: CaseIterable {
            case text, pending, animating, state, change, gesture, tappedGesture, button, plain, tappedButton, sheet, stack,
                 scroll, list, toggle, field, animation, drag, disabled, task, surface

            @MainActor func make() -> TestHost {
                func show(_ view: some View) -> TestHost { TestHost(view, interfaceFamily: .phone) }
                switch self {
                case .text, .pending: return show(Text("Root"))
                case .animating:
                    let host = show(Text("Root").opacity(1))
                    withAnimation(.linear(duration: 1)) {
                        host.graph.setRootView(Text("Root").opacity(0))
                    } completion: {}
                    host.flush()
                    #expect(host.graph.hasActiveAnimations)
                    return host
                case .state: return show(Counter())
                case .change: return show(Counter(change: true))
                case .gesture, .tappedGesture: return show(Text("Tap").onTapGesture {})
                case .button, .tappedButton: return show(Button("Tap") {})
                case .plain: return show(Button("Tap") {}.buttonStyle(.plain))
                case .sheet: return show(ClosedSheet())
                case .stack: return show(NavigationStack { Text("Root") })
                case .scroll: return show(ScrollView { Text("Root") })
                case .list: return show(List { Text("Row") })
                case .toggle: return show(Toggle("Flag", isOn: .constant(true)))
                case .field: return show(TextField("Field", text: .constant("")))
                case .animation: return show(Text("Root").animation(.default, value: 1))
                case .drag: return show(Text("Root").gesture(DragGesture()))
                case .disabled: return show(Text("Root").disabled(true))
                case .task: return show(Text("Root").task {})
                case .surface: return show(Surface(lifetime: Lifetime()))
                }
            }
        }

        @Test(arguments: Example.allCases)
        func droppingHostReleasesWindow(_ example: Example) {
            weak var graph: ViewGraph?
            weak var attributes: AttributeGraph?
            do {
                let host = example.make()
                graph = host.graph
                attributes = host.graph.graph
                host.flush()
                if example == .pending { host.graph.setProposedSize(ProposedViewSize(width: 100, height: 200)) }
                if example == .tappedButton || example == .tappedGesture { host.tap("Tap") }
            }
            #expect(graph == nil)
            #expect(attributes == nil)
        }

        enum Removal: CaseIterable { case window, page, sheet, row }

        @Test(arguments: Removal.allCases)
        func removalEndsChildLifetime(_ removal: Removal) async throws {
            let lifetime = Lifetime()
            var host: TestHost?
            switch removal {
            case .window: host = TestHost(Child(lifetime: lifetime))
            case .page, .sheet, .row:
                host = TestHost(Parent(removal: removal, lifetime: lifetime), interfaceFamily: .phone)
                host?.tap("Add")
                host?.finishAnimations()
            }
            for _ in 0..<100 where !lifetime.started { await Task.yield() }
            try #require(lifetime.started && lifetime.state != nil && lifetime.view != nil)
            switch removal {
            case .window: host = nil
            case .page, .sheet: #expect(host?.graph.handleBack() == true)
            case .row: host?.tap("Remove")
            }
            host?.flush()
            host?.finishAnimations()
            host?.flush()
            for _ in 0..<100 where !lifetime.cancelled { await Task.yield() }
            #expect(lifetime.cancelled)
            #expect(lifetime.dismantled)
            #expect(lifetime.state == nil)
            #expect(lifetime.view == nil)
            if removal != .window { #expect(host?.view(withText: "Add") != nil) }
        }

        private struct Parent: View {
            let removal: Removal
            let lifetime: Lifetime
            @State private var shown = false
            var body: some View {
                switch removal {
                case .page:
                    NavigationStack {
                        NavigationLink("Add", value: 1)
                            .navigationDestination(for: Int.self) { _ in Child(lifetime: lifetime) }
                    }
                case .sheet:
                    Button("Add") { shown = true }.sheet(isPresented: $shown) { Child(lifetime: lifetime) }
                case .row:
                    VStack {
                        Button(shown ? "Remove" : "Add") { shown.toggle() }
                        List { ForEach(shown ? [1] : [], id: \.self) { _ in Child(lifetime: lifetime) } }
                    }
                case .window: EmptyView()
                }
            }
        }
    }
}
