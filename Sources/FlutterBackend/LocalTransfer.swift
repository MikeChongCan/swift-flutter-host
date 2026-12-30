import Foundation
@_spi(FlutterBackend) import _SwiftUICore
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Keeps data and destination lifecycle in Swift. Dart sends hit-tested positions only.
@MainActor
final class FlutterLocalTransfer {
    private struct Target {
        let id: Int32
        var destination: LocalDropDestination
        var session: DropSession
        var configuration: DropConfiguration
        let targeted: (@MainActor (Bool) -> Void)?
    }

    private var sourceID: Int32?
    private var payload: LocalDragPayload?
    private var target: Target?
    var answered = false

    func start(_ id: Int32, backend: FlutterBackend) -> Bool {
        cancel()
        guard let source = enabledNode(id, in: backend), let data = source.actions.localDrag?() else { return false }
        sourceID = id
        payload = data
        data.report(.initial)
        return true
    }

    func move(from source: Int32, to id: Int32, location: CGPoint, backend: FlutterBackend) -> Bool {
        guard sourceID == source else { return false }
        updateTarget(id, location: location, backend: backend)
        payload?.report(.active)
        guard let target, let payload else { return false }
        return allows(target.configuration, payload: payload, id: id, backend: backend)
    }

    func drop(from id: Int32, onto destination: Int32, location: CGPoint, backend: FlutterBackend) -> Bool {
        guard sourceID == id, let payload else { return false }
        updateTarget(destination, location: location, backend: backend)
        guard let target, allows(target.configuration, payload: payload, id: destination, backend: backend) else {
            cancel()
            return false
        }
        self.target = nil
        self.payload = nil
        sourceID = nil
        withLegacyDropData(payload, location: location) { target.targeted?(false) }
        let operation = target.configuration.operation
        let acceptedPayload = payload.accepted(by: target.configuration)
        var session = target.session
        session.phase = .ended(operation)
        acceptedPayload.report(.ending(operation))
        target.destination.perform(payload: acceptedPayload, session: session) { accepted in
            let result = accepted ? operation : .cancel
            session.phase = .ended(result)
            target.destination.report(session)
            (accepted ? acceptedPayload : payload).report(.ended(result))
            if accepted {
                session.phase = .dataTransferCompleted
                target.destination.report(session)
                acceptedPayload.report(.dataTransferCompleted)
            }
        }
        return true
    }

    func springLoad(_ id: Int32, from source: Int32, backend: FlutterBackend) {
        guard sourceID == source, let node = enabledNode(id, in: backend),
              node.actions.canSpringLoad?() == true else { return }
        node.actions.primary?()
    }

    func cancel(source: Int32? = nil) {
        guard source == nil || sourceID == source else { return }
        let finishing = target
        leaveTarget()
        let data = payload
        sourceID = nil
        payload = nil
        if let finishing {
            var session = finishing.session
            session.phase = .ended(.cancel)
            finishing.destination.report(session)
        }
        data?.report(.ended(.cancel))
    }

    private func updateTarget(_ id: Int32, location: CGPoint, backend: FlutterBackend) {
        guard let payload else { return }
        guard let node = enabledNode(id, in: backend), let destination = node.actions.localDrop?(),
              destination.accepts(payload) else {
            leaveTarget()
            return
        }
        let entering = target?.id != id
        if entering { leaveTarget() }
        var session = payload.session(at: location, in: node.frame.size, phase: entering ? .entering : .active)
        let configuration = destination.configuration(for: session, payload: payload)
        let actions = node.actions
        target = Target(id: id, destination: destination, session: session, configuration: configuration, targeted: actions.dropTargeted)
        withLegacyDropData(payload, location: location) {
            if entering {
                actions.dropTargeted?(true)
                destination.report(session)
                session.phase = .active
            }
            actions.dropUpdated?(location)
            destination.report(session)
        }
        // Returning to the same location for a release does not constitute an exit and re-entry.
        target?.session = session
    }

    private func leaveTarget() {
        guard let target else { return }
        self.target = nil
        var session = target.session
        session.phase = .exiting
        if let payload {
            withLegacyDropData(payload, location: session.location) { target.targeted?(false) }
        }
        target.destination.report(session)
    }

    private func enabledNode(_ id: Int32, in backend: FlutterBackend) -> RenderNode? {
        guard let node = backend.node(id), !node.isParkedByLayout else { return nil }
        var ancestor: RenderNode? = node
        while let current = ancestor {
            if current.accessibility?.isDisabled == true { return nil }
            ancestor = current.parent
        }
        return node
    }

    private func allows(_ configuration: DropConfiguration, payload: LocalDragPayload,
                        id: Int32, backend: FlutterBackend) -> Bool {
        guard configuration.acceptedItemCount.map({ $0 > 0 }) ?? true else { return false }
        switch configuration.operation {
        case .copy: return payload.operations.contains(.copy)
        case .move: return payload.operations.contains(.move)
        case .alias, .delete:
            if let path = backend.node(id)?.path {
                backend.reportUnsupported("dropConfiguration alias and delete operations", path: path)
            }
            return false
        case .cancel, .forbidden: return false
        }
    }

    private func withLegacyDropData(_ payload: LocalDragPayload, location: CGPoint, perform: () -> Void) {
        let oldItems = DragSessions.items, oldLocation = DragSessions.location
        DragSessions.items = payload.providers
        DragSessions.location = location
        defer {
            DragSessions.items = oldItems
            DragSessions.location = oldLocation
        }
        perform()
    }
}
