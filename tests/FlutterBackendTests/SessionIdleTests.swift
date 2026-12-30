import CHost
import Foundation
import Observation
import Testing
@testable import FlutterBackend
import _SwiftUICore

/// Drive the same clock and frame requests as the Flutter host. Unrelated Flutter
/// frames may still arrive when Swift is idle, so probe those separately.
@MainActor
private final class IdleFrames {
    let session: Session
    private var time = 100.0
    private(set) var batches: [Batch] = []

    init(_ session: Session) {
        self.session = session
        var metrics = sf_view_metrics()
        metrics.font_scale = 1
        metrics.container = sf_insets(top: 24, left: 0, bottom: 16, right: 0)
        session.setMetrics(metrics)
    }

    func frame() -> Bool {
        time += 1.0 / 60
        session.frame(time: time, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        session.observeField()
        if let bytes = session.takeBatch() { batches.append(Batch(bytes)) }
        return session.requestFrame()
    }

    func settle(_ state: String) {
        // The longest transition here is 0.35 seconds. Allow a full second
        // for deferred work, then fail even if a repeating animation persists.
        for _ in 0..<60 {
            if !frame() { break }
        }
        let graph = session.graph
        #expect(!graph.needsUpdate, "\(state): a flush is still pending")
        #expect(!graph.hasActiveAnimations, "\(state): animation still running")
        #expect(!graph.renderer.hasActiveAnimations, "\(state): renderer still ticking")
        #expect(!session.requestFrame(), "\(state): Swift requests another frame")
        #expect(!session.mustWake, "\(state): Swift wakes Dart")

        var flushes = 0, animationRequests = 0
        graph.onNeedsUpdate = { flushes += 1 }
        graph.onNeedsAnimationFrame = { animationRequests += 1 }
        defer {
            graph.onNeedsUpdate = nil
            graph.onNeedsAnimationFrame = nil
        }
        let evaluations = graph.graph.evaluationCount
        let delivered = batches.count
        for _ in 0..<3 {
            let requested = frame()
            #expect(!requested && !session.mustWake, "\(state): idle frame requested more work")
        }
        #expect(flushes == 0 && animationRequests == 0, "\(state): a new flush or animation was scheduled")
        #expect(graph.graph.evaluationCount == evaluations, "\(state): reevaluated the graph")
        #expect(batches.count == delivered, "\(state): sent a batch while idle")
    }

    func tap(_ label: String) throws {
        let match = batches.reversed().lazy.compactMap { batch in
            batch.spoken.first { $0.value.label == label && self.session.backend.node($0.key)?.actions.primary != nil }?.key
        }.first
        let id = try #require(match, "Missing button \(label)")
        session.handle(.primary, node: id, a: 0)
    }

    func back() {
        session.handleBack()
        #expect(session.takeBackAnswer())
    }

    func saw(_ text: String) -> Bool {
        batches.contains { $0.texts.values.contains(text) }
    }
}

@MainActor @Observable
private final class Authorization {
    var allowed: Bool?
}

private struct SettingsScreen: View {
    let authorization: Authorization
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            List { Text("Inbox") }
                .navigationTitle("Lists")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Settings", systemImage: "gearshape") { showingSettings = true }
                    }
                }
                .sheet(isPresented: $showingSettings) { SettingsForm(authorization: authorization) }
        }
    }
}

