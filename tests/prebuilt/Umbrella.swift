import SwiftUI

// A view as in an app for Apple's systems: only `import SwiftUI`, with a macro and with `URLSession`.

extension EnvironmentValues {
    @Entry var umbrellaTitle: String = "umbrella"
}

struct Umbrella: View {
    @State private var count = 0
    @Environment(\.umbrellaTitle) private var title

    var body: some View {
        VStack {
            Text("\(title) \(count)")
            Button("More") { count += 1 }
        }
        .task { _ = try? await URLSession.shared.data(from: URL(string: "http://localhost/")!) }
    }
}

@_cdecl("gate0_umbrella")
public func umbrella() -> Int32 {
    MainActor.assumeIsolated { Int32(MemoryLayout.size(ofValue: Umbrella().body)) }
}
