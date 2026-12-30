import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneSheetScrollBackgroundTests {
    @Test(arguments: [PresentationDetent.large, .medium], [CGFloat(390), 1280])
    func sheetShowsItsScrollColorAtTheLargeTitleEdge(detent: PresentationDetent, width: CGFloat) throws {
        let screen = Text("Window").sheet(isPresented: .constant(true)) {
            NavigationStack {
                ScrollView {
                    Text("North").frame(maxWidth: .infinity, minHeight: 1400, alignment: .top)
                }
                .background(Color.black)
                .navigationTitle("Gallery")
                .navigationBarTitleDisplayMode(.large)
                .safeAreaInset(edge: .bottom) { Color.yellow.frame(height: 32) }
            }
            .presentationDetents([detent])
        }
        let host = TestHost(size: CGSize(width: width, height: 830), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: screen, backend: backend)
            graph.setEnvironment { environment in
                environment.colorScheme = .dark
                environment.horizontalSizeClass = width == 390 ? .compact : .regular
            }
            return graph
        }
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        let glass = detent == .medium
        #expect((sheet.node?.actions.sheetDrag?.glassRadius != nil) == glass)
        let title = try #require(host.view(withText: "Gallery")).absoluteFrame
        let row = try #require(host.view(withText: "North")).absoluteFrame
        var colors = EnvironmentValues()
        colors.colorScheme = .dark
        let page = Color.black.resolve(in: colors)
        let bar = _PhoneNavigationLevel.sheetBackground.resolve(in: colors)
        #expect(page != bar)

        // Restrict the sample to this sheet. A full-width fill on the
        // presenting window would otherwise satisfy a missing background.
        func fill(at y: CGFloat) -> Color.Resolved? {
            let point = CGPoint(x: title.midX, y: y)
            for view in sheet.allDescendants.reversed() where view.absoluteFrame.contains(point) {
                if case .shape(let shape) = view.content, let color = shape.fill, color.opacity > 0 {
                    return color
                }
            }
            return nil
        }

        #expect(fill(at: row.midY) == page)
        #expect(fill(at: title.midY) == page)
        let offset = PhoneMetrics.inlineBarGap / 2
        host.scroll(to: CGPoint(x: 0, y: offset))
        let partial = glass ? _PhoneNavigationLevel.sheetBackground.opacity(0.5).resolve(in: colors) : bar
        #expect(fill(at: title.midY - offset) == partial)
        host.scroll(to: CGPoint(x: 0, y: 24))
        #expect(fill(at: title.midY - 24) == bar)
        host.scroll(to: .zero)
        #expect(fill(at: title.midY) == page)
        #expect(host.view(withText: "North")?.absoluteFrame == row)
        #expect(!host.graph.needsUpdate)
    }
}
