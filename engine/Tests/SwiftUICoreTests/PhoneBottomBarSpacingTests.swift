import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneBottomBarSpacingTests {
    private func action(_ title: String, in host: TestHost) throws -> CGRect {
        let button = try #require(host.allViews.first {
            $0.accessibility?.label == title && $0.node?.actions.primary != nil
        })
        return button.absoluteFrame
    }

    @Test(arguments: [false, true])
    func groupedSpacerSeparatesActionsAtBothWidths(rtl: Bool) throws {
        var taps: [String] = []
        let host = TestHost(NavigationStack {
            Text("Page").toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Previous") { taps.append("previous") }
                    Spacer()
                    Button("Next") { taps.append("next") }
                }
            }
        }.environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight),
            size: CGSize(width: 375, height: 700), interfaceFamily: .phone)
        for width: CGFloat in [375, 320] {
            host.resize(to: CGSize(width: width, height: 700))
            host.finishAnimations()
            let left = try action(rtl ? "Next" : "Previous", in: host)
            let right = try action(rtl ? "Previous" : "Next", in: host)
            #expect(left.minX == 16 && right.maxX == width - 16)
            #expect(left.maxX < right.minX && left.midY == right.midY)
            #expect(left.width >= 44 && right.width >= 44)
        }
        host.tap("Previous")
        host.tap("Next")
        #expect(taps == ["previous", "next"])
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test(arguments: [false, true])
    func toolbarSpacerExpandsOnlyWhenFlexible(flexible: Bool) throws {
        let host = TestHost(NavigationStack {
            Text("Page").toolbar {
                ToolbarItem(placement: .bottomBar) { Button("Previous") {} }
                ToolbarSpacer(flexible ? .flexible : .fixed, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) { Button("Next") {} }
            }
        }, size: CGSize(width: 320, height: 700), interfaceFamily: .phone)
        let left = try action("Previous", in: host)
        let right = try action("Next", in: host)
        if flexible {
            #expect(left.minX == 16 && right.maxX == 304)
        } else {
            #expect(abs(left.minX + right.maxX - 320) <= 1)
            #expect(right.minX - left.maxX == 24)
        }
    }

    @Test(arguments: [false, true])
    func anEndSpacerAlignsTheActionToTheOppositeEdge(first: Bool) throws {
        let host = TestHost(NavigationStack {
            Text("Page").toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    if first { Spacer() }
                    Button("Next") {}
                    if !first { Spacer() }
                }
            }
        }, size: CGSize(width: 320, height: 700), interfaceFamily: .phone)
        let frame = try action("Next", in: host)
        #expect(first ? frame.maxX == 304 : frame.minX == 16)
    }

    @Test(arguments: [false, true])
    func actionsWithoutSpacersStayCentered(pair: Bool) throws {
        let host = TestHost(NavigationStack {
            Text("Page").toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Previous") {}
                    if pair { Button("Next") {} }
                }
            }
        }, size: CGSize(width: 320, height: 700), interfaceFamily: .phone)
        let first = try action("Previous", in: host)
        let last = try action(pair ? "Next" : "Previous", in: host)
        #expect(abs(first.minX + last.maxX - 320) <= 1)
        if pair { #expect(last.minX - first.maxX == 8) }
    }
}
