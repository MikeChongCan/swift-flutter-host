import Foundation
import Observation
import Testing
@_spi(FlutterBackend) @testable import _SwiftUICore
import SwiftUIHeadless

@MainActor @Observable
private final class PhoneNavigationModel {
    var path: [Int] = []
    var modalPath: [Int] = []
    var sheet = false
    var locked = false
    var confirm = false
    var presses = 0
}

@MainActor
@Suite(.serialized)
struct PhoneNavigationTests {
    private func phone<V: View>(_ view: V, width: CGFloat = 402, top: CGFloat = 62) -> TestHost {
        TestHost(size: CGSize(width: width, height: 874), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: view, backend: backend)
            graph.setSafeAreaInsets(container: EdgeInsets(top: top, bottom: 34), keyboard: EdgeInsets())
            return graph
        }
    }

    @Test(arguments: [CGFloat(0), 20, 47, 50, 62])
    func inlineClearanceBelongsToTheBar(top: CGFloat) {
        let stack = phone(NavigationStack {
            VStack { Text("Stack"); Spacer() }.navigationTitle("Page").navigationBarTitleDisplayMode(.inline)
        }, top: top)
        #expect(stack.view(withText: "Stack")?.absoluteFrame.minY == top + 54)
        let scroll = phone(NavigationStack {
            ScrollView { Text("Scroll") }.navigationTitle("Page").navigationBarTitleDisplayMode(.inline)
        }, top: top)
        #expect(scroll.view(withText: "Scroll")?.absoluteFrame.minY == top + 54)
        let tools = phone(NavigationStack {
            VStack { Text("Tools"); Spacer() }.toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Add") {} }
            }
        }, top: top)
        #expect(tools.view(withText: "Tools")?.absoluteFrame.minY == top + 54)
        let empty = phone(NavigationStack {
            VStack { Text("Empty"); Spacer() }.navigationTitle("").navigationBarTitleDisplayMode(.inline)
        }, top: top)
        #expect(empty.view(withText: "Empty")?.absoluteFrame.minY == top)
    }

    @Test func hiddenNavigationBarReleasesTheRowButKeepsSystemBack() {
        let host = phone(NavigationStack {
            NavigationLink("Push") {
                VStack { Text("Header"); Spacer() }
                    .navigationTitle("Detail")
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { Button("Top") {} }
                        ToolbarItem(placement: .bottomBar) { Button("Bottom") {} }
                    }
                    .toolbar(.hidden, for: .navigationBar)
            }
            .navigationTitle("Root")
        })
        host.tap("Push")
        host.finishAnimations()
        #expect(host.view(withText: "Header")?.absoluteFrame.minY == 62)
        #expect(host.graph.windowConfiguration.isToolbarHidden == nil)
        #expect(!host.texts.contains("Detail"))
        #expect(!host.texts.contains("Top"))
        #expect(host.texts.contains("Bottom"))
        #expect(!host.allViews.contains { $0.accessibility?.label == "Back" })
        #expect(host.graph.canGoBack)
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        #expect(!host.graph.canGoBack)
        #expect(host.texts.contains("Root"))
    }

    @Test func navigationBarVisibilityChangesIndependentlyOfWindowToolbar() {
        struct Screen: View {
            @State var hidden = false
            var body: some View {
                NavigationStack {
                    VStack { Text("Content"); Button("Toggle") { hidden.toggle() }; Spacer() }
                        .navigationTitle("Page")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbarVisibility(hidden ? .hidden : .visible, for: .navigationBar)
                        .toolbar(.hidden, for: .windowToolbar)
                }
            }
        }
        let host = phone(Screen(), top: 20)
        #expect(host.view(withText: "Content")?.absoluteFrame.minY == 74)
        host.tap("Toggle")
        #expect(!host.texts.contains("Page"))
        #expect(host.view(withText: "Content")?.absoluteFrame.minY == 20)
        host.tap("Toggle")
        #expect(host.texts.contains("Page"))
        #expect(host.view(withText: "Content")?.absoluteFrame.minY == 74)
        #expect(!host.graph.needsUpdate)
    }

    @Test func landscapeUsesAMinimumTopMarginOnlyForVisibleBars() {
        let host = phone(NavigationStack {
            VStack { Text("Body"); Spacer() }.navigationTitle("Page").navigationBarTitleDisplayMode(.inline)
        }, top: 0)
        host.resize(to: CGSize(width: 874, height: 402))
        #expect(host.view(withText: "Page")?.absoluteFrame.midY == 46)
        #expect(host.view(withText: "Body")?.absoluteFrame.minY == 78)
        host.graph.setSafeAreaInsets(container: EdgeInsets(top: 30), keyboard: EdgeInsets())
        host.flush()
        #expect(host.view(withText: "Body")?.absoluteFrame.minY == 84)
        let empty = phone(NavigationStack { VStack { Text("Root"); Spacer() } }, top: 0)
        empty.resize(to: CGSize(width: 874, height: 402))
        #expect(empty.view(withText: "Root")?.absoluteFrame.minY == 0)
    }

    @Test func inlineSheetReservesTopMarginAndClearance() {
        let host = phone(Text("Root").sheet(isPresented: .constant(true)) {
            NavigationStack {
                GeometryReader { _ in Text("Body") }.navigationTitle("Sheet").navigationBarTitleDisplayMode(.inline)
            }
        })
        host.finishAnimations()
        let bodyTop = host.view(withText: "Body")?.absoluteFrame.minY
        #expect(bodyTop == 132)
        let titleCenter = host.view(withText: "Sheet")?.absoluteFrame.midY
        #expect(titleCenter == 100)
    }

    @Test func firstLayoutAndScrollCollapse() throws {
        let host = phone(NavigationStack {
            ScrollView { Text("Row").frame(height: 1500, alignment: .top) }
                .navigationTitle("Lists")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Settings", systemImage: "gearshape") {} }
                    ToolbarItem(placement: .topBarTrailing) { Button("Add List", systemImage: "plus") {} }
                }
        })
        let title = try #require(host.view(withText: "Lists"))
        #expect(title.absoluteFrame.minX == 16)
        #expect(title.absoluteFrame.minY == 120)
        #expect(title.accessibility?.addedTraits.contains(.isHeader) == true)
        #expect(host.graph.windowToolbar.items.isEmpty)
        let settings = try #require(host.allViews.first { $0.accessibility?.label == "Settings" })
        let add = try #require(host.allViews.first { $0.accessibility?.label == "Add List" })
        #expect(settings.absoluteFrame == CGRect(x: 16, y: 62, width: 44, height: 44))
        #expect(add.absoluteFrame == CGRect(x: 342, y: 62, width: 44, height: 44))
        #expect(add.accessibility?.addedTraits.contains(.isButton) == true)
        let scroll = try #require(host.allViews.first { if case .scrollView = $0.content { return true }; return false })
        #expect(scroll.absoluteFrame.minY == 0)
        #expect(host.view(withText: "Row")?.absoluteFrame.minY == 168)
        host.scroll(to: CGPoint(x: 0, y: 51))
        #expect(title.accessibility?.isHidden == false)
        host.scroll(to: CGPoint(x: 0, y: 52))
        #expect(title.accessibility?.isHidden == true)
        host.scroll(to: CGPoint(x: 0, y: 80))
        #expect(scroll.contentOffset.y == 80)
        #expect(host.view(withText: "Row")?.absoluteFrame.minY == 168)
        #expect(title.accessibility?.isHidden == true)
        let inline = try #require(host.views(withText: "Lists").first { $0.accessibility?.isHidden == false })
        #expect(inline.absoluteFrame.midX == 201)
        #expect(inline.absoluteFrame.maxY <= 106)
        host.scroll(to: .zero)
        #expect(host.views(withText: "Lists").count == 1)
        #expect(!host.graph.needsUpdate)
    }

    @Test(arguments: [CGFloat(20), 24, 41, 47, 48, 62], [false, true])
    func barAndFirstGroupedRowTrackTopInset(top: CGFloat, inline: Bool) throws {
        let host = phone(NavigationStack {
            List { Text("First") }
                .listStyle(.insetGrouped)
                .navigationTitle("Lists")
                .navigationBarTitleDisplayMode(inline ? .inline : .large)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("Add", systemImage: "plus") {} }
                }
        }, top: top)
        let title = try #require(host.view(withText: "Lists"))
        let add = try #require(host.allViews.first { $0.accessibility?.label == "Add" })
        let scroll = try #require(host.allViews.first { if case .scrollView = $0.content { return true }; return false })
        let row = try #require(scroll.allDescendants.first { view in
            if case .effect(.clip) = view.content { return view.frame.height == 52 }
            return false
        })
        #expect(add.absoluteFrame.midY == top + 22)
        #expect(inline ? title.absoluteFrame.midY == top + 22 : title.absoluteFrame.minY == top + 58)
        #expect(row.absoluteFrame.minY == top + (inline ? 89 : 106))
        #expect(!host.graph.needsUpdate)
    }

    @Test func boundPathAndToolbarIsolation() throws {
        struct Screen: View {
            @Bindable var model: PhoneNavigationModel
            var body: some View {
                NavigationStack(path: $model.path) {
                    NavigationLink("Push", value: 1)
                        .toolbar { Button("Root") { model.presses += 1 } }
                        .navigationTitle("Home")
                        .navigationDestination(for: Int.self) { value in
                            Text("Page \(value)")
                                .navigationTitle("Detail")
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .bottomBar) { Button("Bottom") { model.presses += 10 } }
                                }
                        }
                }
            }
        }
        let model = PhoneNavigationModel()
        let host = phone(Screen(model: model))
        var changes = [Bool]()
        host.graph.onCanGoBackChange = { changes.append($0) }
        #expect(!host.graph.canGoBack)
        #expect(!host.graph.handleBack())
        host.tap("Root")
        #expect(model.presses == 1)
        host.tap("Push")
        #expect(host.graph.canGoBack)
        #expect(host.graph.hasActiveAnimations)
        host.finishAnimations()
        #expect(host.view(withText: "Detail")?.absoluteFrame.midX == 201)
        let bottom = try #require(host.view(withText: "Bottom"), "\(host.dump())")
        #expect(bottom.absoluteFrame.minY > 796)
        let back = try #require(host.allViews.first { $0.accessibility?.label == "Back" })
        #expect(back.absoluteFrame.minX == 16)
        host.tap("Bottom")
        #expect(model.presses == 11)
        model.path.append(2)
        host.flush()
        host.finishAnimations()
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        #expect(model.path == [1])
        #expect(host.graph.canGoBack)
        let backAgain = try #require(host.allViews.first { $0.accessibility?.label == "Back" })
        backAgain.node?.actions.primary?()
        #expect(!host.graph.canGoBack)
        host.flush()
        host.finishAnimations()
        #expect(model.path.isEmpty)
        #expect(changes == [true, false])
        #expect(!host.graph.handleBack())
        #expect(!host.texts.contains("Bottom"))
    }

    @Test func glassSheetHidesThePageBehindAPushedDestination() throws {
        let host = phone(NavigationStack(path: .constant([1])) {
            Text("Previous")
                .navigationDestination(for: Int.self) { _ in Text("Current") }
        }
        .environment(\.isPhoneSheet, true)
        .environment(\.phoneSheetGlass, true))

        func isTransparent(_ view: HeadlessView) -> Bool {
            sequence(first: view, next: { $0.superview }).contains { $0.content == .effect(.opacity(0)) }
        }

        let previous = try #require(host.view(withText: "Previous"))
        let current = try #require(host.view(withText: "Current"))
        #expect(isTransparent(previous))
        #expect(!isTransparent(current))
    }

    @Test(arguments: [false, true])
    func sheetDimsOnlyCoveredToolbarItems(interactive: Bool) throws {
        struct Screen: View {
            let interactive: Bool
            @State var open = false

            var body: some View {
                NavigationStack {
                    Button("Open") { open = true }
                        .toolbar { Button("Add", systemImage: "plus") {} }
                }
                .sheet(isPresented: $open) {
                    Text("Sheet")
                        .toolbar { Button("Remove", systemImage: "minus") {} }
                        .presentationDetents([.medium])
                        .presentationBackgroundInteraction(interactive ? .enabled : .disabled)
                }
            }
        }

        let host = phone(Screen(interactive: interactive))
        func tint(of name: String) -> Color.Resolved? {
            host.allViews.lazy.compactMap { view -> Color.Resolved? in
                guard case .image(let image) = view.content, image.source == .system(name) else { return nil }
                return image.tint
            }.first
        }

        let black = Color.primary.resolve(in: host.graph._environment)
        #expect(tint(of: "plus") == black)
        host.tap("Open")
        host.finishAnimations()
        #expect(tint(of: "plus") == (interactive ? black : Color.rgb(58 / 255, 58 / 255, 58 / 255)))
        #expect(tint(of: "minus") == black)
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        #expect(tint(of: "plus") == black)
    }

    @Test func backPopsOnlyTopPresentationThenHonorsDismissal() {
        struct Screen: View {
            @Bindable var model: PhoneNavigationModel
            var body: some View {
                NavigationStack(path: $model.path) {
                    Text("Base")
                        .navigationDestination(for: Int.self) { _ in Text("Page") }
                }
                .sheet(isPresented: $model.sheet) {
                    NavigationStack(path: $model.modalPath) {
                        Text("Sheet")
                            .navigationDestination(for: Int.self) { _ in Text("Nested") }
                    }
                    .interactiveDismissDisabled(model.locked)
                    .dismissalConfirmationDialog("Leave?", shouldPresent: model.confirm) {
                        Button("Stay", role: .cancel) {}
                    }
                }
            }
        }
        let model = PhoneNavigationModel()
        let host = phone(Screen(model: model), width: 1000)
        var changes = [Bool]()
        host.graph.onCanGoBackChange = { changes.append($0) }
        model.path = [1]
        model.sheet = true
        model.modalPath = [2]
        model.locked = true
        host.flush()
        host.finishAnimations()
        #expect(host.graph.handleBack())
        host.flush()
        #expect(model.modalPath.isEmpty && model.path == [1] && model.sheet)
        #expect(host.graph.handleBack())
        host.flush()
        #expect(model.sheet && model.path == [1])
        model.locked = false
        model.confirm = true
        host.flush()
        #expect(host.graph.handleBack())
        host.flush()
        #expect(host.texts.contains("Stay") && model.sheet)
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        #expect(!host.texts.contains("Stay") && model.sheet)
        model.confirm = false
        host.flush()
        #expect(host.graph.handleBack())
        host.flush()
        #expect(!model.sheet && model.path == [1])
        #expect(host.graph.handleBack())
        host.flush()
        #expect(model.path.isEmpty)
        #expect(changes == [true, false])
    }

    @Test func rtlAndLargeText() throws {
        let host = phone(NavigationStack {
            Text("Row")
                .navigationTitle("Lists")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Settings", systemImage: "gearshape") {} }
                }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .dynamicTypeSize(.accessibility1))
        let title = try #require(host.view(withText: "Lists"))
        #expect(title.absoluteFrame.maxX == 386)
        #expect(title.absoluteFrame.height > 41)
        let settings = try #require(host.allViews.first { $0.accessibility?.label == "Settings" })
        #expect(settings.absoluteFrame.maxX == 386)
        #expect(settings.absoluteFrame.maxY <= title.absoluteFrame.minY)
    }

    @Test func sheetOnlyClaimsBackWhileVisible() {
        struct Screen: View {
            @Bindable var model: PhoneNavigationModel
            var body: some View {
                Button("Open") { model.sheet = true }
                    .sheet(isPresented: $model.sheet) { Text("Sheet") }
            }
        }
        let model = PhoneNavigationModel()
        let host = phone(Screen(model: model))
        var changes = [Bool]()
        host.graph.onCanGoBackChange = { changes.append($0) }
        host.tap("Open")
        #expect(host.graph.canGoBack)
        #expect(host.graph.handleBack())
        #expect(!host.graph.canGoBack)
        host.flush()
        #expect(!host.graph.canGoBack)
        #expect(changes == [true, false])
    }

    @Test func wideStackAndModalKeepKeyboardAndMargins() throws {
        struct Screen: View {
            @Bindable var model: PhoneNavigationModel
            var body: some View {
                NavigationStack {
                    Color.red
                        .navigationTitle("Root")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .principal) { Text("Principal") } }
                }
                .sheet(isPresented: $model.sheet) {
                    NavigationStack {
                        Color.blue
                            .navigationTitle("Sheet title")
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.sheet = false } }
                            }
                    }
                }
                .fullScreenCover(isPresented: $model.locked) { Color.green }
            }
        }
        let model = PhoneNavigationModel()
        let host = phone(Screen(model: model), width: 1000)
        #expect(!host.texts.contains("Root"))
        #expect(host.view(withText: "Principal")?.absoluteFrame.midX == 500)
        let root = try #require(host.allViews.first { $0.content == .color(Color.red.resolve(in: EnvironmentValues())) })
        #expect(root.absoluteFrame.width == 700)
        model.sheet = true
        host.graph.setSafeAreaInsets(container: EdgeInsets(top: 62, bottom: 34), keyboard: EdgeInsets(bottom: 328))
        host.flush()
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.content == .color(Color.blue.resolve(in: EnvironmentValues())) })
        #expect(sheet.absoluteFrame.width == 600)
        #expect(sheet.absoluteFrame.midX == 500)
        #expect(sheet.absoluteFrame.minY >= 62)
        #expect(sheet.absoluteFrame.maxY <= 546)
        #expect(host.views(withText: "Cancel").count == 1)
        host.tap("Cancel")
        host.finishAnimations()
        model.locked = true
        host.flush()
        host.finishAnimations()
        let cover = try #require(host.allViews.first { $0.content == .color(Color.green.resolve(in: EnvironmentValues())) })
        #expect(cover.absoluteFrame.minY == 62)
        #expect(cover.absoluteFrame.maxY == 546)
    }

    @Test func menuConsumesBackBeforeNavigation() {
        let host = phone(NavigationStack {
            NavigationLink("Go") {
                Button("Menu") {}
                    .contextMenu { Button("Remove") {} }
                    .navigationBarBackButtonHidden()
                    .navigationTitle("Detail")
            }
        })
        host.tap("Go")
        host.finishAnimations()
        #expect(host.graph.canGoBack)
        #expect(!host.allViews.contains { $0.accessibility?.label == "Back" })
        host.secondaryClick("Menu")
        #expect(host.texts.contains("Remove"))
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        #expect(!host.texts.contains("Remove") && host.texts.contains("Menu"))
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        #expect(!host.graph.canGoBack)
    }
}

