import Foundation
import Testing
@testable import FlutterBackend
@_spi(FlutterBackend) @testable import _SwiftUICore

// Keep the fields, sections, footer and toolbar in sync with the Todo
// example's TaskEditorView, using the values from DemoSeed.
private struct BreadEditor: View {
    var rows = 0
    var includesDate = true
    @Environment(\.dismiss) private var dismiss
    @State private var title = "Bake bread"
    @State private var notes = "Start the dough tonight"
    @State private var list = "Home"
    @State private var priority = "High"
    @State private var hasDueDate = true
    @State private var dueDate = Date(timeIntervalSince1970: 1_767_355_200)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...5)
                }
                Section {
                    Picker("List", selection: $list) {
                        ForEach(["Home", "Garden", "Errands"], id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Priority", selection: $priority) {
                        ForEach(["Low", "Normal", "High"], id: \.self) { Text($0).tag($0) }
                    }
                }
                Section {
                    Toggle("Due date", isOn: $hasDueDate)
                    if includesDate && hasDueDate { DatePicker("Due", selection: $dueDate) }
                } footer: {
                    Text("Allow notifications in Settings to receive a reminder when a task is due.")
                }
                if rows > 0 {
                    Section("Options") {
                        ForEach(0..<rows) { row in
                            Text("Option \(row)").frame(height: CGFloat(30 + 14 * (row % 4)))
                        }
                    }
                }
            }
            .navigationTitle("Edit Task")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { dismiss() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct HomePage: View {
    let half: Bool
    var plain = false
    var rows = 0
    var includesDate = true
    @State private var editing = false
    var body: some View {
        NavigationStack {
            List {
                Button("Bake bread") { editing = true }
                Text("Wash the sheets")
                Text("Sort the books")
            }
            .navigationTitle("Home")
            .sheet(isPresented: $editing) {
                let editor = BreadEditor(rows: rows, includesDate: includesDate)
                if plain { Text("Edit Task") }
                else if half { editor.presentationDetents([.medium, .large]) }
                else { editor }
            }
        }
    }
}

extension SessionTests {
    @Test(arguments: [false, true])
    func largeFormMountsOnlyVisibleRows(includesDate: Bool) throws {
        let home = HomePage(half: false, rows: 512, includesDate: includesDate)
        try checkOpening(home, name: "form date=\(includesDate)")
    }

    @Test(arguments: ["sheet", "sheet-no-date", "sheet-plain"])
    func profileEditorMount(mode: String) throws {
        let home = HomePage(half: false, plain: mode == "sheet-plain", includesDate: mode == "sheet")
        try checkOpening(home, name: mode)
    }

    private func checkOpening(_ page: HomePage, name: String) throws {
        let size = CGSize(width: 402, height: 874)
        let meter = FixedText()
        let profiling = ProcessInfo.processInfo.environment["GATE3_PROFILE"] == "1"
        for run in 1...(profiling ? 6 : 1) {
            let host = Session(id: 1, measurer: meter, size: size, pixelRatio: 3, time: 100, phase: .active) {
                ViewGraph(rootView: page, backend: $0)
            }
            defer { host.tearDown() }
            host.frame(time: 100, size: size, pixelRatio: 3)
            let open = try #require(Batch(host.takeBatch() ?? []).buttons.first)
            meter.count = 0
            meter.widths.removeAll(keepingCapacity: true)
            host.graph.tracer.resetCounters()
            let sequence = host.graph.updateSequence
            host.handle(.primary, node: open, a: 0)
            let start = ContinuousClock.now
            host.frame(time: 101, size: size, pixelRatio: 3)
            let elapsed = start.duration(to: .now)
            let bytes = host.takeBatch() ?? []
            let batch = Batch(bytes)
            let passes = host.graph.updateSequence - sequence
            let counts = host.graph.tracer.counters
            if profiling {
                print("GATE G3 info \(name) run=\(run) native=\(elapsed) passes=\(passes) bodies=\(counts[.body]) sizes=\(counts[.sizeThatFits]) placements=\(counts[.placement]) text=\(meter.count) bytes=\(bytes.count) zeroWidths=\(meter.widths.filter { $0 == 0 }.count)")
            }
            #expect(batch.sheetExpansion.count == 1)
            #expect(batch.fields.count == (page.plain ? 0 : 2))
            // Keep the work bounded independently of machine speed. Text
            // and wire limits allow localized variations of the date labels.
            let budget: (bodies: Int, sizes: Int, placements: Int, text: Int, bytes: Int)
            switch (page.plain, page.rows > 0, page.includesDate) {
            case (true, _, _): budget = (11, 30, 13, 1, 1_640)
            case (false, false, false): budget = (77, 475, 162, 16, 16_450)
            case (false, false, true): budget = (90, 550, 177, 21, 18_550)
            case (false, true, false): budget = (94, 557, 212, 24, 18_900)
            case (false, true, true): budget = (105, 622, 221, 28, 20_600)
            }
            #expect(passes <= 3)
            #expect(counts[.body] <= budget.bodies)
            #expect(counts[.sizeThatFits] <= budget.sizes)
            #expect(counts[.placement] <= budget.placements)
            #expect(meter.count <= budget.text)
            #expect(bytes.count <= budget.bytes)
            // Only the two menu pickers need zero-width paragraph layouts.
            #expect(meter.widths.filter { $0 == 0 }.count <= 2)
            if page.rows > 0 {
                let options = Set(batch.texts.values.filter { $0.hasPrefix("Option ") })
                #expect(options.contains("Option 0"))
                #expect(options.count < 25)
            }
        }
    }

    @Test(arguments: [false, true])
    func sheetOpeningFrames(half: Bool) throws {
        let size = CGSize(width: 402, height: 874)
        let meter = FixedText()
        let host = Session(id: 1, measurer: meter, size: size, pixelRatio: 3, time: 100, phase: .active) {
            ViewGraph(rootView: HomePage(half: half), backend: $0)
        }
        defer { host.tearDown() }
        let directory = ProcessInfo.processInfo.environment["SHEET_TRACE"].map {
            URL(fileURLWithPath: $0).appendingPathComponent(half ? "half" : "full")
        }
        if let directory { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        var rows = "frame,passes,sizes,placements,measurements,bytes\n"
        var button: Int32 = 0
        var sheet: Int32 = 0
        var travel: Float = 0
        var firstMove: Float = 0
        var moves = 0
        var drawings = Set<Int32>()
        var closingY: Float = 0
        for index in 0...108 {
            host.graph.tracer.resetCounters()
            let previous = host.graph.updateSequence
            meter.count = 0
            switch index {
            case 1, 73: host.handle(.primary, node: button, a: 0)
            case 37: host.handleBack()
            default: break
            }
            // Simulate a slow build of the second editor. Its first visible
            // step should match the first opening despite the missed vsyncs.
            let time = 100 + Double(index) / 60 + (index >= 74 ? 0.15 : 0)
            host.frame(time: time, size: size, pixelRatio: 3)
            let bytes = host.takeBatch() ?? []
            let batch = Batch(bytes)
            let passes = host.graph.updateSequence - previous
            let counts = host.graph.tracer.counters
            if let directory {
                rows += "\(index),\(passes),\(counts[.sizeThatFits]),\(counts[.placement]),\(meter.count),\(bytes.count)\n"
                try Data(bytes).write(to: directory.appendingPathComponent(String(format: "%03d.bin", index)))
            }
            switch index {
            case 0: button = try #require(batch.buttons.first)
            case 1, 73:
                if index == 73 { #expect(meter.count == 0) }
                #expect(counts[.placement] <= (half ? 304 : 177))
                #expect(counts[.sizeThatFits] <= (half ? 611 : 550))
                #expect(Set(batch.fields).count == 2)
                sheet = try #require(batch.sheetExpansion.keys.first)
                travel = batch.presentationY[sheet] ?? 0
                #expect(travel > 0)
                moves = 0
                drawings = Set(batch.kinds.compactMap { $0.value == .drawing ? $0.key : nil })
                #expect(!drawings.isEmpty)
            case 37...72:
                // Every frame of the dismissal moves the same surface. Keep
                // its drawings and embedded controls until it leaves the scene.
                if index < 68 { #expect(drawings.isDisjoint(with: batch.destroyed)) }
                if (38...67).contains(index) {
                    let y = try #require(batch.presentationY[sheet])
                    #expect(y > closingY && y <= travel)
                    closingY = y
                    #expect(passes == 0)
                    #expect(meter.count == 0)
                    #expect(!batch.operations.contains(.create))
                }
                drawings.subtract(batch.destroyed)
                if index == 72 { #expect(drawings.isEmpty) }
            case 2...36, 74...108:
                #expect(counts[.placement] == 0)
                #expect(counts[.sizeThatFits] == 0)
                #expect(meter.count == 0)
                #expect(!batch.operations.contains(.create))
                if let y = batch.presentationY[sheet] {
                    if index == 2 { firstMove = travel - y }
                    if index == 74 { #expect(abs(travel - y - firstMove) < 0.001) }
                    moves += 1
                }
                if index == 2 || index == 74 {
                    #expect(moves == 1)
                    #expect(firstMove > 0 && firstMove < travel)
                }
                if index == 36 || index == 108 { #expect(moves > 23) }
            default: break
            }
        }
        if let directory {
            try rows.write(to: directory.appendingPathComponent("counts.csv"), atomically: true, encoding: .utf8)
        }
    }
}

extension SessionTests {
    /// The phone can queue one old vsync while building the editor. The following
    /// vsync must not spend the entire build interval on the first visible step.
    @Test(arguments: [60.0, 120.0])
    func sheetAfterSlowSubmission(rate: Double) throws {
        let size = CGSize(width: 402, height: 874)
        let host = Session(id: 1, measurer: FixedText(), size: size, pixelRatio: 3, time: 100, phase: .active) {
            ViewGraph(rootView: HomePage(half: false), backend: $0)
        }
        defer { host.tearDown() }
        func frame(_ time: Double) -> Batch {
            host.frame(time: time, size: size, pixelRatio: 3)
            return Batch(host.takeBatch() ?? [])
        }
        let button = try #require(frame(100).buttons.first)
        host.handle(.primary, node: button, a: 0)
        let mount = frame(101)
        let sheet = try #require(mount.sheetExpansion.keys.first)
        let travel = try #require(mount.presentationY[sheet])
        let interval = 1 / rate
        let renderer = host.graph.renderer
        #expect(renderer.hasNewEntrances)
        renderer.submittedEntrances(at: 101.090, interval: interval)
        #expect(!renderer.hasNewEntrances)
        let queued = frame(101 + interval)
        #expect(queued.presentationY[sheet] ?? travel == travel)
        let first = try #require(frame(101.116).presentationY[sheet])
        // A later submission must never rebase the already running motion.
        renderer.submittedEntrances(at: 101.200, interval: interval)
        let second = try #require(frame(101.116 + interval).presentationY[sheet])
        #expect(first < travel && second < first)
        #expect(travel - first < first - second)
        #expect(travel - first < travel * 0.05)
    }
}
