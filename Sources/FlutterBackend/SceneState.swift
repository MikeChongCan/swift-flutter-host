#if os(Android)
import CHost
import Foundation
@_spi(FlutterBackend) import _SwiftUICore

extension Session {
    // Leave room in Android's shared transaction buffer for Flutter and other plugins.
    private static let sceneLimit = 128 * 1024

    func restoreScene(_ scene: Int32) {
        var state = Data(count: Self.sceneLimit)
        let length = state.withUnsafeMutableBytes { buffer in
            sf_restore_scene(scene, buffer.bindMemory(to: UInt8.self).baseAddress, Int32(buffer.count))
        }
        if length < 0 { UnsupportedNotes.shared.add("SceneStorage: cannot restore activity state") }
        if length > 0 { graph.restoreSceneStorage(state.prefix(Int(length))) }
    }

    func saveScene() {
        guard let state = graph.takeSceneStorage(limit: Self.sceneLimit) else { return }
        let saved = state.withUnsafeBytes { buffer in
            sf_save_scene(buffer.bindMemory(to: UInt8.self).baseAddress, Int32(buffer.count))
        }
        if !saved { UnsupportedNotes.shared.add("SceneStorage: cannot save activity state") }
    }
}
#endif
