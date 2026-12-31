import _SwiftUICore

// Keep only weak witnesses. The page, renderer and underlying graph have
// separate lifetimes. Tearing a graph down can zero its count before release.
@MainActor private var stressReading: (Int32) -> Int32 = { _ in -1 }
private final class PageLifetime {}

private struct StressPage<Content: View>: View {
    let lifetime: PageLifetime
    let content: Content
    var body: some View { content }
}

@MainActor func stressGraph<V: View>(_ page: V, _ backend: any RenderBackend) -> ViewGraph {
    let token = PageLifetime()
    let root = ViewGraph(rootView: StressPage(lifetime: token, content: page), backend: backend)
    stressReading = { [weak root, weak graph = root.graph, weak token] key in
        switch key {
        case 0: return Int32(graph?.liveAttributeCount ?? 0)
        case 1: return (root == nil ? 0 : 1) | (graph == nil ? 0 : 2) | (token == nil ? 0 : 4)
        default: return -1
        }
    }
    return root
}

@_cdecl("gate0_stress_sample")
public func gateStressSample(_ key: Int32) -> Int32 {
    MainActor.assumeIsolated { stressReading(key) }
}
