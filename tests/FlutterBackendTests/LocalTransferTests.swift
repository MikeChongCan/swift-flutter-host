import CoreTransferable
import Foundation
import Testing
@testable import FlutterBackend
@testable import _SwiftUICore

private struct DragRecord: Identifiable, Transferable {
    let id: Int

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { item in
            Data(String(item.id).utf8)
        }
    }
}

private struct ReorderRecord: Identifiable { let id: Int }

extension SessionTests {
    private func dragEvent(_ session: Session, _ phase: Double, _ node: Int32, x: Double = 0, y: Double = 0) {
        session.graph.graph.handlingEvent {
            session.transfer.event(session: session, node: node, phase: phase, x: x, y: y, text: "selection")
        }
    }

    @Test func aContainerDragsItsSelectedItemsOnceAndReportsTheNegotiatedMove() throws {
        let namespace = Namespace.ID(value: 1)
        var selection = [1]
        var requested: [[Int]] = [], received: [Int] = []
        var dragPhases: [DragSession.Phase] = [], sessions: [DropSession] = []
        var transferredIDs: [Int] = []
        var actionSession: DropSession?
        let host = session(VStack {
            Text("Source")
                .draggable(containerItemID: 1, containerNamespace: namespace)
                .dragContainer(for: DragRecord.self, in: namespace) { ids in
                    requested.append(ids)
                    return ids.map { DragRecord(id: $0) }
                }
                .dragContainerSelection(selection, containerNamespace: namespace)
                .dragConfiguration(.init(allowMove: true, allowCopy: false))
                .onDragSessionUpdated {
                    dragPhases.append($0.phase)
                    if $0.phase == .ended(.move) { transferredIDs = $0.draggedItemIDs(for: Int.self) }
                }

            Text("Target").dropDestination(for: DragRecord.self) { items, session in
                received = items.map(\.id)
                actionSession = session
            }
            .dropConfiguration { _ in
                var rules = DropConfiguration(operation: .move)
                rules.acceptedItemCount = 1
                return rules
            }
            .onDropSessionUpdated { sessions.append($0) }
        })
        let batch = frame(host, 100)
        let source = try #require(batch.transfers.first { $0.value == 1 }?.key)
        let target = try #require(batch.transfers.first { $0.value == 2 }?.key)
        #expect(requested.isEmpty)
        selection = [2, 1, 2]
        dragEvent(host, 0, source)
        let started = host.transfer.takeAnswer()
        #expect(started)
        selection = [1]
        dragEvent(host, 7, source, x: 4, y: 5)
        dragEvent(host, 1, target, x: 4, y: 5)
        let entered = host.transfer.takeAnswer()
        #expect(entered)
        dragEvent(host, 7, source, x: 0, y: 0)
        dragEvent(host, 1, 0, x: 0, y: 0)
        let outside = host.transfer.takeAnswer()
        #expect(!outside)
        dragEvent(host, 7, source, x: 6, y: 7)
        dragEvent(host, 1, target, x: 6, y: 7)
        let reentered = host.transfer.takeAnswer()
        #expect(reentered)
        dragEvent(host, 2, target, x: 8, y: 9)

        #expect(requested == [[2, 1]])
        #expect(received == [2])
        #expect(transferredIDs == [2])
        #expect(actionSession?.location == CGPoint(x: 8, y: 9))
        #expect(actionSession?.size == batch.frames[target])
        #expect(actionSession?.suggestedOperations == [.move])
        #expect(actionSession?.localSession?.draggedItemIDs(for: Int.self) == [2, 1])
        #expect(actionSession?.itemsCount == 2)
        #expect(Set(sessions.map(\.id)).count == 1)
        #expect(sessions.map(\.phase) == [.entering, .active, .exiting, .entering, .active, .active, .ended(.move), .dataTransferCompleted])
        #expect(dragPhases == [.initial, .active, .active, .active, .ending(.move), .ended(.move), .dataTransferCompleted])
    }

