// Start each comparison in a fresh process. All variants share the same
// list and no page records a screenshot or keeps a timer running.
import _SwiftUICore

struct GraphicsMemoryPage: View {
    let page: SceneNumber
    @State private var presented = true
    @State private var note = ""
    @State private var path: [Int] = []
    @State private var marked = false

    var body: some View {
        switch page {
        case .memoryEmpty:
            Color.white
        case .memoryList:
            rows
        case .memoryTitle:
            NavigationStack { titled }
        case .memoryMaterial:
            rows.overlay(alignment: .bottom) {
                Circle().fill(Material.regular).frame(width: 48, height: 48)
            }
        case .memoryEdge:
            rows.scrollEdgeEffectStyle(.soft, for: .bottom)
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: 48) }
        case .memoryLayer:
            rows.overlay { swatch.frame(width: 48, height: 48) }
        case .memoryFull:
            rows.overlay { swatch }
        case .memoryGlass:
            rows.overlay(alignment: .bottom) { controls }
        case .memorySheet:
            rows.sheet(isPresented: $presented) { sheet }
        case .memoryLiveSheet:
            // A mounted editor cannot be captured in a page picture.
            rows.overlay(alignment: .bottom) { TextField("Note", text: $note).frame(height: 48) }
                .sheet(isPresented: $presented) { sheet }
        case .memoryControls:
            NavigationStack {
                titled
                    .safeAreaInset(edge: .top, spacing: 0) {
                        Text("1,200 cards")
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background { Rectangle().fill(Material.regular) }
                    }
                    .overlay(alignment: .bottom) { manyControls }
            }
        case .memoryBottom, .memoryCombined, .memoryFlat:
            NavigationStack(path: $path) {
                withBar.navigationDestination(for: Int.self) { _ in
                    rows.navigationTitle("More cards")
                }
            }
        default:
            EmptyView()
        }
    }

    private var rows: some View {
        List {
            ForEach(0..<1_200, id: \.self) { index in
                HStack(spacing: 12) {
                    Image(systemName: "circle")
                    Text("Card \(index)")
                    Spacer()
                    Image(systemName: "star")
                }
            }
        }
        .listStyle(.plain)
    }

    private var titled: some View {
        rows.navigationTitle("Cards").navigationBarTitleDisplayMode(.large)
    }

    @ViewBuilder private var withBar: some View {
        if page == .memoryFlat {
            titled.overlay(alignment: .bottom) { controls }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Button("Browse") { path.append(1) }
                        .frame(width: 104, height: 44)
                        .background { Capsule().fill(Color.white) }
                }
        } else {
            titled.overlay(alignment: .bottom) {
                if page == .memoryCombined { controls }
            }
            .toolbar {
                ToolbarItem(placement: .bottomBar) { Button("Browse") { path.append(1) } }
            }
        }
    }

    private var manyControls: some View {
        VStack(spacing: 52) {
            HStack {
                Spacer()
                circle("plus")
            }
            .padding(.trailing, 16)
            HStack(spacing: 0) {
                smallCircle("folder")
                Spacer()
                smallCircle("flag")
                Spacer()
                smallCircle("star")
                Spacer()
                smallCircle("bell")
                Spacer()
                smallCircle("heart")
            }
            .padding(.horizontal, 8)
        }
        .padding(.bottom, 12)
    }

    private func smallCircle(_ name: String) -> some View {
        Button { marked.toggle() } label: {
            Image(systemName: name)
                .font(.system(size: 14))
                .frame(width: 36, height: 36)
                .glassEffect(.regular.interactive(), in: Circle())
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(marked ? Color.blue : Color.black)
    }

    private var controls: some View {
        HStack {
            circle("plus")
            Spacer()
            circle("star")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func circle(_ name: String) -> some View {
        Button { marked.toggle() } label: {
            let icon = Image(systemName: name).frame(width: 48, height: 48)
            if page == .memoryFlat {
                icon.background { Circle().fill(Color.white) }
            } else {
                icon.glassEffect(.regular.interactive(), in: Circle())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(marked ? Color.blue : Color.black)
    }

    // Overlap the fills so that applying opacity to each one separately
    // would give a different result. Compare the same effect at two sizes.
    private var swatch: some View {
        ZStack {
            Color.blue
            Circle().fill(Color.yellow)
        }
        .compositingGroup()
        .opacity(0.35)
    }

    private var sheet: some View {
        Button("Close card") { presented = false }
            .presentationDetents([.medium])
    }
}
