// Gate 0, checks 2 to 6: what the app shows. `look`, `services` and `notify` are pages of their own, in files with these names. All content is invented.
import CHost
import FlutterBackend
import Foundation
import Observation
import _SwiftUICore

enum SceneNumber: Int32 { case texts = 0, life, deep, fields, look, services, notify, foundation, activities, media, session2, sheet, sheetNoDate, sheetPlain, longList, audioAuthentication, restoration, transfers, fieldBounds, largeTitle, lazyRows, lazyList, rowActions, menuNavigation, maskBounds, backgroundTask, sectionHeader, stressGrid, stressChart, stressMap, stressChat, stressEditor, stressSheets, stressTabs, stressRotation, restorationEntries, outline, stressLinks, picker, semanticsIdle, lateKeyboard, memoryEmpty, memoryList, memoryTitle, memoryMaterial, memoryEdge, memoryLayer, memoryFull, memoryGlass, memoryBottom, memorySheet, memoryLiveSheet, memoryCombined, memoryFlat, memoryControls, timeZones, localData }

@MainActor func makeScene(_ number: Int32, _ backend: any RenderBackend) -> ViewGraph {
    switch SceneNumber(rawValue: number) {
    case .memoryEmpty, .memoryList, .memoryTitle, .memoryMaterial, .memoryEdge, .memoryLayer, .memoryFull,
         .memoryGlass, .memoryBottom, .memorySheet, .memoryLiveSheet, .memoryCombined, .memoryFlat, .memoryControls:
        return ViewGraph(rootView: GraphicsMemoryPage(page: SceneNumber(rawValue: number)!), backend: backend)
    case .timeZones: return ViewGraph(rootView: TimeZoneChecks(), backend: backend)
    case .localData: return makeLocalDataScene(backend)
    case .stressLinks: return stressGraph(StressLinks(), backend, trackLinks: true)
    case .stressGrid: return stressGraph(StressGrid(), backend)
    case .stressChart: return stressGraph(StressChart(), backend)
    case .stressMap: return stressGraph(StressMap(), backend)
    case .stressChat: return stressGraph(StressChat(), backend)
    case .stressEditor: return stressGraph(StressEditor(), backend)
    case .stressSheets: return stressGraph(StressSheets(), backend)
    case .stressTabs: return stressGraph(StressTabs(), backend)
    case .stressRotation: return stressGraph(StressRotation(), backend)
    case .maskBounds: return ViewGraph(rootView: MaskBoundsScreen(), backend: backend)
    case .menuNavigation: return ViewGraph(rootView: MenuNavigationScreen(), backend: backend)
    case .outline: return ViewGraph(rootView: OutlineScreen(), backend: backend)
    case .sectionHeader: return ViewGraph(rootView: SectionHeaderScreen(), backend: backend)
    case .rowActions: return ViewGraph(rootView: RowActionsScreen(), backend: backend)
    case .fieldBounds: return ViewGraph(rootView: FieldBoundsScreen(), backend: backend)
    case .largeTitle: return ViewGraph(rootView: LargeTitleScreen(), backend: backend)
    case .lazyRows, .lazyList: return ViewGraph(rootView: LazyRowsScreen(inList: number == SceneNumber.lazyList.rawValue), backend: backend)
    case .backgroundTask:
        #if os(Android)
        return ViewGraph(rootView: BackgroundCheck(), backend: backend)
        #else
        preconditionFailure("The background work gate needs Android")
        #endif
    case .transfers: return ViewGraph(rootView: TransferChecks(), backend: backend)
    case .restoration: return ViewGraph(rootView: RestorationCheck(), backend: backend)
    case .restorationEntries: return ViewGraph(rootView: RestorationEntries(), backend: backend)
    case .audioAuthentication:
        #if os(Android)
        return ViewGraph(rootView: AudioAuthenticationScreen(), backend: backend)
        #else
        preconditionFailure("Audio and authentication gate needs Android")
        #endif
    case .longList: return ViewGraph(rootView: LongListScreen(), backend: backend)
    case .sheet, .sheetNoDate, .sheetPlain:
        return ViewGraph(rootView: SheetProfile(scene: SceneNumber(rawValue: number)!), backend: backend)
    case .session2: return ViewGraph(rootView: SecondSession(), backend: backend)
    case .texts: return ViewGraph(rootView: Texts(), backend: backend)
    case .life, nil: return ViewGraph(rootView: Life(), backend: backend)
    case .deep: return ViewGraph(rootView: Deep(), backend: backend)
    case .fields: return ViewGraph(rootView: Fields(), backend: backend)
    case .look: return ViewGraph(rootView: Look(), backend: backend)
    case .services: return ViewGraph(rootView: Services(), backend: backend)
    case .foundation:
        #if os(Android)
        return ViewGraph(rootView: FoundationBehavior(), backend: backend)
        #else
        preconditionFailure("Foundation behavior gate needs Android")
        #endif
    case .media:
        #if os(Android)
        return ViewGraph(rootView: CaptureChecks(), backend: backend)
        #else
        preconditionFailure("Media gate needs Android")
        #endif
    case .lateKeyboard: return ViewGraph(rootView: LateKeyboardScreen(), backend: backend)
    case .semanticsIdle: return ViewGraph(rootView: SemanticsIdleScreen(), backend: backend)
    case .picker: return ViewGraph(rootView: PickerChecks(), backend: backend)
    case .activities: return ViewGraph(rootView: ActivityChecks(), backend: backend)
    case .notify:
        NotifyModel.shared.start()
        return ViewGraph(rootView: Notify(), backend: backend)
    }
}