    @Test func aDisabledDestinationAndUnavailableOperationDeliverNothing() throws {
        var started = 0, dropped = 0, phases: [DragSession.Phase] = []
        let host = session(VStack {
            Text("Source").draggable(DragRecord.self, id: \.id) {
                started += 1
                return DragRecord(id: 4)
            }.onDragSessionUpdated { phases.append($0.phase) }

            Text("Disabled").dropDestination(for: DragRecord.self, isEnabled: false) { _, _ in
                dropped += 1
            }
            Text("Move only").dropDestination(for: DragRecord.self) { _, _ in
                dropped += 1
            }.dropConfiguration { _ in .init(operation: .move) }
        })
        let batch = frame(host, 100)
        let source = try #require(batch.transfers.first { $0.value == 1 }?.key)
        let targets = batch.transfers.filter { $0.value == 2 }.keys
        #expect(targets.count == 2)
        for target in targets {
            dragEvent(host, 0, source)
            let started = host.transfer.takeAnswer()
            #expect(started)
            dragEvent(host, 7, source, x: 1, y: 2)
            dragEvent(host, 1, target, x: 1, y: 2)
            let acceptedLocation = host.transfer.takeAnswer()
            #expect(!acceptedLocation)
            dragEvent(host, 2, target, x: 1, y: 2)
            let acceptedDrop = host.transfer.takeAnswer()
            #expect(!acceptedDrop)
        }
        #expect(started == 2)
        #expect(dropped == 0)
        #expect(phases.filter { $0 == .ended(.cancel) }.count == 2)
    }

    @Test func onlyEnabledButtonsSpringLoadDuringAnActiveDrag() throws {
        var activated: [String] = []
        let host = session(VStack {
            Text("Source").itemProvider { NSItemProvider(object: "item" as NSString) }
                .accessibilityDragPoint(.leading, description: "Item", isEnabled: true)
            Button("Open") { activated.append("open") }
                .springLoadingBehavior(.enabled)
            Button("Close") { activated.append("close") }
                .springLoadingBehavior(.disabled)
            Text("Target").accessibilityDropPoint(.bottomTrailing, description: "Folder", isEnabled: true)
                .dropDestination(for: String.self) { _, _ in }
        })
        let batch = frame(host, 100)
        let source = try #require(batch.transfers.first { $0.value == 1 }?.key)
        #expect(batch.dragPoints.values.first?.0 == CGPoint(x: 0, y: 0.5))
        #expect(batch.dragPoints.values.first?.1 == "Item")
        #expect(batch.dropPoints.values.first?.0 == CGPoint(x: 1, y: 1))
        #expect(batch.dropPoints.values.first?.1 == "Folder")
        for button in batch.buttons {
            dragEvent(host, 10, button)
        }
        #expect(activated.isEmpty)
        dragEvent(host, 0, source)
        let started = host.transfer.takeAnswer()
        #expect(started)
        for button in batch.buttons {
            dragEvent(host, 10, button)
        }
        #expect(activated == ["open"])
    }

    @Test func reorderingPreviewsAPositionAndReportsTheCollectionAndInsertionAnchor() throws {
        typealias Change = ReorderDifference<Int, String>
        var changes: [Change] = []
        let first = [1, 2].map { ReorderRecord(id: $0) }
        let second = [3, 4].map { ReorderRecord(id: $0) }
        let host = session(VStack {
            ForEach(first) { item in Text("\(item.id)").frame(width: 100, height: 40) }
                .reorderable(collectionID: "First")
            ForEach(second) { item in Text("\(item.id)").frame(width: 100, height: 40) }
                .reorderable(collectionID: "Second")
        }
        .reorderContainer(for: ReorderRecord.self, in: String.self) { changes.append($0) }
        .dragContainerSelection([2, 1]))
        let batch = frame(host, 100)
        func transfer(around text: String, withRole role: UInt8) -> Int32? {
            guard let label = batch.texts.first(where: { $0.value == text })?.key else { return nil }
            var ancestor = host.backend.node(label)
            while let node = ancestor {
                if let handle = node.handle as? SceneNode, batch.transfers[handle.id] == role { return handle.id }
                ancestor = node.parent
            }
            return nil
        }
        let source = try #require(transfer(around: "1", withRole: 1))
        #expect(batch.transfers.values.filter { $0 == 2 }.count == 4)
        let target = try #require(transfer(around: "3", withRole: 2))
        dragEvent(host, 0, source)
        let started = host.transfer.takeAnswer()
        #expect(started)
        dragEvent(host, 7, source, x: 20, y: 30)
        dragEvent(host, 1, target, x: 20, y: 30)
        let acceptedLocation = host.transfer.takeAnswer()
        #expect(acceptedLocation)
        let marker = frame(host, 101)
        #expect(marker.frames.values.contains { $0.width == 100 && $0.height == 2 })
        #expect(changes.isEmpty)
        dragEvent(host, 2, target, x: 20, y: 30)
        let acceptedDrop = host.transfer.takeAnswer()
        #expect(acceptedDrop)
        #expect(changes.map(\.sources) == [[2, 1]])
        #expect(changes.map(\.destination) == [.init(position: .before(4), collectionID: "Second")])
    }
}
