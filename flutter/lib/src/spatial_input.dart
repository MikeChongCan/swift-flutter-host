part of 'row_gestures.dart';

// Bit positions in GestureInputKinds. The contact ID, keyboard modifiers,
// device and phase fit in 40 bits of an exact double on the event wire.
int _inputKind(PointerDeviceKind kind) => switch (kind) {
  PointerDeviceKind.touch => 0,
  PointerDeviceKind.trackpad => 1,
  PointerDeviceKind.stylus || PointerDeviceKind.invertedStylus => 2,
  _ => 3,
};

void _sample(SwiftHost host, SceneNode node, int pointer, int kind, int phase,
    Offset local, [PointerEvent? event]) {
  if (!identical(host.scene.nodes[node.id], node)) return;
  final header = ((pointer & 0xffffffff) << 8 | host.eventModifiers << 4 | kind << 2 | phase).toDouble();
  if (kind == 2 && event != null && event.orientation.isFinite && event.tilt.isFinite) {
    // Flutter reports clockwise from straight up and tilt from perpendicular.
    // Swift uses the positive x-axis and elevation above the screen.
    final angle = event.orientation - math.pi / 2;
    host.send(HostEvent.stylusPose, node.id, header,
        math.atan2(math.sin(angle), math.cos(angle)), math.pi / 2 - event.tilt.clamp(0, math.pi / 2));
  }
  host.send(HostEvent.pointerSample, node.id, header, local.dx, local.dy);
}

class _SpatialTarget {
  _SpatialTarget(this.node, this.kind, this.local) : simultaneous = node.gesture!.simultaneous;
  final SceneNode node;
  final int kind;
  final bool simultaneous;
  Offset local;
}

/// Each finger owns a route. Lifting the first finger must neither cancel
/// nor change the identity of any other contact in the same Swift gesture.
class _SpatialRecognizer extends OneSequenceGestureRecognizer {
  _SpatialRecognizer(this.host);
  final SwiftHost host;
  final _routes = <int, List<_SpatialTarget>>{};

  @override
  String get debugDescription => 'SwiftUI spatial input';

  bool _current(SceneNode node) =>
      identical(host.scene.nodes[node.id], node) && node.gesture?.spatial == true &&
      node.isTouchable && node.accessibility?.isDisabled != true && !host.scene.isCoveredByModal(node);

  @override
  void handleNonAllowedPointer(PointerDownEvent event) {}

  @override
  void addAllowedPointer(PointerDownEvent event) {
    final point = event.localPosition;
    if (host.scene.openRowAt(point) != null) return;
    final hits = host.scene.gesturesAt(point);
    final control = hits.any((n) => n.gesture!.isSlider || n.gesture!.isHandle);
    final candidates = hits.where(_current).toList();
    final route = <_SpatialTarget>[];
    final kind = _inputKind(event.kind);
    var claimed = false;
    for (final node in [
      ...candidates.reversed.where((n) => n.gesture!.high),
      ...candidates.where((n) => !n.gesture!.high),
    ]) {
      final gesture = node.gesture!;
      if (!gesture.simultaneous && (claimed || (!gesture.high && control))) continue;
      final local = node.localPoint(point);
      if (local == null) continue;
      route.add(_SpatialTarget(node, kind, local));
      if (!gesture.simultaneous) claimed = true;
    }
    if (route.isEmpty) return;
    _routes[event.pointer] = route;
    super.addAllowedPointer(event);
    for (final target in route) {
      _sample(host, target.node, event.pointer, kind, 0, target.local, event);
    }
    // Simultaneous observers keep their pointer routes when they yield the
    // arena to the scroll view, button, or outer gesture.
    resolvePointer(event.pointer, claimed ? GestureDisposition.accepted : GestureDisposition.rejected);
  }

  @override
  void handleEvent(PointerEvent event) {
    final route = _routes[event.pointer];
    if (route == null || event is PointerDownEvent) return;
    final phase = switch (event) {
      PointerMoveEvent() => 1,
      PointerUpEvent() => 2,
      PointerCancelEvent() => 3,
      _ => 0,
    };
    if (phase == 0) return;
    route.removeWhere((target) {
      final node = target.node;
      final local = _current(node) && phase != 3 ? node.localPoint(event.localPosition) : null;
      if (local != null) target.local = local;
      _sample(host, node, event.pointer, target.kind, local == null ? 3 : phase,
          target.local, local == null ? null : event);
      return local == null || phase == 2;
    });
    if (route.isEmpty) _stop(event.pointer);
  }

  void _stop(int pointer) {
    _routes.remove(pointer);
    stopTrackingPointer(pointer);
  }

  @override
  void acceptGesture(int pointer) {}

  @override
  void rejectGesture(int pointer) {
    final route = _routes[pointer];
    if (route == null) return;
    route.removeWhere((target) {
      if (target.simultaneous) return false;
      _sample(host, target.node, pointer, target.kind, 3, target.local);
      return true;
    });
    if (route.isEmpty) _stop(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    for (final pointer in _routes.keys.toList()) {
      for (final target in _routes[pointer]!) {
        _sample(host, target.node, pointer, target.kind, 3, target.local);
      }
      _stop(pointer);
    }
    super.dispose();
  }
}
