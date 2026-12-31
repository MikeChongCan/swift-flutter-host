import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneBarTitleSpacingTests {
    private func action(_ label: String, in host: TestHost) throws -> CGRect {
        let button = try #require(host.allViews.first {
            $0.accessibility?.label == label && $0.node?.actions.primary != nil
        })
        return button.absoluteFrame
    }

    @Test func mediumSheetTitleClearsTheButtonFaceAndRecentersWhenItFits() throws {
        let heading = "Archive selected photos?"
        let screen = Text("Library").sheet(isPresented: .constant(true)) {
            NavigationStack {
                Text("Selection")
                    .navigationTitle(heading)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") {} } }
            }
            .presentationDetents([.medium])
        }
        let host = TestHost(screen, size: CGSize(width: 375, height: 812), interfaceFamily: .phone)
        host.finishAnimations()
        let button = try action("Cancel", in: host)
        let title = try #require(host.view(withText: heading)).absoluteFrame
        #expect(title.minX - button.maxX == 8)
        host.resize(to: CGSize(width: 540, height: 812))
        host.finishAnimations()
        let wider = try #require(host.view(withText: heading)).absoluteFrame
        #expect(wider.midX == 270)
        #expect(wider.width == title.width)
    }

    @Test(arguments: [false, true])
    func longTitleUsesOnlyTheSpaceBetweenTheActions(actions: Bool) throws {
        let heading = "AContinuousHeadingLongerThanTheNavigationBar"
        let host = TestHost(NavigationStack {
            Text("Content")
                .navigationTitle(heading)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if actions {
                        ToolbarItem(placement: .topBarLeading) { Button("Sort", systemImage: "arrow.up.arrow.down") {} }
                        ToolbarItem(placement: .topBarTrailing) { Button("New", systemImage: "plus") {} }
                    }
                }
        }, size: CGSize(width: 320, height: 760), interfaceFamily: .phone)
        let title = try #require(host.view(withText: heading)).absoluteFrame
        #expect(title.midX == 160)
        if actions {
            let left = try action("Sort", in: host)
            let right = try action("New", in: host)
            #expect(title.minX - left.maxX == 8)
            #expect(right.minX - title.maxX == 8)
        } else {
            #expect(title.minX == 16)
        }
    }

    @Test func flexibleSpacerLeavesTitleAndButtonsAtTheirNaturalWidth() throws {
        let host = TestHost(NavigationStack {
            Text("Content").navigationTitle("Art").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem { Button("Sort", systemImage: "arrow.up.arrow.down") {} }
                    ToolbarSpacer(.flexible)
                    ToolbarItem { Button("New", systemImage: "plus") {} }
                }
        }, size: CGSize(width: 390, height: 812), interfaceFamily: .phone)
        let title = try #require(host.view(withText: "Art")).absoluteFrame
        let sort = try action("Sort", in: host)
        let create = try action("New", in: host)
        #expect(sort.minX - title.maxX == 8)
        #expect(title.width == 26)
        #expect(sort.width == 44 && create.width == 44)
        #expect(create.minX - sort.maxX > 100)
    }

    @Test func principalActionKeepsItsFullSlot() throws {
        var pressed = false
        let host = TestHost(NavigationStack {
            Text("Content").navigationTitle("Library").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Sort", systemImage: "arrow.up.arrow.down") {} }
                    ToolbarItem(placement: .principal) { Button("Zoom") { pressed = true } }
                    ToolbarItem(placement: .topBarTrailing) { Button("New", systemImage: "plus") {} }
                }
        }, interfaceFamily: .phone)
        let natural = try action("Zoom", in: host).width
        let left = try action("Sort", in: host)
        let right = try action("New", in: host)
        host.resize(to: CGSize(width: left.maxX + natural + right.width + left.minX, height: 760))
        let zoom = try action("Zoom", in: host)
        #expect(zoom.width == natural)
        #expect(zoom.minX == left.maxX)
        host.tap("Zoom")
        #expect(pressed)
    }
}
