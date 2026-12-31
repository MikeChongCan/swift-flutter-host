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

@MainActor func stressGraph<V: View>(_ page: V, _ backend: any RenderBackend, trackLinks: Bool = false) -> ViewGraph {
    let token = PageLifetime()
    let root = ViewGraph(rootView: StressPage(lifetime: token, content: page), backend: backend)
    let probe = trackLinks ? ObservationProbe() : nil
    root.graph.observationProbe = probe
    stressReading = { [weak root, weak graph = root.graph, weak token] key in
        switch key {
        case 0: return Int32(graph?.liveAttributeCount ?? 0)
        case 1: return (root == nil ? 0 : 1) | (graph == nil ? 0 : 2) | (token == nil ? 0 : 4)
        case 2:
            @MainActor func count(_ node: RenderNode) -> Int {
                node.children.reduce(1) { $0 + count($1) }
            }
            return Int32(root.map { count($0.renderer.root) } ?? 0)
        case 3: return Int32(probe?.snapshot().observations ?? 0)
        case 4: return Int32(probe?.snapshot().subscriptions ?? 0)
        case 5: return Int32(probe?.snapshot().owners ?? 0)
        case 6: return Int32(probe?.snapshot().retired ?? 0)
        case 7: return Int32(StressLinks.livePages)
        case 8: return Int32(root?._environment._entryCount ?? 0)
        default: return -1
        }
    }
    return root
}

@_cdecl("gate0_stress_sample")
public func gateStressSample(_ key: Int32) -> Int32 {
    MainActor.assumeIsolated { stressReading(key) }
}
