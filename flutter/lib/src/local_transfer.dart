import 'dart:async';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/widgets.dart';

import 'host.dart';
import 'scene.dart';

Offset? transferLocalPoint(SceneNode node, Offset position) {
  final transform = node.toScene;
  if (transform.determinant().abs() < 1e-12) return null;
  final inverse = Matrix4.tryInvert(transform);
  if (inverse == null) return null;
  final local = MatrixUtils.transformPoint(inverse, position);
  return local.isFinite ? local : null;
}

void addSpokenTransferActions(SwiftHost host, SceneNode node, Map<CustomSemanticsAction, VoidCallback> actions) {
  final scene = host.scene;
  final source = scene.spokenDragSource;
  if (!scene.canFocus(node)) return;

  void add((Offset, String)? point, {required bool pick}) {
    if (point == null) return;
    final (unit, description) = point;
    Offset anchor() {
      final size = node.frame.size;
      return MatrixUtils.transformPoint(node.toScene, Offset(unit.dx * size.width, unit.dy * size.height));
    }
    final position = anchor();
    if (!position.isFinite) return;
    final destination = scene.transferAt(position, source: pick);
    if (destination == null) return;
    final operation = pick ? 'Drag' : 'Drop';
    final label = description.isEmpty ? operation : '$operation $description';
    actions.putIfAbsent(CustomSemanticsAction(label: label), () => () {
      final position = anchor();
      if (!position.isFinite) return;
      if (!scene.canFocus(node) || !identical(scene.transferAt(position, source: pick), destination)) return;
      if (pick) {
        host.setSpokenDragSource(host.send(HostEvent.localDragStart, destination.id) ? destination.id : null);
      } else if (source != null && scene.spokenDragSource == source) {
        final local = transferLocalPoint(destination, position);
        if (local == null) return;
        host.send(HostEvent.localDrop, destination.id, source.toDouble(), local.dx, local.dy);
        host.setSpokenDragSource(null);
      }
    });
  }

  if (source == null) {
    add(node.spokenDragPoint, pick: true);
  } else {
    add(node.spokenDropPoint, pick: false);
    if (node.spokenDragPoint != null || node.spokenDropPoint != null) {
      actions.putIfAbsent(const CustomSemanticsAction(label: 'Cancel drag'), () => () {
        host.send(HostEvent.localDragCancel, source);
        host.setSpokenDragSource(null);
      });
    }
  }
}

/// Tracks the host pointer and the spring-loading deadline. Swift owns the transfer data.
class PointerLocalTransfer {
  PointerLocalTransfer(this.host);

  final SwiftHost host;
  int? _source;
  var _origin = Offset.zero, _position = Offset.zero;
  SceneNode? _springTarget;
  Timer? _spring;

  bool prepare(SceneNode source, Offset point) {
    host.setSpokenDragSource(null);
    if (!host.send(HostEvent.localDragStart, source.id)) return false;
    _source = source.id;
    _origin = _position = point;
    return true;
  }

  void start() => host.scene.localDrag.value = (_position, null);

  void move(Offset point) {
    final source = _source;
    if (source == null) return;
    _position = point;
    final scene = host.scene;
    final destination = scene.transferAt(point, source: false);
    final local = destination == null ? null : transferLocalPoint(destination, point);
    final accepted = local != null
        ? host.send(HostEvent.localDragMove, destination!.id, local.dx, local.dy, source.toDouble())
        : host.send(HostEvent.localDragMove, 0, 0, 0, source.toDouble());
    scene.localDrag.value = (point, accepted ? destination : null);

    final springTarget = (point - _origin).distance > kTouchSlop ? scene.buttonAt(point) : null;
    if (identical(springTarget, _springTarget)) return;
    _spring?.cancel();
    _springTarget = springTarget;
    if (springTarget == null || springTarget.kind != NodeKind.button || !scene.canFocus(springTarget)) return;
    _spring = Timer(const Duration(milliseconds: 650), () {
      if (_source != null && identical(scene.buttonAt(_position), springTarget) && scene.canFocus(springTarget)) {
        host.send(HostEvent.localDragSpring, springTarget.id, source.toDouble());
      }
    });
  }

  void finish(Offset point, {required bool cancelled}) {
    _spring?.cancel();
    _springTarget = null;
    final source = _source;
    _source = null;
    host.scene.localDrag.value = null;
    if (source == null) return;
    final destination = cancelled ? null : host.scene.transferAt(point, source: false);
    final local = destination == null ? null : transferLocalPoint(destination, point);
    if (local == null) {
      host.send(HostEvent.localDragCancel, source);
    } else {
      host.send(HostEvent.localDrop, destination!.id, source.toDouble(), local.dx, local.dy);
    }
  }
}
