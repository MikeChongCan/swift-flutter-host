import SwiftUI
import __NAME__Core

public struct __NAME__RootView: View {
    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                ForEach(Trail.shortestFirst(Trail.all)) { trail in
                    NavigationLink(value: trail) {
                        Text(trail.name)
                    }
                }
            }
            .navigationTitle("Trails")
            .navigationDestination(for: Trail.self) { trail in
                VStack {
                    Text("\(trail.kilometers) km")
                    Text(trail.description)
                }
                .padding()
                .navigationTitle(trail.name)
            }
        }
    }
}