extension PhoneNavigationTests {
    @Test(arguments: [false, true])
    func predictiveBackTracksThePhysicalEdgeAndOnlyPopsTheOriginalPage(rtl: Bool) throws {
        let model = PhoneNavigationModel()
        model.path = [1]
        let path = Binding(get: { model.path }, set: { model.path = $0 })
        let host = phone(NavigationStack(path: path) {
            Text("Home")
                .navigationDestination(for: Int.self) { page in Text("Page \(page)") }
        }.environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight))
        host.finishAnimations()
        func x() throws -> CGFloat { try #require(host.view(withText: "Page 1")).absoluteFrame.midX }
        let start = try x()
        #expect(host.graph.beginBackPreview(fromRight: false))
        host.graph.updateBackPreview(0.5)
        host.flush()
        #expect(try x() == start + 201)
        #expect(model.path == [1])
        host.graph.endBackPreview(commit: false)
        host.flush()
        host.finishAnimations()
        #expect(try x() == start)
        #expect(model.path == [1])
        #expect(host.graph.beginBackPreview(fromRight: true))
        host.graph.updateBackPreview(0.25)
        host.flush()
        #expect(try x() == start - 100.5)
        model.path = [2]
        host.flush()
        host.graph.endBackPreview(commit: true)
        #expect(model.path == [2])
        host.flush()
        host.finishAnimations()
        #expect(host.graph.beginBackPreview(fromRight: true))
        host.graph.endBackPreview(commit: true)
        host.graph.endBackPreview(commit: true)
        #expect(model.path.isEmpty)
        host.finishAnimations()
        #expect(!host.graph.beginBackPreview(fromRight: false))
    }