private struct SettingsForm: View {
    let authorization: Authorization
    @Environment(\.dismiss) private var dismiss
    @State private var showCompleted = false
    @State private var sort = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("Tasks") {
                    Toggle("Show completed tasks", isOn: $showCompleted)
                    Picker("Sort by", selection: $sort) {
                        Text("Manual").tag(0)
                        Text("Due date").tag(1)
                    }
                }
                Section("Reminders") {
                    if let allowed = authorization.allowed {
                        Text(allowed ? "Notifications allowed" : "Notifications denied")
                    } else {
                        ProgressView()
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

extension SessionTests {
    @Test(arguments: [true, false])
    func settingsStopsAnimatingAfterAuthorizationOrDismissal(resolveFirst: Bool) throws {
        let authorization = Authorization()
        let host = IdleFrames(session(SettingsScreen(authorization: authorization)))
        host.settle("before Settings")
        try host.tap("Settings")
        for _ in 0..<18 { _ = host.frame() }
        #expect(host.session.graph.canGoBack)
        #expect(host.saw("Done"))
        #expect(host.session.graph.hasActiveAnimations, "the progress indicator is still spinning")
        #expect(host.batches.contains { $0.shapes.contains { $0.lineWidth == 2 } })
        if resolveFirst {
            authorization.allowed = true
            host.settle("after authorization")
            #expect(host.saw("Notifications allowed"))
        }
        try host.tap("Done")
        host.settle("after closing Settings")
        #expect(!host.session.graph.canGoBack)
    }

    @Test(arguments: [true, false])
    func firstBatchHasFinalBarAndContentGeometry(sheet: Bool) throws {
        struct Screen: View {
            @State private var shown = false
            var body: some View {
                NavigationStack {
                    VStack {
                        NavigationLink("Push", value: 1)
                        Button("Sheet") { shown = true }
                    }
                    .navigationDestination(for: Int.self) { _ in page }
                    .sheet(isPresented: $shown) { NavigationStack { page } }
                }
            }

            private var page: some View {
                GeometryReader { proxy in
                    Text("Content")
                        .navigationTitle("H\(Int(proxy.size.height))")
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
        }

        let host = IdleFrames(session(Screen()))
        host.settle("root")
        try host.tapText(sheet ? "Sheet" : "Push")
        let previous = host.batches.count
        _ = host.frame()
        let first = try #require(host.batches.dropFirst(previous).first)
        #expect(first.batchCount == 1)
        // 600 points less the 24/16 safe area and the inline bar. Sheets
        // add 16 points of padding above the same 44-point button row.
        let bar = sheet ? 70 : 54
        let title = try #require(first.texts.first { $0.value == "H\(560 - bar)" }?.key)
        let content = try #require(first.texts.first { $0.value == "Content" }?.key)
        let titleSize = try #require(first.frames[title])

        // Accumulate platform frames, excluding the slide's presentation
        // transform. The bar must not grow as the page or sheet slides in.
        func top(_ id: Int32) throws -> CGFloat {
            let leaf = try #require(host.session.backend.node(id))
            var current: RenderNode? = leaf
            var y: CGFloat = 0
            while let node = current {
                if node.kind == .platform { y += node.frame.minY }
                current = node.parent
            }
            return y
        }
        for _ in 0..<60 {
            let rowCenter = try top(title) + titleSize.height / 2
            let start = try top(content)
            #expect(rowCenter == CGFloat(24 + (sheet ? 16 : 0) + 22))
            #expect(start == CGFloat(24 + bar))
            if !host.session.requestFrame() { break }
            _ = host.frame()
        }
        host.settle("shown")
    }

    @Test func predictiveBackRequestsFramesAndDoesNotPopACancelledPage() throws {
        let host = IdleFrames(session(NavigationStack {
            NavigationLink("Open", value: 1)
                .accessibilityLabel("Open")
                .navigationDestination(for: Int.self) { _ in Text("Details") }
        }))
        host.settle("root")
        let session = host.session
        session.backPreview(phase: 0, fraction: 0, fromRight: false)
        #expect(!session.takeBackAnswer())
        try host.tap("Open")
        host.settle("detail")
        for commit in [false, true] {
            session.backPreview(phase: 0, fraction: 0, fromRight: true)
            #expect(session.takeBackAnswer())
            session.backPreview(phase: 1, fraction: 0.4, fromRight: true)
            #expect(session.requestFrame())
            let old = host.batches.count
            _ = host.frame()
            #expect(host.batches.count > old)
            session.backPreview(phase: commit ? 3 : 2, fraction: 0, fromRight: true)
            host.settle("ended")
            #expect(session.graph.canGoBack != commit)
        }
    }

    @Test func pushedPageAndPopSettle() throws {
        let host = IdleFrames(session(NavigationStack {
            NavigationLink("Open", value: 1)
                .accessibilityLabel("Open")
                .navigationDestination(for: Int.self) { _ in
                    Text("Details").navigationTitle("Page").toolbar { Button("Save") {} }
                }
        }))
        host.settle("root")
        try host.tapText("Open")
        host.settle("pushed page")
        #expect(host.saw("Details") && host.session.graph.canGoBack)
        host.back()
        host.settle("popped page")
        #expect(!host.session.graph.canGoBack)
    }

    @Test func keyboardInsetsSettleOnShowAndHide() {
        let host = IdleFrames(session(NavigationStack {
            Form { TextField("Title", text: .constant("")) }.navigationTitle("Edit")
        }))
        host.settle("before keyboard")
        var metrics = sf_view_metrics()
        metrics.font_scale = 1
        metrics.container = sf_insets(top: 24, left: 0, bottom: 16, right: 0)
        for height in [240.0, 0.0] {
            metrics.keyboard.bottom = height
            host.session.setMetrics(metrics)
            #expect(host.session.graph.needsUpdate)
            host.settle("keyboard height \(height)")
        }
    }

    @Test func menuSettlesOnOpenAndClose() throws {
        let host = IdleFrames(session(Menu("Actions") { Button("Archive") {} }.accessibilityLabel("Actions")))
        host.settle("before menu")
        try host.tapText("Actions")
        host.settle("open menu")
        #expect(host.saw("Archive") && host.session.graph.canGoBack)
        host.back()
        host.settle("closed menu")
        #expect(!host.session.graph.canGoBack)
    }

    @Test func alertSettlesOnOpenAndClose() throws {
        struct AlertScreen: View {
            @State private var shown = false
            var body: some View {
                Button("Delete") { shown = true }
                    .accessibilityLabel("Delete")
                    .alert("Delete item?", isPresented: $shown) { Button("Cancel", role: .cancel) {} }
            }
        }
        let host = IdleFrames(session(AlertScreen()))
        host.settle("before alert")
        try host.tapText("Delete")
        host.settle("open alert")
        #expect(host.saw("Delete item?") && host.session.graph.canGoBack)
        host.back()
        host.settle("closed alert")
        #expect(!host.session.graph.canGoBack)
    }

    @Test func calendarPopoverSettlesOnOpenAndClose() throws {
        let date = Date(timeIntervalSince1970: 1_706_659_200)
        let host = IdleFrames(session(DatePicker("Due", selection: .constant(date), displayedComponents: .date)
            .datePickerStyle(.compact)
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.calendar, Calendar(identifier: .gregorian))
            .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)))
        host.settle("before calendar")
        try host.tap("Due, Date")
        host.settle("open calendar")
        #expect(host.session.graph.canGoBack)
        #expect(host.batches.contains { $0.spoken.values.contains { $0.label == "Next month" } })
        host.back()
        host.settle("closed calendar")
        #expect(!host.session.graph.canGoBack)
    }
}

private extension IdleFrames {
    /// A picker row announces its selection trait and inherits its name from
    /// the text child. Follow that child's ancestors to the actual tap target.
    func tapText(_ text: String) throws {
        for batch in batches.reversed() {
            for (id, value) in batch.texts where value == text {
                var node = session.backend.node(id)
                while let current = node {
                    if current.actions.primary != nil, let target = current.handle as? SceneNode {
                        session.handle(.primary, node: target.id, a: 0)
                        return
                    }
                    node = current.parent
                }
            }
        }
        Issue.record("Missing tap target for \(text)")
    }
}

@MainActor @Observable
private final class EditorDraft {
    var list = 0
    var due = Date(timeIntervalSince1970: 1_704_067_200)
    var confirmed = false
    var saved = false
    var archived = false
}

private struct NestedEditor: View {
    @Bindable var draft: EditorDraft
    @Environment(\.dismiss) private var dismiss
    @State private var alert = false
    @State private var secondSheet = false
    @State private var popover = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Task") {
                    Picker("List", selection: $draft.list) {
                        Text("Inbox").tag(0)
                        Text("Home").tag(1)
                    }
                    DatePicker("Due", selection: $draft.due, displayedComponents: .date)
                }
                Section("Actions") {
                    Button("Remove") { alert = true }
                        .alert("Remove task?", isPresented: $alert) {
                            Button("Confirm removal", role: .destructive) { draft.confirmed = true }
                        }
                    Button("Details") { secondSheet = true }
                        .sheet(isPresented: $secondSheet) {
                            Button("Save details") {
                                draft.saved = true
                                secondSheet = false
                            }
                        }
                    Button("More") { popover = true }
                        .popover(isPresented: $popover) {
                            Menu("Options") {
                                Button("Archive task") { draft.archived = true }
                            }
                        }
                }
            }
            .navigationTitle("Edit task")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Finish") { dismiss() } }
            }
        }
    }
}

