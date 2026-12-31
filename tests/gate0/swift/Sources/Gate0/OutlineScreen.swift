import _SwiftUICore

struct OutlineScreen: View {
    private struct Folder {
        let key: Int
        var name: String
        var children: [Folder]?
    }

    @State private var folders = [Folder(key: 1, name: "Books", children: [Folder(key: 2, name: "Poetry")])]
    @State private var selectable = false
    @State private var selection = Set<Int>()
    @State private var mode = EditMode.inactive
    @State private var pins = 0
    @State private var saves = 0

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 24) {
                Button(selectable ? "Browse" : "Select") { selectable.toggle() }
                Button(mode.isEditing ? "Done" : "Edit") { mode = mode.isEditing ? .inactive : .active }
            }
            HStack(spacing: 12) {
                Text(selection.isEmpty ? "None" : "IDs " + selection.sorted().map(String.init).joined())
                Text("Pins \(pins)")
                Text("Saves \(saves)")
            }
            List(selection: selectable ? $selection : nil) {
                OutlineGroup($folders, id: \.key, children: \.children) { $folder in
                    HStack(spacing: 12) {
                        Text(folder.name)
                        if folder.key == 1 {
                            Button("Pin") { pins += 1 }.buttonStyle(.borderless)
                        } else {
                            Button("Rename") { folder.name = "Verse" }.buttonStyle(.borderless)
                        }
                    }
                }
                Button("Save") { saves += 1 }.tag(3)
            }
            .environment(\.editMode, $mode)
            .listStyle(.insetGrouped)
        }
        .padding(.top, 8)
    }
}