    @Test(arguments: [false, true])
    func edgeSwipeWithoutAUIKitDelegate(rtl: Bool) throws {
        let host = phone(NavigationStack {
            NavigationLink("Open", value: 1).navigationDestination(for: Int.self) { _ in Text("Detail") }
        }.environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight))
        host.tap("Open")
        host.finishAnimations()
        var node = host.view(withText: "Detail")
        while let current = node, current.node?.actions.pointer == nil { node = current.superview }
        let send = try #require(node?.node?.actions.pointer)
        for (index, x) in [5, 82, 107].enumerated() {
            let point = CGPoint(x: rtl ? 402 - x : x, y: 90)
            send(PointerEvent(phase: [.began, .moved, .ended][index], location: point, timestamp: 1 + Double(index) / 10))
        }
        host.finishAnimations()
        #expect(!host.graph.canGoBack)
    }
}

extension PhoneNavigationTests {
    @Test(arguments: [60.0, 120.0])
    func bothPagesOfAPushStartAtSubmission(rate: Double) throws {
        let host = phone(NavigationStack {
            NavigationLink("Open") { Text("Detail") }
        })
        let root = try #require(host.view(withText: "Open"))
        let x = root.absoluteFrame.midX
        host.tap("Open")
        let detail = try #require(host.view(withText: "Detail"))
        func offset() -> CGFloat {
            sequence(first: detail, next: { $0.superview }).reduce(0) { $0 + $1.presentation.offset.width }
        }
        let width = offset()
        #expect(width == 402)

        let renderer = host.graph.renderer
        let interval = 1 / rate
        #expect(renderer.hasNewEntrances)
        renderer.submittedEntrances(at: 0.15, interval: interval)
        // A queued vsync can predate the expensive mounting frame's submission.
        host.advance(by: interval)
        #expect(offset() == width)
        #expect(abs(root.absoluteFrame.midX - x) < 0.001)

        // Even a late first tick must start both pages one interval into the slide.
        host.advance(by: 0.19 - host.time)
        let exposed = width - offset()
        #expect(exposed > 0 && exposed < 0.01 * width)
        #expect(abs(x - root.absoluteFrame.midX - 0.3 * exposed) < 0.001)
        renderer.submittedEntrances(at: 0.32, interval: interval)
        host.advance(by: 0.1)
        #expect(width - offset() > exposed)
        #expect(abs(x - root.absoluteFrame.midX - 0.3 * (width - offset())) < 0.001)
        host.finishAnimations()
        #expect(offset() == 0)
        #expect(abs(x - root.absoluteFrame.midX - 0.3 * width) < 0.001)
    }