private struct SecondSession: View {
    @State private var value = ""
    @FocusState private var focused: Bool
    @State private var presented = false
    @State private var service = false

    var body: some View {
        VStack(spacing: 16) {
            SecureField("Entry", text: $value).focused($focused)
            Text(focused ? "Focused" : "Idle")
            Text(value == "ab" ? "Received" : "Waiting")
            Button("Continue") {
                // Exercise JNI without asking permission or changing the clipboard.
                var status: UInt8 = 0
                let result = sf_notify(Int32(SF_NOTIFY_STATUS), nil, 0, { context, bytes, length in
                    if length == 1, let bytes { context?.storeBytes(of: bytes.pointee, as: UInt8.self) }
                }, &status)
                service = result == Int32(SF_SERVICE_DONE) && (48...50).contains(status)
                focused = false
                presented = true
            }.disabled(value.isEmpty)
        }
        .padding()
        .sheet(isPresented: $presented) { Text(service ? "Status received" : "Service failed") }
    }
}

// MARK: Check 2: 100 texts, one changes per frame

@MainActor @Observable final class Cell: Identifiable {
    let id: Int
    var text: String
    init(id: Int) {
        self.id = id
        text = Cell.words(id)
    }
    static func words(_ number: Int) -> String {
        let words = ["amber", "birch", "cobalt", "delta", "ember", "fjord", "grove", "harbor"]
        return "\(words[number % 8]) \(words[number / 8 % 8]) \(number)"
    }
}

@MainActor enum TextModel {
    static let cells = (0..<100).map { Cell(id: $0) }
    static var changes = 100
    static func change() {
        cells[changes % 100].text = Cell.words(changes)
        changes += 1
    }
}

private struct Texts: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(0..<34) { row in
                HStack(spacing: 6) {
                    ForEach(TextModel.cells[(row * 3)..<min(row * 3 + 3, 100)]) { CellView(cell: $0) }
                }
            }
        }
    }
}

private struct CellView: View {
    let cell: Cell
    var body: some View { Text(cell.text).font(.system(size: 11)) }
}

// MARK: Checks 3 and 4: phase, timers, animation

@MainActor enum Saved { static var phase = "" }

private struct Life: View {
    @Environment(\.scenePhase) private var phase
    @State private var seen: [String] = []
    @State private var isWide = false
    var body: some View {
        VStack(spacing: 20) {
            Text("seen " + seen.joined(separator: ","))
            Color.red.frame(width: isWide ? 200 : 100, height: 20)
            Button("animate") { withAnimation(.linear(duration: 1)) { isWide.toggle() } }
            Button("tap timer") { Sources.startTapTimer() }
        }
        .buttonStyle(.plain)
        .onChange(of: phase) { _, new in
            Saved.phase = "\(new)"
            seen.append("\(new)")
        }
    }
}

// MARK: Check 5: 500 levels

private struct Deep: View {
    @State private var count = 0
    var body: some View {
        VStack {
            Button("deeper") { count += 1 }.buttonStyle(.plain)
            Level(left: 500, count: count)
        }
    }
}

private struct Level: View {
    let left: Int, count: Int
    var body: some View {
        if left > 0 {
            // The tap makes each level a node of its own; plain stacks leave none.
            VStack { AnyView(Level(left: left - 1, count: count)) }.onTapGesture {}
        } else {
            Text("bottom \(count)")
        }
    }
}

// MARK: Check 6: text fields

@MainActor @Observable final class FieldModel {
    static let shared = FieldModel()
    var message = ""
    var limited = ""
    var note = "one two three"
    var selection: TextSelection?
    var sent: [String] = []
}

private struct Fields: View {
    @Bindable var model = FieldModel.shared
    var body: some View {
        VStack(spacing: 12) {
            TextField("message", text: $model.message).frame(width: 300, height: 30)
            Button("send") {
                model.sent.append(model.message)
                model.message = ""
            }
            TextField("limited", text: Binding { model.limited } set: { model.limited = String($0.prefix(5)) }).frame(width: 300, height: 30)
            TextEditor(text: $model.note, selection: $model.selection).frame(width: 300, height: 60)
            Button("select all") { model.selection = TextSelection(range: model.note.startIndex..<model.note.endIndex) }
        }
        .buttonStyle(.plain)
    }
}

// The same state and controls on each opening. The two smaller scenes isolate
// date formatting and the cost of the presentation without form controls.
private struct SheetProfile: View {
    let scene: SceneNumber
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
                if scene == .sheetPlain { Text("Edit Task") }
                else { ProfileEditor(includeDate: scene == .sheet) }
            }
        }
    }
}

private struct ProfileEditor: View {
    let includeDate: Bool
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
                    if includeDate && hasDueDate { DatePicker("Due", selection: $dueDate) }
                } footer: {
                    Text("Allow notifications in Settings to receive a reminder when a task is due.")
                }
            }
            .navigationTitle("Edit Task")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { dismiss() } }
            }
        }
    }
}
