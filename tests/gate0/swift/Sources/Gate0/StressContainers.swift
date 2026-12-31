import Foundation
import _SwiftUICore

struct StressSheets: View {
    @State private var editing = false
    @State private var closed = 0

    var body: some View {
        VStack(spacing: 16) {
            Text("Saved drafts \(closed)")
            Button("Edit draft") { editing = true }
        }
        .sheet(isPresented: $editing, onDismiss: { closed += 1 }) { DraftEditor() }
    }
}

private struct DraftEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reviewing = false
    @State private var reviews = 0

    var body: some View {
        VStack(spacing: 24) {
            Text("Reviews \(reviews)")
            Button("Review draft") { reviewing = true }
            Button("Save draft") { dismiss() }
        }
        .padding()
        .sheet(isPresented: $reviewing, onDismiss: { reviews += 1 }) {
            VStack(spacing: 16) {
                Text("Ready to publish?")
                Button("Finish review") { reviewing = false }
            }
            .padding()
        }
    }
}

struct StressTabs: View {
    @State private var selection = 0

    var body: some View {
        TabView(selection: $selection) {
            Tab(value: 0) { Shelf(name: "Books") } label: { Text("Books") }
            Tab(value: 1) { Shelf(name: "News") } label: { Text("News") }
            Tab(value: 2) { Shelf(name: "Audio") } label: { Text("Audio") }
            Tab(value: 3) { Shelf(name: "Notes") } label: { Text("Notes") }
        }
    }
}

private struct Shelf: View {
    let name: String
    @State private var read = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button("\(name) read \(read)") { read += 1 }
            ForEach(0..<6) { index in
                HStack {
                    Text("\(name) issue \(index + 1)")
                    Spacer()
                    Text(index < read ? "Read" : "New")
                }
            }
        }
        .padding()
    }
}

struct StressRotation: View {
    @State private var page = 1

    private var reader: some View {
        VStack(spacing: 16) {
            Text("Reading page \(page)")
            Button("Next page") { page += 1 }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
    }

    var body: some View {
        GeometryReader { window in
            if window.size.width > window.size.height {
                HStack(spacing: 0) {
                    Text("Chapters").frame(width: 300)
                    reader
                }
            } else {
                VStack(spacing: 0) {
                    Text("Chapters").frame(height: 100)
                    reader
                }
            }
        }
    }
}
