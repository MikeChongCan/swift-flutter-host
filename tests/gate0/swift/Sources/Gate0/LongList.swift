import Foundation
import _SwiftUICore

struct LongListScreen: View {
    @State private var rows = Array(0..<10_000)
    @State private var result = "Ready"

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                HStack {
                    Button("Top") { proxy.scrollTo(0, anchor: .top) }
                    Button("Center") { proxy.scrollTo(7_841, anchor: .center) }
                    Button("Anchor") { proxy.scrollTo(7_841, anchor: .top) }
                    Button("End") { proxy.scrollTo(9_999, anchor: .bottom) }
                }.frame(height: 52)
                Text(result).frame(height: 26)
                List {
                    ForEach(rows, id: \.self) { id in
                        let cluster = id / 23 % 9
                        let height = CGFloat(44 + cluster * 19 + (id % 5) * 3)
                        Text("Row \(id)")
                            .frame(maxWidth: .infinity)
                            .frame(height: height)
                            .listRowInsets(EdgeInsets())
                            .tag("Selection \(id)")
                            .swipeActions {
                                Button("Flag") { result = "Flagged \(id)" }.tint(.blue)
                            }
                    }
                    .onMove { source, destination in
                        rows.move(fromOffsets: source, toOffset: destination)
                        result = "Moved \(source.first ?? -1) to \(destination)"
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}
