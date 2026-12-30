import Foundation
import _SwiftUICore

struct FieldBoundsScreen: View {
    @State private var name = "Maple"
    @State private var code = "8042"
    @State private var shifted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Button("Layout") { shifted.toggle() }
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: shifted ? 188 : 224, height: 40)
                .accessibilityIdentifier("gate-name")
            SecureField("Code", text: $code)
                .textFieldStyle(.roundedBorder)
                .frame(width: shifted ? 168 : 206, height: 40)
                .accessibilityIdentifier("gate-code")
        }
        .padding(.leading, shifted ? 64 : 28)
        .padding(.top, shifted ? 84 : 46)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct LargeTitleScreen: View {
    @State private var showsHeader = false

    var body: some View {
        NavigationStack {
            List {
                Section { Text("Maple") } header: {
                    Group { if showsHeader { Text("Trees") } }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.large)
            .toolbar { Button("Header") { showsHeader.toggle() } }
        }
    }
}

struct LazyRowsScreen: View {
    let inList: Bool
    @State private var rows = Array(0..<2_000)
    @State private var nextID = 2_000

    private var counters: some View {
        ForEach(rows, id: \.self) { id in
            CounterRow(id: id, letter: "A", tint: .blue)
            CounterRow(id: id, letter: "B", tint: .green)
            CounterRow(id: id, letter: "C", tint: .orange)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                HStack {
                    Button("First") { if let id = rows.first { proxy.scrollTo(id, anchor: .top) } }
                    Button("Last") { if let id = rows.last { proxy.scrollTo(id, anchor: .bottom) } }
                    Button("Insert") {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            rows.insert(nextID, at: 0)
                            nextID += 1
                        }
                    }
                    Button("Move") {
                        if rows.count > 2 {
                            withAnimation(.easeInOut(duration: 0.25)) { rows.move(fromOffsets: IndexSet(integer: 2), toOffset: 0) }
                        }
                    }
                    Button("Delete") {
                        if rows.count > 1 {
                            withAnimation(.easeInOut(duration: 0.25)) { _ = rows.remove(at: 1) }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 52)
                if inList {
                    List { counters }.listStyle(.plain)
                } else {
                    ScrollView { LazyVStack(spacing: 0) { counters } }
                }
            }
        }
    }
}

private struct CounterRow: View {
    let id: Int
    let letter: String
    let tint: Color
    @State private var count = 0

    var body: some View {
        Button("\(letter)\(id) \(count)") { count += 1 }
            .buttonStyle(CounterFace(tint: tint))
            .accessibilityIdentifier("row-\(id)-\(letter.lowercased())")
    }
}

private struct CounterFace: ButtonStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 40)
            .background(tint.opacity(configuration.isPressed ? 0.24 : 0.12))
    }
}

struct RowActionsScreen: View {
    @State private var finished = false
    @State private var pinned = false
    @State private var expanded = false
    @State private var inspected = false

    var body: some View {
        List {
            HStack {
                Button { finished.toggle() } label: {
                    Image(systemName: finished ? "checkmark.circle" : "circle")
                }
                .accessibilityLabel(finished ? "Reopen Oak" : "Finish Oak")
                Text(expanded ? "Oak details" : "Oak")
                Spacer()
                Button { pinned.toggle() } label: {
                    Image(systemName: pinned ? "star.fill" : "star")
                }
                .accessibilityLabel(pinned ? "Unpin Oak" : "Pin Oak")
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .onTapGesture { expanded.toggle() }
            .contextMenu { Button("Inspect") { inspected.toggle() } }
            .swipeActions { Button("Reset") { finished = false; pinned = false } }

            Button { expanded.toggle() } label: {
                HStack {
                    Image(systemName: "rectangle.stack")
                    Text("Collection")
                    Spacer()
                    Image(systemName: "chevron.down")
                }
            }
            HStack {
                Image(systemName: "rectangle.stack")
                Spacer()
                Image(systemName: "chevron.down")
            }
            if inspected { Text("Inspected") }
        }
        .environment(\.locale, Locale(identifier: "en"))
    }
}

struct MenuNavigationScreen: View {
    @State private var path: [Int] = []
    @State private var presented = false

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 24) {
                Menu("Tools") {
                    Button("Advance") { path.append(2) }
                        .menuActionDismissBehavior(.disabled)
                }
                Button("Callout") { presented = true }
                    .popover(isPresented: $presented) {
                        VStack(spacing: 16) {
                            Button("Change page") { path.append(3) }
                            Button("Close callout") { presented = false }
                        }
                        .padding()
                        .presentationCompactAdaptation(.popover)
                    }
                Spacer()
                NavigationLink("Next", value: 1).padding()
            }
            .padding()
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Int.self) { level in
                VStack(spacing: 24) {
                    Text("Page \(level)")
                    Button("Return") { path.removeAll() }
                }
            }
        }
    }
}
