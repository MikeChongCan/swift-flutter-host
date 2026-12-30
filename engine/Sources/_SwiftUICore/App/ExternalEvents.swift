import Foundation

struct ExternalEventConditions: Equatable, Sendable {
    var preferred: Set<String> = []
    var allowed: Set<String> = []

    static func matches(_ conditions: Set<String>, _ identifier: String?) -> Bool {
        if conditions.contains("*") { return true }
        guard let identifier else { return false }
        return conditions.contains { condition in
            !condition.isEmpty && identifier.range(of: condition, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}

@MainActor
final class ExternalEventWindow {
    weak var graph: ViewGraph?
}

private struct ExternalEventWindowKey: EnvironmentKey {
    static let defaultValue: ExternalEventWindow? = nil
}

extension EnvironmentValues {
    var externalEventWindow: ExternalEventWindow? {
        get { self[ExternalEventWindowKey.self] }
        set { self[ExternalEventWindowKey.self] = newValue }
    }
}

extension AppRuntime {
    static var externalEventScenes: [WindowDescription] = []
    package static var openExternalEventScene: (@MainActor (Int, @escaping @MainActor (ViewGraph) -> Void) -> Bool)?

    /// Returns nil when single-window and unconfigured hosts can use normal delivery.
    static func routeExternalEvent(_ identifier: String?, deliver: @escaping @MainActor (ViewGraph) -> Bool) -> Bool? {
        let windows = ViewGraph._live
        let canOpenScene = openExternalEventScene != nil || presentWindow != nil
        guard canOpenScene || windows.count > 1 else { return nil }
        let explicitlyConfigured = windows.contains { $0.windowConfiguration.externalEvents != nil }
            || externalEventScenes.contains { $0.externalEventConditions != nil }
        guard explicitlyConfigured else { return nil }

        if let preferred = windows.first(where: {
            ExternalEventConditions.matches($0.windowConfiguration.externalEvents?.preferred ?? [], identifier)
        }) { return deliver(preferred) }
        if let allowed = windows.first(where: {
            ExternalEventConditions.matches($0.windowConfiguration.externalEvents?.allowed ?? [], identifier)
        }) { return deliver(allowed) }

        let possible = externalEventScenes.indices.filter { index in
            let scene = externalEventScenes[index]
            return scene.role == .main && scene.document == nil && scene.menuBarExtra == nil
                && (scene.valueType == nil || scene.hasDefaultValue)
        }
        guard let index = possible.first(where: {
            ExternalEventConditions.matches(externalEventScenes[$0].externalEventConditions ?? [], identifier)
        }) ?? possible.first(where: { externalEventScenes[$0].externalEventConditions == nil }) else { return false }

        let finish: @MainActor (ViewGraph) -> Void = { graph in
            graph.enqueueAfterUpdate { [weak graph] in
                guard let graph else { return }
                // A newly opened scene still needs to run its onAppear actions.
                graph.enqueueAfterUpdate { [weak graph] in
                    guard let graph else { return }
                    if !deliver(graph) {
                        graph._backend?.reportUnsupported("handlesExternalEvents: no handler in the destination scene", path: ViewPath("Window"))
                    }
                }
            }
        }
        if let openExternalEventScene { return openExternalEventScene(index, finish) }
        var scene = externalEventScenes[index]
        scene.sceneObservers.append(finish)
        return presentWindow?(scene, {}) != nil
    }
}
