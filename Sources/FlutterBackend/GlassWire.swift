import Foundation
import _SwiftUICore

/// The receiver needs equality of IDs, without seeing the application's ID values.
struct GlassWireTokens {
    private var next = 1
    private var shapes: [ObjectIdentifier: Int] = [:]
    private var unions: [GlassEffectIdentity: (token: Int, count: Int)] = [:]
    private var nodeUnions: [Int32: GlassEffectIdentity] = [:]

    mutating func shape(_ key: ObjectIdentifier) -> Int {
        if let token = shapes[key] { return token }
        let token = next
        next += 1
        shapes[key] = token
        return token
    }

    mutating func union(_ key: GlassEffectIdentity?, node: Int32) -> Int {
        if let key, nodeUnions[node] == key, let existing = unions[key] { return existing.token }
        remove(node: node)
        guard let key else { return 0 }
        nodeUnions[node] = key
        if let existing = unions[key] {
            unions[key] = (existing.token, existing.count + 1)
            return existing.token
        }
        let token = next
        next += 1
        unions[key] = (token, 1)
        return token
    }

    mutating func remove(node: Int32) {
        guard let key = nodeUnions.removeValue(forKey: node), let existing = unions[key] else { return }
        unions[key] = existing.count == 1 ? nil : (existing.token, existing.count - 1)
    }
}

extension ByteWriter {
    mutating func glass(_ effect: ResolvedGlassEffect, shape: Int, union: Int) {
        path(effect.path)
        f32(effect.pathSize.width)
        f32(effect.pathSize.height)
        u8(effect.variant)
        i32(effect.containerID)
        f32(effect.spacing)
        i32(shape)
        i32(union)
        u8(effect.transition.rawValue | (effect.interactive ? 4 : 0) | (effect.dark ? 8 : 0)
            | (effect.reduceTransparency ? 16 : 0))
        color(effect.tint)
    }
}
