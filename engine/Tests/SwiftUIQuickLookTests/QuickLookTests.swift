import Foundation
import SwiftUIHeadless
@testable import SwiftUIQuickLook
import Testing
@testable import _SwiftUICore

/// Only with Objective-C: elsewhere the runner's main actor is not on the first thread.
#if canImport(ObjectiveC)
@MainActor @Suite struct QuickLookTests {
    @Observable @MainActor final class Model {
        var file: URL?
        var log: [URL?] = []
    }

    private struct Screen: View {
        let model: Model
        var body: some View {
            Text("a").quickLookPreview(Binding(get: { model.file }, set: {
                model.file = $0
                model.log.append($0)
            }))
        }
    }

    private let model = Model(), file = URL(fileURLWithPath: "/a.pdf")

    private func phase(_ phase: ScenePhase, _ host: TestHost) {
        host.graph.setEnvironment { $0.scenePhase = phase }
        host.flush()
    }

    @Test func theFileIsOpenUntilTheUserIsBack() {
        let host = TestHost(Screen(model: model))
        phase(.active, host)
        #expect(host.backend.previewedFiles.isEmpty)
        model.file = file
        host.flush()
        #expect(host.backend.previewedFiles == [file] && model.log.isEmpty, "the app may delete the file as soon as it is told that the preview is closed")
        for next in [ScenePhase.inactive, .background] {
            phase(next, host)
            #expect(model.file == file)
        }
        phase(.active, host)
        #expect(model.file == nil && model.log == [nil])
        model.file = file
        host.flush()
        #expect(host.backend.previewedFiles == [file, file], "the same file again")
    }

    @Test func aFileForASceneThatIsNotActiveWaits() {
        let host = TestHost(Screen(model: model))
        phase(.inactive, host)
        model.file = file
        host.flush()
        #expect(host.backend.previewedFiles.isEmpty && model.log.isEmpty)
        phase(.active, host)
        #expect(host.backend.previewedFiles == [file] && model.file == file)
        phase(.inactive, host)
        phase(.active, host)
        #expect(host.backend.previewedFiles == [file] && model.log == [nil])
    }

    @Test func aFileThatNothingOpensIsClosedAtOnce() {
        let host = TestHost(Screen(model: model))
        host.backend.canPreview = false
        model.file = file
        host.flush()
        #expect(host.backend.previewedFiles == [file] && model.file == nil && model.log == [nil])
    }

    @Test func anAppThatClosesItItselfHearsNothing() {
        let host = TestHost(Screen(model: model))
        phase(.active, host)
        model.file = file
        host.flush()
        phase(.inactive, host)
        model.file = nil
        host.flush()
        phase(.active, host)
        #expect(model.log.isEmpty)
    }
}
#endif