    @Test func aPushLeavesOlderLayersAndOtherScopesOnTheirOwnClocks() throws {
        struct Screen: View {
            let model: PhoneNavigationModel
            var body: some View {
                let distance = CGFloat(model.presses * 100)
                ZStack {
                    ZStack {
                        Text("Source").offset(x: distance)
                        if model.presses == 2 {
                            Text("New").transition(.move(edge: .trailing))
                        }
                    }
                    .animation(.linear(duration: 1), value: model.presses)
                    Text("Independent").offset(x: distance)
                        .animation(.linear(duration: 1), value: model.presses)
                }
            }
        }
        let model = PhoneNavigationModel()
        let host = phone(Screen(model: model))
        let source = try #require(host.view(withText: "Source"))
        let independent = try #require(host.view(withText: "Independent"))
        let initial = source.absoluteFrame.midX
        let other = independent.absoluteFrame.midX
        model.presses = 1
        host.flush()
        host.advance(by: 0.2)
        model.presses = 2
        host.flush()
        let renderer = host.graph.renderer
        #expect(renderer.hasNewEntrances)
        renderer.submittedEntrances(at: 0.35, interval: 1.0 / 60)
        host.advance(by: 0.1)
        // Both older layers have moved 30 points. Only the independent
        // second layer can advance during the mounting delay.
        #expect(abs(source.absoluteFrame.midX - initial - 30) < 0.001)
        #expect(abs(independent.absoluteFrame.midX - other - 40) < 0.001)
        host.advance(by: 0.1)
        #expect(abs(source.absoluteFrame.midX - initial - 40 - 100.0 / 60) < 0.001)
        #expect(abs(independent.absoluteFrame.midX - other - 60) < 0.001)
        host.finishAnimations()
        #expect(abs(source.absoluteFrame.midX - initial - 200) < 0.001)
    }
}
