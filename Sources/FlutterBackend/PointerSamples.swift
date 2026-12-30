import CHost
import Foundation
@_spi(FlutterBackend) import _SwiftUICore

extension Session {
    /// Preserve integer identifiers and modifier keys in the existing three
    /// double message. There are eight flag bits under a 32-bit contact ID.
    func deliverPointer(_ event: Event, to node: RenderNode, header: Double, x: Double, y: Double) {
        guard let bits = UInt64(exactly: header), bits < (1 << 40), x.isFinite, y.isFinite,
              let bound = node.handle as? SceneNode, let pointer = node.actions.pointer,
              let requirements = node.actions.touch?() else { return }
        let id = Int64(bits >> 8)
        let kind = GestureInputKinds(rawValue: 1 << Int8((bits >> 2) & 3))
        let phase: PointerEvent.Phase = switch bits & 3 {
        case 0: .began
        case 1: .moved
        case 2: .ended
        default: .cancelled
        }
        guard phase == .cancelled || (!node.isParkedByLayout && node.accessibility?.isDisabled != true
            && node.content == .effect(.tapTarget) && requirements.inputKinds.contains(kind)) else { return }
        if event == .stylusPose {
            guard requirements.spatial, kind == .pencil, (0...Double.pi / 2).contains(y) else { return }
            bound.pendingStylusPose = (id, .init(altitude: .radians(y), azimuth: .radians(x)))
            return
        }

        // For filtered taps/holds only the down event needs the actual input
        // kind. Subsequent events follow the ordinary timed gesture route.
        guard requirements.spatial || (requirements.inputKinds != .all && phase == .began) else { return }
        var sample = PointerEvent(phase: phase, location: CGPoint(x: x, y: y), timestamp: sf_monotonic_time())
        sample.hostTimed = true
        sample.contactID = id
        sample.inputKind = kind
        sample.modifierKeys = EventModifiers(rawValue: Int(bits >> 4) & 15)
        if let (key, pose) = bound.pendingStylusPose, key == id, kind == .pencil {
            sample.inputDevicePose = pose
        }
        bound.pendingStylusPose = nil
        pointer(sample)
    }
}
