import Foundation

/// A key is shared by views in the same scene, even while a view is absent.
@propertyWrapper
public struct SceneStorage<Value>: DynamicProperty {
    let key: String
    let defaultValue: Value
    private var entry: SceneEntry<Value>?

    public init(wrappedValue: Value, _ key: String) {
        self.key = key
        defaultValue = wrappedValue
    }

    public init(_ key: String) where Value: ExpressibleByNilLiteral {
        self.init(wrappedValue: nil, key)
    }

    public var wrappedValue: Value {
        get {
            guard let entry, entry.owner != nil else { return defaultValue }
            return entry.location.get()
        }
        nonmutating set { entry?.set(newValue) }
    }

    public var projectedValue: Binding<Value> {
        let current = self
        return Binding(get: { current.wrappedValue }, set: { current.wrappedValue = $0 })
    }
}

extension SceneStorage: _DynamicPropertyInstallable {
    mutating func _install(slot: inout AnyObject?, context: DynamicPropertyContext) {
        if let existing = slot as? SceneEntry<Value>, existing.key == key {
            entry = existing
            return
        }
        let current = context.host.sceneValues.entry(key, defaultValue, in: context.host.rootSubgraph)
        slot = current
        entry = current
    }
}

extension SceneStorage: _GraphComparable {
    public nonisolated static func _isIdentical(_ lhs: SceneStorage, _ rhs: SceneStorage) -> Bool { lhs.key == rhs.key }
}

@MainActor private protocol StoredSceneEntry: AnyObject {
    func restore(_ bytes: Data)
    func close()
}

@MainActor private final class SceneEntry<Value>: StoredSceneEntry {
    let key: String
    let location: StoredLocation<Value>
    weak var owner: SceneValues?

    init(_ key: String, _ initial: Value, _ graph: Subgraph, _ owner: SceneValues) {
        self.key = key
        location = StoredLocation(attribute: Attribute(graph, value: initial))
        self.owner = owner
    }

    func restore(_ bytes: Data) {
        guard let type = Value.self as? any Decodable.Type else { return }
        do {
            let restored = try JSONDecoder().decode(type, from: bytes)
            guard let value = restored as? Value else { throw CocoaError(.coderReadCorrupt) }
            location.set(value, transaction: Transaction())
        } catch {
            UnsupportedNotes.shared.add("SceneStorage: saved value has a different type or is damaged")
        }
    }

    func set(_ value: Value) {
        guard let owner else { return }
        location.set(value, transaction: Transaction.current)
        guard let stored = value as? any Encodable, Value.self is any Decodable.Type,
              let bytes = try? JSONEncoder().encode(stored) else {
            owner.change(key, to: nil)
            UnsupportedNotes.shared.add("SceneStorage: value cannot be encoded for restoration")
            return
        }
        owner.change(key, to: bytes)
    }

    func close() { owner = nil }
}

@MainActor final class SceneValues {
    private(set) var restored = false
    private var entries = [String: any StoredSceneEntry]()
    private var saved = [String: Data]()
    private var dirty = false

    private struct Snapshot: Codable {
        let version: Int
        let values: [String: Data]
    }

    fileprivate func entry<V>(_ key: String, _ initial: V, in graph: Subgraph) -> SceneEntry<V> {
        if let entry = entries[key] as? SceneEntry<V> { return entry }
        if let other = entries[key] {
            other.close()
            UnsupportedNotes.shared.add("SceneStorage: conflicting types for one key")
        }
        let entry = SceneEntry(key, initial, graph, self)
        if let bytes = saved[key] { entry.restore(bytes) }
        entries[key] = entry
        return entry
    }

    fileprivate func change(_ key: String, to data: Data?) {
        guard data != saved[key] else { return }
        saved[key] = data
        dirty = true
    }

    func restore(_ data: Data) {
        // The activity can be recreated even if the app never wrote a scene value.
        restored = true
        if data.isEmpty { return }
        guard let state = try? PropertyListDecoder().decode(Snapshot.self, from: data), state.version == 1 else {
            UnsupportedNotes.shared.add("SceneStorage: unrecognized saved state")
            return
        }
        saved = state.values
        for (key, item) in entries {
            if let bytes = saved[key] { item.restore(bytes) }
        }
    }

    func takeChanges(limit: Int) -> Data? {
        guard dirty else { return nil }
        dirty = false
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let bytes = try? encoder.encode(Snapshot(version: 1, values: saved)), bytes.count <= limit else {
            // Remove the old snapshot rather than restoring stale values.
            UnsupportedNotes.shared.add("SceneStorage: saved state exceeds the activity size limit")
            return Data()
        }
        return bytes
    }

    func close() {
        for item in entries.values { item.close() }
        entries.removeAll()
    }
}

extension ViewGraph {
    @_spi(FlutterBackend) public var hasRestoredScene: Bool { sceneValues.restored }
    @_spi(FlutterBackend) public func restoreSceneStorage(_ bytes: Data) { sceneValues.restore(bytes) }
    @_spi(FlutterBackend) public func takeSceneStorage(limit: Int) -> Data? { sceneValues.takeChanges(limit: limit) }
}
