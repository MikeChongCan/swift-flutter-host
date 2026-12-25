import Foundation

// APIs that the engine takes but does not carry out. They say so: `RenderBackend.reportUnsupported`. Those that need an event from the host
// say that too, and a backend whose host does not send it reports them: `RenderBackend.usesHostEvent`.

/// Gives the view back unchanged and reports the API while the view is there and uses it.
struct _UnsupportedModifier: ViewModifier {
    /// Nil: used with a value that asks for nothing that is missing.
    let name: String?
    /// The engine does its part, the host must send the event.
    var isHostEvent = false
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        observe(modifier.attribute, host: inputs.host, subgraph: inputs.subgraph, depth: inputs.depth, path: inputs.path)
        return body(inputs)
    }

    /// Once for a group of views, which stays the same list.
    static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs, body: @escaping @MainActor (_ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        observe(modifier.attribute, host: inputs.host, subgraph: inputs.subgraph, depth: inputs.depth, path: inputs.path)
        return body(inputs)
    }

    private static func observe(_ source: Attribute<Self>, host: ViewGraph, subgraph: Subgraph, depth: Int, path: ViewPath) {
        let observer = Attribute<String?>(subgraph, isEqual: { $0 == $1 }) { source.value.name }
        let isHostEvent = AnyAttribute.withoutDependencies { source.value.isHostEvent }
        observer.order = depth
        observer.onChange = { [weak host] name in
            guard let name, let backend = host?.renderer.backend else { return }
            if isHostEvent { backend.usesHostEvent(name, path: path) } else { backend.reportUnsupported(name, path: path) }
        }
        observer.isEager = true
    }
}

extension View {
    /// For the body of a modifier that is not carried out. `isUsed`: false if the value asks for what happens anyway.
    func _unsupported(_ isUsed: Bool = true, _ function: String = #function) -> some View {
        modifier(_UnsupportedModifier(name: isUsed ? _apiName(function) : nil))
    }

    /// For the body of a modifier that waits for an event of the host.
    func _needsHostEvent(_ function: String = #function) -> some View {
        modifier(_UnsupportedModifier(name: _apiName(function), isHostEvent: true))
    }
}

/// The same for what is not a view, so nothing tells when it is shown: noted when the app calls it, and taken by the backend.
func _noteUnsupported<Value>(_ value: Value, _ isUsed: Bool = true, _ function: String = #function) -> Value {
    if isUsed { UnsupportedNotes.shared.add(_apiName(function)) }
    return value
}

/// "blur(radius:opaque:)" is reported as "blur".
private func _apiName(_ function: String) -> String { String(function.prefix { $0 != "(" }) }

public final class UnsupportedNotes: @unchecked Sendable {
    public static let shared = UnsupportedNotes()
    private let lock = NSLock()
    private var names: Set<String> = []
    public func add(_ name: String) { lock.withLock { _ = names.insert(name) } }
    /// What was used since the last call.
    public func take() -> [String] { lock.withLock { defer { names.removeAll() }; return names.sorted() } }
}
