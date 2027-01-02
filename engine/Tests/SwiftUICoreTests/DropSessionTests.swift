import Foundation
import SwiftUIHeadless
import Testing
import UniformTypeIdentifiers
@_spi(FlutterBackend) @testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct DropSessionTests {
    @Test(arguments: [true, false])
    func theSelectionMovesBetweenSectionsOnlyWhenItContainsTheLiftedItem(selected: Bool) throws {
        var inbox = ["One", "Two", "Three"], archived = ["Four"]
        var calls = [[String]]()
        var sourceIDs = [String](), targetIDs = [String]()
        var phases = [DropSession.Phase]()
        var sessions = Set<DropSession.ID>()
        var sourceIndex: Int?
        let host = TestHost(List {
            Section("Inbox") {
                Text("Two").draggable(containerItemID: "Two")
            }
            Section("Archive") {
                Text("Four").dropDestination(for: String.self) { items, session in
                    targetIDs = session.localSession?.draggedItemIDs(for: String.self) ?? []
                    #expect(session.itemsCount == items.count)
                    #expect(session.location == CGPoint(x: 9, y: 8))
                    #expect(session.size.width > 0 && session.size.height > 0)
                    inbox.removeAll { items.contains($0) }
                    archived.insert(contentsOf: items, at: 0)
                }
                .onDropSessionUpdated { phases.append($0.phase); sessions.insert($0.id) }
            }
        }
        .dragContainer(for: String.self, itemID: \.self) { ids in calls.append(ids); return ids }
        .dragContainerSelection(selected ? ["Three", "Two"] : ["One"])
        .dragConfiguration(DragConfiguration(allowMove: true, allowCopy: false))
        .onDragSessionUpdated { session in
            sourceIDs = session.draggedItemIDs(for: String.self)
            sourceIndex = session.draggedItemIndex
        }, interfaceFamily: .phone)
        let origin = try #require(host.allViews.first { $0.node?.actions.dragItem != nil }?.node)
        let target = try #require(host.allViews.first { $0.node?.actions.drop != nil }?.node)
        let drag = try #require(DragInteraction(source: origin, location: .zero))
        let expected = selected ? ["Three", "Two"] : ["Two"]
        #expect(!drag.allowsExport)
        #expect(drag.providers.count == expected.count)
        #expect(drag.hover(target, at: CGPoint(x: 1, y: 2)))
        #expect(drag.hover(target, at: CGPoint(x: 3, y: 4)))
        #expect(drag.drop(target, at: CGPoint(x: 9, y: 8)))
        #expect(!drag.drop(target, at: .zero))
        #expect(calls == [expected])
        #expect(sourceIDs == expected && targetIDs == expected)
        #expect(sourceIndex == (selected ? 1 : 0))
        #expect(archived == expected + ["Four"])
        #expect(inbox == (selected ? ["One"] : ["One", "Three"]))
        #expect(sessions.count == 1)
        #expect(phases == [.entering, .active, .active, .active, .ended(.move), .dataTransferCompleted])
    }

    @Test func turningOffADestinationDuringADragRejectsRelease() throws {
        struct Target: View {
            @State var enabled = true
            var body: some View {
                VStack {
                    Button("Disable") { enabled = false }
                    Text("Target").dropDestination(for: String.self, isEnabled: enabled) { _, _ in
                        Issue.record("A disabled destination took a drop")
                    }
                }
            }
        }
        let host = TestHost(Target(), interfaceFamily: .phone)
        let target = try #require(host.allViews.first { $0.node?.actions.drop != nil }?.node)
        let drag = DragInteraction(external: [NSItemProvider(object: "Value" as NSString)])
        #expect(drag.hover(target, at: .zero))
        host.tap("Disable")
        #expect(!drag.hover(target, at: .zero))
        drag.cancel()
    }

    private final class Delegate: DropDelegate {
        var accept = false
        var operation = DropOperation.forbidden
        var events = [String]()
        func validateDrop(info: DropInfo) -> Bool {
            info.hasItemsConforming(to: [.text]) && accept
        }
        func dropEntered(info: DropInfo) {
            events.append("enter \(info.itemProviders(for: [.plainText]).count)")
        }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            events.append("over \(Int(info.location.x))")
            return DropProposal(operation: operation)
        }
        func dropExited(info: DropInfo) { events.append("exit \(Int(info.location.x))") }
        func performDrop(info: DropInfo) -> Bool { events.append("perform"); return true }
    }

    @Test func proposalsAndTargetChangesUseTheActiveProvidersAndLocalPosition() throws {
        let delegate = Delegate()
        let host = TestHost(Text("Here").onDrop(of: [.text], delegate: delegate))
        let target = try #require(host.allViews.first { $0.node?.actions.drop != nil }?.node)
        let drag = DragInteraction(external: ["First", "Second"].map { NSItemProvider(object: $0 as NSString) })
        #expect(!drag.hover(target, at: .zero))
        #expect(delegate.events.isEmpty)
        delegate.accept = true
        #expect(!drag.hover(target, at: CGPoint(x: 10, y: 5)))
        #expect(!drag.hover(nil, at: .zero))
        delegate.operation = .copy
        #expect(drag.hover(target, at: CGPoint(x: 11, y: 6)))
        delegate.operation = .move
        #expect(!drag.drop(target, at: CGPoint(x: 15, y: 6)))
        #expect(delegate.events == ["enter 2", "over 10", "exit 10", "enter 2", "over 11", "over 15", "exit 15"])
        #expect(DragSessions.items.isEmpty)
    }

    @Test func aPreviewIsMountedForTheGestureAndReleasedOnCancel() throws {
        var built = 0
        let host = TestHost(Text("Source")
            .onDrag { built += 1; return NSItemProvider(object: "Item" as NSString) }
            preview: { Text("Lifted") }, interfaceFamily: .phone)
        let source = try #require(host.allViews.first { $0.node?.actions.dragItem != nil }?.node)
        #expect(!host.texts.contains("Lifted"))
        let drag = try #require(DragInteraction(source: source, location: .zero))
        host.flush()
        #expect(host.texts.contains("Lifted"))
        #expect(host.allViews.contains { $0.node?.actions.isDragPreview == true })
        drag.cancel()
        host.flush()
        #expect(!host.texts.contains("Lifted"))
        #expect(built == 1)
    }
}