extension SessionTests {
    @Test func nestedPresentationsInAnEditorSheet() throws {
        struct Screen: View {
            let draft: EditorDraft
            @State private var editing = false
            var body: some View {
                Button("Edit") { editing = true }
                    .sheet(isPresented: $editing) { NestedEditor(draft: draft) }
            }
        }
        let draft = EditorDraft()
        let host = IdleFrames(session(Screen(draft: draft)
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.calendar, Calendar(identifier: .gregorian))
            .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)))
        host.settle("root")
        try host.tapText("Edit")
        host.settle("editor sheet")
        #expect(host.session.graph.canGoBack)

        // The selected value is inside the picker button. The form label is a sibling.
        try host.tapText("Inbox")
        host.settle("picker in sheet")
        try host.tapText("Home")
        host.settle("after choosing a list")
        #expect(draft.list == 1 && host.session.graph.canGoBack)

        try host.tap("Due, Date")
        host.settle("calendar in sheet")
        try host.tap("Tuesday, January 2, 2024")
        host.settle("after choosing a date")
        #expect(draft.due == Date(timeIntervalSince1970: 1_704_153_600))
        #expect(host.session.graph.canGoBack)

        try host.tapText("Remove")
        host.settle("alert in sheet")
        try host.tapText("Confirm removal")
        host.settle("after confirming")
        #expect(draft.confirmed && host.session.graph.canGoBack)

        try host.tapText("Details")
        host.settle("second sheet")
        try host.tapText("Save details")
        host.settle("after saving details")
        #expect(draft.saved && host.session.graph.canGoBack)

        try host.tapText("More")
        host.settle("popover in sheet")
        try host.tapText("Options")
        host.settle("menu in popover")
        try host.tapText("Archive task")
        host.settle("after choosing a menu item")
        #expect(draft.archived && host.session.graph.canGoBack)
        host.back()
        host.settle("after closing popover")
        #expect(host.session.graph.canGoBack)
        try host.tap("Finish")
        host.settle("after closing editor")
        #expect(!host.session.graph.canGoBack)
    }
}
