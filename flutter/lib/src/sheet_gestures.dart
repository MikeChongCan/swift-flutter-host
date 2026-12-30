import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'host.dart';
import 'scene.dart';
import 'scroll.dart';

class SheetGestures extends StatelessWidget {
  const SheetGestures(this.host, {super.key});
  final SwiftHost host;

  @override
  Widget build(BuildContext context) => PassOn(
    child: RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      gestures: {
        _SheetRecognizer: GestureRecognizerFactoryWithHandlers<_SheetRecognizer>(
          () => _SheetRecognizer(host),
          // Match Scrollable on devices with a smaller touch slop. Otherwise
          // it can win the arena before the sheet sees a drag.
          (recognizer) => recognizer.gestureSettings = MediaQuery.maybeGestureSettingsOf(context),
        ),
      },
    ),
  );
}

/// A scroll that has left the top keeps its physics on the way up. On
/// the way down it must reach zero before the sheet can move, even within
/// a single gesture.
class _SheetRecognizer extends OneSequenceGestureRecognizer {
  _SheetRecognizer(this.host);
  final SwiftHost host;
  int? _pointer;
  SceneNode? _sheet, _scroll;
  Offset _start = Offset.zero, _delta = Offset.zero;
  double _offsetInScene = 0, _maxScrollInScene = 0, _expansion = 0, _translation = 0;
  bool _won = false, _claimed = false, _dragging = false, _scrollsFirst = false;
  VelocityTracker? _velocity;
  Drag? _scrollDrag;

  @override
  String get debugDescription => 'SwiftUI sheet';

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _pointer == null && event.buttons == kPrimaryButton && super.isPointerAllowed(event);

  @override
  void handleNonAllowedPointer(PointerDownEvent event) {}

  @override
  void addAllowedPointer(PointerDownEvent event) {
    final scene = host.scene;
    final sheet = scene.sheetAt(event.localPosition);
    if (sheet == null) return;
    _sheet = sheet;
    _scroll = scene.scrollsAt(event.localPosition).where((node) => node.scroll!.isVertical && node.scroll!.isEnabled).firstOrNull;
    _offsetInScene = math.max(0.0, _scroll?.scrollOffset.dy ?? 0.0) * _scrollScale;
    _expansion = sheet.sheetExpansion;
    final scroll = _scroll;
    _scrollsFirst = sheet.sheetScrollsFirst && scroll != null;
    _maxScrollInScene = scroll == null ? 0 : math.max(0.0, scroll.scroll!.extent.height - scroll.frame.height) * _scrollScale;
    _pointer = event.pointer;
    _start = event.localPosition;
    _velocity = IOSScrollViewFlingVelocityTracker(event.kind)..addPosition(event.timeStamp, _start);
    super.addAllowedPointer(event);
  }

  bool get _current =>
      identical(host.scene.nodes[_sheet!.id], _sheet) && _sheet!.isTouchable && !host.scene.isCoveredByModal(_sheet!);

  /// Scene distance covered by one vertical point of the scroll content.
  double get _scrollScale {
    final matrix = _scroll?.toScene;
    if (matrix == null) return 1;
    final origin = MatrixUtils.transformPoint(matrix, Offset.zero);
    final unit = MatrixUtils.transformPoint(matrix, const Offset(0, 1));
    final scale = (unit - origin).distance;
    return scale.isFinite && scale > 0 ? scale : 1;
  }

  @override
  void acceptGesture(int pointer) {
    if (pointer != _pointer) return;
    _won = true;
    if (_claimed) _move();
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (event is PointerCancelEvent || !_current) {
      _finish(cancelled: true);
    } else if (event is PointerUpEvent) {
      _finish();
    } else if (event is PointerMoveEvent) {
      _delta = event.localPosition - _start;
      _velocity!.addPosition(event.timeStamp, event.localPosition);
      if (!_claimed) {
        if (_delta.distance <= computeHitSlop(event.kind, gestureSettings)) return;
        if (_delta.dx.abs() >= _delta.dy.abs() || _delta.dy < 0 && (_expansion == 0 || (!_scrollsFirst && _offsetInScene > 0))) {
          _finish();
          return;
        }
        _claimed = true;
        if (!_won) {
          resolve(GestureDisposition.accepted);
          return;
        }
      }
      if (_won) _move();
    }
  }

  void _move() {
    var distance = _delta.dy - _offsetInScene;
    final scroll = _scroll;
    if (scroll != null && scroll.scroll?.isEnabled == true) {
      final double target;
      if (_scrollsFirst) {
        final consumed = (-distance).clamp(0.0, _maxScrollInScene).toDouble();
        target = consumed / _scrollScale;
        distance += consumed;
      } else {
        target = math.max(0.0, -distance - (_offsetInScene > 0 ? 0 : _expansion)) / _scrollScale;
      }
      // Use the scroll position's drag so keyboard dismissal, phase changes,
      // snapping and flings work across the handoff.
      final delta = scroll.scrollOffset.dy - target;
      if (delta != 0) {
        _scrollDrag ??= scroll.startVerticalDrag?.call(DragStartDetails(globalPosition: _start), () => _scrollDrag = null);
        _scrollDrag?.update(DragUpdateDetails(globalPosition: _start + _delta, delta: Offset(0, delta), primaryDelta: delta));
      }
      if (target == 0) _scrollDrag?.cancel();
    }
    if (!_dragging) {
      if (_scrollsFirst ? distance.abs() < 0.01 : _offsetInScene > 0 && distance <= 0) return;
      _dragging = true;
      host.send(HostEvent.accessibilityAction, _sheet!.id, -50);
    }
    _translation = math.max(-_expansion, distance);
    host.send(HostEvent.accessibilityAction, _sheet!.id, -51, _translation);
  }

  void _finish({bool cancelled = false}) {
    final pointer = _pointer;
    if (pointer == null) return;
    final sheet = _sheet!;
    final drag = _dragging;
    final transfer = !cancelled && _current && _scroll?.scroll?.isEnabled == true;
    final velocity = _velocity!.getVelocity().pixelsPerSecond.dy;
    final scrollVelocity = transfer ? velocity / _scrollScale : 0.0;
    _pointer = null;
    _sheet = _scroll = null;
    _velocity = null;
    _won = _claimed = _dragging = false;
    if (!drag) resolve(GestureDisposition.rejected);
    stopTrackingPointer(pointer);
    if (transfer) {
      _scrollDrag?.end(DragEndDetails(velocity: Velocity(pixelsPerSecond: Offset(0, scrollVelocity)), primaryVelocity: scrollVelocity));
    } else {
      _scrollDrag?.cancel();
    }
    if (drag && identical(host.scene.nodes[sheet.id], sheet)) {
      host.send(HostEvent.accessibilityAction, sheet.id, cancelled ? -53 : -52, _translation, velocity);
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _pointer) _finish(cancelled: true);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    _finish(cancelled: true);
    super.dispose();
  }
}
