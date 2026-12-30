import Foundation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor
struct ToolbarOverflowTests {
    @Test func relativePrioritiesStayBetweenSystemPriorities() {
        typealias Priority = ToolbarItemVisibilityPriority
        let aboveLow = Priority(higherThan: .low)
        let belowDefault = Priority(lowerThan: .automatic)
        let aboveDefault = Priority(higherThan: .automatic)
        let belowHigh = Priority(lowerThan: .high)
        #expect(Priority.low < aboveLow && aboveLow < belowDefault && belowDefault < .automatic)
        #expect(Priority.automatic < aboveDefault && aboveDefault < belowHigh && belowHigh < .high)
        #expect(Priority(higherThan: .high) > .high)
        #expect(Priority(lowerThan: .low) < .low)
        #expect(Priority(higherThan: aboveLow) > aboveLow)
        #expect(Priority(higherThan: belowDefault) < .automatic)
        #expect(Priority(lowerThan: aboveDefault) > .automatic)
        #expect(Priority(higherThan: .low) == aboveLow)
    }

    @Test(arguments: [LayoutDirection.leftToRight, .rightToLeft])
    func phoneMovesLowPriorityBeforeOtherActionsAndKeepsExplicitMenuOrder(direction: LayoutDirection) throws {
        var actions: [String] = []
        let host = TestHost(NavigationStack {
            Text("Library content")
                .navigationTitle("Files")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Archive", systemImage: "archivebox") { actions.append("Archive") }
                    }
                    .visibilityPriority(.low)
                    ToolbarItem {
                        Button("Rename", systemImage: "pencil") { actions.append("Rename") }
                    }
                    ToolbarItem {
                        Button("Share", systemImage: "square.and.arrow.up") { actions.append("Share") }
                    }
                    .visibilityPriority(.high)
                    ToolbarItem(placement: .primaryAction) {
                        Button("Done", systemImage: "checkmark") { actions.append("Done") }
                    }
                    ToolbarOverflowMenu {
                        Button("Sort") { actions.append("Sort") }
                        Button("Select") { actions.append("Select") }
                    }
                }
        }.environment(\.layoutDirection, direction), size: CGSize(width: 480, height: 640), interfaceFamily: .phone)

        let wide = availableActions(in: host)
        #expect(Set(["Archive", "Rename", "Share", "Done", "More"]).isSubset(of: wide))
        func center(_ label: String) throws -> CGFloat {
            let button = try #require(host.allViews.first { $0.accessibility?.label == label && $0.node?.actions.primary != nil })
            return button.absoluteFrame.midX
        }
        let leading = try center("Archive"), trailing = try center("More")
        #expect(direction == .leftToRight ? leading < trailing : leading > trailing)
        host.resize(to: CGSize(width: 284, height: 640))
        let narrow = availableActions(in: host)
        #expect(!narrow.contains("Archive"))
        #expect(Set(["Rename", "Share", "Done", "More"]).isSubset(of: narrow))

        try press("More", in: host)
        let menu = host.texts.filter { ["Sort", "Select", "Archive", "Rename"].contains($0) }
        #expect(menu == ["Sort", "Select", "Archive"])
        try #require(menu.contains("Archive"))
        host.tap("Archive")
        host.finishAnimations()
        #expect(actions == ["Archive"])

        host.resize(to: CGSize(width: 480, height: 640))
        let restored = availableActions(in: host)
        #expect(restored.contains("Archive"))
        try press("Done", in: host)
        #expect(actions == ["Archive", "Done"])
    }

    @Test func phoneShowsAutomaticMoreOnlyWhenAnActionMoves() throws {
        var archived = false
        let host = TestHost(NavigationStack {
            Text("Library content")
                .navigationTitle("Files")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem {
                        Button("Archive this folder") { archived = true }
                    }
                    .visibilityPriority(.low)
                    ToolbarItem(placement: .primaryAction) {
                        Button("Done", systemImage: "checkmark") {}
                    }
                }
        }, size: CGSize(width: 480, height: 640), interfaceFamily: .phone)

        let wide = availableActions(in: host)
        #expect(!wide.contains("More"))
        #expect(wide.contains("Archive this folder"))
        host.resize(to: CGSize(width: 192, height: 640))
        let narrow = availableActions(in: host)
        #expect(!narrow.contains("Archive this folder"))
        #expect(narrow.contains("Done"))
        try press("More", in: host)
        let menu = host.texts
        try #require(menu.contains("Archive this folder"))
        host.tap("Archive this folder")
        host.finishAnimations()
        #expect(archived)

        try press("More", in: host)
        host.resize(to: CGSize(width: 480, height: 640))
        host.finishAnimations()
        let restored = availableActions(in: host)
        let archiveLabels = host.texts.filter { $0 == "Archive this folder" }.count
        #expect(!restored.contains("More"))
        #expect(restored.contains("Archive this folder"))
        #expect(archiveLabels == 1)
    }

    private func availableActions(in host: TestHost) -> Set<String> {
        Set(host.allViews.compactMap { $0.node?.actions.primary != nil ? $0.accessibility?.label : nil })
    }

    private func press(_ label: String, in host: TestHost) throws {
        let control = host.allViews.first { $0.accessibility?.label == label && $0.node?.actions.primary != nil }
        let target = try #require(control)
        target.node?.actions.primary?()
        host.flush()
    }
}
