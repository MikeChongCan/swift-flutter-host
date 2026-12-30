import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct SheetNavigationBarTests {
    /// A single medium detent lets the user scroll without expanding the sheet.
    @Test func floatingSheetCoversScrolledRowsBehindTheTitle() throws {
        let host = TestHost(Text("Parent").sheet(isPresented: .constant(true)) {
            NavigationStack {
                Form {
                    ForEach(0..<30) { index in Text("Line \(index)") }
                }
                .navigationTitle("Choices")
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium])
        }, size: CGSize(width: 390, height: 800), interfaceFamily: .phone)
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        #expect(sheet.node?.actions.sheetDrag?.glassRadius != nil)
        let title = try #require(host.view(withText: "Choices")).absoluteFrame
        let center = CGPoint(x: title.midX, y: title.midY)
        let ground = _PhoneNavigationLevel.sheetBackground.resolve(in: EnvironmentValues())

        func hasBacking() -> Bool {
            sheet.allDescendants.contains { view in
                guard view.frame.width > 300, view.frame.height < 100,
                      view.absoluteFrame.contains(center), case .shape(let shape) = view.content else { return false }
                return shape.fill == ground
            }
        }

        #expect(!hasBacking())
        host.scroll(to: CGPoint(x: 0, y: 100))
        #expect(hasBacking())
        #expect(host.view(withText: "Choices")?.absoluteFrame == title)
        host.scroll(to: .zero)
        #expect(!hasBacking())
    }
}