extension DropSessionTests {
    @Test func localCopyAndMoveCanBeEnabledWithoutExport() throws {
        final class Policy: DropDelegate {
            func dropUpdated(info: DropInfo) -> DropProposal? {
                DropProposal(withinApplication: .move, outsideApplication: .forbidden)
            }
            func performDrop(info: DropInfo) -> Bool { true }
        }
        var policy = DragConfiguration(operationsWithinApp: .init(allowMove: true), operationsOutsideApp: .init(allowCopy: false))
        #expect(policy.localOperations == [.copy, .move])
        #expect(policy.operationsWithinApp == .init(allowMove: true))
        #expect(policy.operationsOutsideApp == .init(allowCopy: false))
        #expect(policy.debugDescription.contains("externalCopy: false"))
        let host = TestHost(VStack {
            Text("Drag").draggable("Item").dragConfiguration(policy)
            Text("Target").onDrop(of: [.text], delegate: Policy())
        }, interfaceFamily: .phone)
        let source = try #require(host.allViews.first { $0.node?.actions.dragItem != nil }?.node)
        let target = try #require(host.allViews.first { $0.node?.actions.drop != nil }?.node)
        let local = try #require(DragInteraction(source: source, location: .zero))
        #expect(!local.allowsExport)
        #expect(local.hover(target, at: .zero))
        #expect(local.operation == .move)
        local.cancel()
        let external = DragInteraction(external: [NSItemProvider(object: "Card" as NSString)])
        #expect(!external.hover(target, at: .zero))
        #expect(external.operation == .forbidden)
        external.cancel()
        policy.operationsWithinApp = .init(allowMove: false)
        #expect(policy.localOperations == .copy)
        #expect(DropProposal(operation: .copy).debugDescription.contains("external: copy"))
        #expect(DragSession.Phase.ending(.move).description == "ending(move)")
        #expect(DropSession.Phase.ended(.copy).description == "ended(copy)")
        #expect(DragSession.ID().debugDescription != DragSession.ID().debugDescription)
        #expect(DropSession.ID().description != DropSession.ID().description)
    }
}
