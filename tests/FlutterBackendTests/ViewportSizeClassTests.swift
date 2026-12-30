import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

@MainActor
struct ViewportSizeClassTests {
    @Test func derivesSizeClassesOnAttachAndResize() {
        let cover = CGSize(width: 344, height: 780)
        let session = Session(id: 1, measurer: FixedText(), size: cover, pixelRatio: 2, time: 0, phase: .active) {
            ViewGraph(rootView: Color.clear, backend: $0)
        }
        defer { session.tearDown() }
        func expect(_ horizontal: UserInterfaceSizeClass, _ vertical: UserInterfaceSizeClass) {
            #expect(session.graph._environment.horizontalSizeClass == horizontal)
            #expect(session.graph._environment.verticalSizeClass == vertical)
        }
        expect(.compact, .regular)
        session.frame(time: 1, size: CGSize(width: 700, height: 780), pixelRatio: 2)
        expect(.regular, .regular)
        session.frame(time: 2, size: CGSize(width: 740, height: 375), pixelRatio: 2)
        expect(.regular, .compact)
        session.frame(time: 3, size: CGSize(width: 375, height: 768), pixelRatio: 2)
        expect(.compact, .regular)
        session.frame(time: 4, size: cover, pixelRatio: 2)
        expect(.compact, .regular)
    }
}
