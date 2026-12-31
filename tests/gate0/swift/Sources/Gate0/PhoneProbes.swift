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

struct SectionHeaderScreen: View {
    @State private var open = true
    @State private var extra = true
    @State private var pins = 0
    @State private var revised = false

    var body: some View {
        VStack {
            Text(open ? "Open" : "Closed")
            Text(extra ? "Visible" : "Hidden")
            Text("Pins \(pins)")
            List {
                Section(isExpanded: $open) {
                    Text("Watercolour")
                } header: {
                    if revised {
                        Text("Done 3").accessibilityIdentifier("done-header")
                    } else {
                        Text("Done 2").accessibilityIdentifier("done-header")
                    }
                }
                Section(isExpanded: $extra) {
                    Text("Sketchbook")
                } header: {
                    HStack {
                        Text("Waiting").accessibilityIdentifier("waiting-header")
                        Button("Pin") { pins += 1 }
                        Button("Add") { revised.toggle() }
                            .accessibilityIdentifier("add-action")
                    }
                }
            }
            .listStyle(.sidebar)
        }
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

/// The first offset moves both layers. The second one moves only the mask.
struct MaskBoundsScreen: View {
    @State private var moved = false

    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Color.black
                Color(red: 1, green: 0, blue: 0).frame(width: 96, height: 28)
                    .mask {
                        HStack(spacing: 0) {
                            Color.white.frame(width: 32)
                            Color.white.opacity(0.5).frame(width: 32)
                        }
                    }
                    .offset(x: moved ? 42 : -42, y: -24)
                Color(red: 0, green: 0, blue: 1).frame(width: 156, height: 30)
                    .mask {
                        Color.white.frame(width: 34, height: 16)
                            .offset(x: moved ? -44 : 44)
                    }
                    .offset(y: 24)
            }
            .frame(width: 200, height: 96)

            // Many small masks on the same frame exercise the cost of each layer.
            VStack(spacing: 4) {
                ForEach(0..<4) { row in
                    HStack(spacing: 4) {
                        ForEach(0..<8) { column in
                            Color(red: 0, green: 1, blue: 0).frame(width: 20, height: 16)
                                .mask { Circle().frame(width: 12, height: 12) }
                                .opacity(((row + column).isMultiple(of: 2) == moved) ? 0.5 : 1)
                        }
                    }
                }
            }
            .background(Color.black)
            .accessibilityHidden(true)

            // The solid area of an edge mask needs no destination-in layer.
            Color.white.frame(width: 200, height: 32)
                .mask {
                    HStack(spacing: 0) {
                        Color.white.frame(width: moved ? 108 : 128)
                        LinearGradient(colors: [.white, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 64)
                        Color.clear
                    }
                }
                .background(Color.black)
            Button("Move masks") { moved.toggle() }
        }
    }
}

/// Two independent animations. Only the button changes what a reader hears.
struct SemanticsIdleScreen: View {
    @State private var changed = false

    var body: some View {
        List {
            HStack(spacing: 16) {
                ProgressView()
                RotatingArrow()
                Text("Working")
            }
            Button("Change label") { changed = true }
                .accessibilityLabel(Text(changed ? "Updated" : "Change label"))
                .accessibilityIdentifier("change-label")
        }
    }

    // Start with the row. A lazy list may mount it after the page appears.
    private struct RotatingArrow: View {
        @State private var rotating = false

        var body: some View {
            Image(systemName: "arrow.up")
                .rotationEffect(.degrees(rotating ? 360 : 0))
                .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: rotating)
                .accessibilityHidden(true)
                .onAppear { rotating = true }
        }
    }
}

/// A shortcut can open the editor before Android gives this window input focus.
struct LateKeyboardScreen: View {
    @State private var draft = ""
    @State private var links = 0
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 16) {
            Text("Links \(links)")
            TextField("Draft", text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($editing)
            Text(editing ? "Focused" : "Idle")
            Button("End editing") { editing = false }
        }
        .padding()
        .onOpenURL { url in
            guard url.absoluteString == "gate-view://late-keyboard" else { return }
            links += 1
            editing = true
        }
    }
}
