import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'host.dart';
import 'scene.dart';
import 'scroll.dart';

part 'spatial_input.dart';

/// Runs before the scroll views and buttons in the arena. PassOn keeps them in it.
class RowGestures extends StatelessWidget {
  const RowGestures(this.host, {super.key});
  final SwiftHost host;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQueryData.fromView(View.of(context));
    final insets = MediaQuery.maybeOf(context)?.systemGestureInsets ?? screen.systemGestureInsets;
    // Some systems report no reserved area. Keep a strip at the leading screen edge.
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final fallback = insets.left == 0 && insets.right == 0 ? 20.0 : 0.0;
    return PassOn(
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        gestures: {
          if (host.scene.hasSpatial)
            _SpatialRecognizer: GestureRecognizerFactoryWithHandlers<_SpatialRecognizer>(
              () => _SpatialRecognizer(host), (_) {},
            ),
          if (host.scene.hasTouch)
            _TouchRecognizer: GestureRecognizerFactoryWithHandlers<_TouchRecognizer>(
              () => _TouchRecognizer(host),
              (recognizer) => recognizer
                ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                // Only actual system insets preempt the stack's edge drag.
                // The fallback strip is for row swipes underneath that drag.
                ..left = insets.left
                ..right = screen.size.width - insets.right,
            ),
          _RowRecognizer: GestureRecognizerFactoryWithHandlers<_RowRecognizer>(
            () => _RowRecognizer(host),
            (recognizer) => recognizer
              ..leftEdge = math.max(insets.left, rtl ? 0.0 : fallback)
              ..rightEdge = screen.size.width - math.max(insets.right, rtl ? fallback : 0.0),
          ),
        },
      ),
    );
  }
}

/// Reserved negative accessibility action indices in Session.Event.
enum _Phase {
  swipeStart, swipeUpdate, swipeEnd, moveStart, moveUpdate, moveEnd, cancel, menu, close,
  sliderStart, sliderUpdate, sliderEnd, sliderCancel, localDrag,
}

class _RowRecognizer extends OneSequenceGestureRecognizer {
  _RowRecognizer(this.host);
  final SwiftHost host;
  double leftEdge = 0, rightEdge = 0;
  int? _pointer;
  bool _won = false;
  Offset _origin = Offset.zero, _position = Offset.zero;
  SceneNode? _slider, _swipe, _hold, _source, _close, _target, _scroll;
  _Phase? _phase;
  Timer? _timer;
  Duration _downTime = Duration.zero, _holdDelay = kLongPressTimeout;
  late final _ticker = Ticker(_autoScroll);
  Duration _previous = Duration.zero;
  double _startOffset = 0;

  @override
  String get debugDescription => 'SwiftUI row';

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _pointer == null && event.buttons == kPrimaryButton &&
      super.isPointerAllowed(event);

  // A second finger must not reject the first finger's pending arena entry.
  @override
  void handleNonAllowedPointer(PointerDownEvent event) {}

  @override
  void addAllowedPointer(PointerDownEvent event) {
    final scene = host.scene;
    final hits = scene.gesturesAt(event.localPosition);
    final open = scene.openRowAt(event.localPosition);
    if (open != null) {
      // An exposed action is a normal button. Tapping the body or elsewhere closes the row.
      if (hits.contains(open)) {
        final local = open.localPoint(event.localPosition);
        if (local == null || !open.coversActions(local)) return;
      }
      _close = open;
    }
    _slider = hits.where((node) => node.gesture!.isSlider).firstOrNull;
    if (_slider == null) {
      // Reserve back gestures only against row swipes. Controls and holds still work at the edge.
      if ((event.position.dx >= leftEdge && event.position.dx < rightEdge) || host.systemGestures.excludesBackAt(event.position)) {
        _swipe = hits.where((node) => node.gesture!.canSwipe(1) || node.gesture!.canSwipe(-1)).firstOrNull;
      }
      _hold = hits.where((node) => node.gesture!.isHandle).firstOrNull ??
          hits.where((node) => node.gesture!.hasMenu || node.gesture!.canMove).firstOrNull;
      _source = scene.transferAt(event.localPosition, source: true);
      if (_swipe == null && _hold == null && _close == null && _source == null) return;
    }
    _pointer = event.pointer;
    _origin = _position = event.localPosition;
    super.addAllowedPointer(event);
    if (_hold?.gesture?.isHandle == true && _close == null) {
      _claim(_hold!, _Phase.moveStart);
    } else if ((_hold != null || _source != null) && _close == null) {
      _downTime = event.timeStamp;
      _holdDelay = _source == null ? kLongPressTimeout : host.transfers.longPressTimeout;
      _timer = Timer(_holdDelay, _startHold);
    }
  }

  void _startHold() {
    _timer?.cancel();
    final source = _source;
    if (source != null && identical(source, host.scene.transferAt(_origin, source: true)) && host.transfers.begin(source, _origin)) {
      _claim(source, _Phase.localDrag);
      return;
    }
    final node = _hold;
    if (node == null || !_isCurrent(node) || !(node.gesture!.hasMenu || node.gesture!.canMove)) return;
    _claim(node, node.gesture!.hasMenu ? _Phase.menu : _Phase.moveStart);
  }

  bool _hasGesture(SceneNode node) =>
      identical(host.scene.nodes[node.id], node) && node.gesture != null &&
      (node != _slider || node.gesture!.isSlider);

  bool _isCurrent(SceneNode node) =>
      _hasGesture(node) && node.isTouchable && node.accessibility?.isDisabled != true;

  void _claim(SceneNode node, _Phase phase) {
    _timer?.cancel();
    _target = node;
    _phase = phase;
    if (_won) {
      _start();
    } else {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void acceptGesture(int pointer) {
    if (pointer != _pointer) return;
    // The arena can finish before the hold timer or the first movement.
    _won = true;
    if (_target != null) _start();
  }

  void _start() {
    final target = _target;
    if (_phase == _Phase.localDrag) return;
    if (target == null || !_isCurrent(target)) return;
    if (_phase == _Phase.moveStart) {
      _scroll = host.scene.scrollsAt(_origin).where((node) => node.scroll!.isVertical).firstOrNull;
      _startOffset = _scroll?.scrollOffset.dy ?? 0;
      _previous = Duration.zero;
      if (_scroll != null) _ticker.start();
    }
    _send(target, _phase!);
    if (_phase == _Phase.sliderStart && _pointer != null) _send(target, _Phase.sliderUpdate);
  }

  void _send(SceneNode node, _Phase phase) {
    if (node.gesture!.isSlider) {
      final point = phase == _Phase.sliderStart ? _origin : _position;
      final local = node.localPoint(point);
      if (local == null) {
        if (_pointer != null) {
          _finish(cancelled: true);
        } else {
          host.send(HostEvent.accessibilityAction, node.id, -13, 0, 0);
        }
        return;
      }
      host.send(HostEvent.accessibilityAction, node.id, -1.0 - phase.index, local.dx, local.dy);
      return;
    }
    final delta = _position - _origin;
    final scroll = (_scroll?.scrollOffset.dy ?? 0) - _startOffset;
    host.send(HostEvent.accessibilityAction, node.id, -1.0 - phase.index, delta.dx, delta.dy + scroll);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _position = event.localPosition;
    if (event is PointerCancelEvent) {
      _finish(cancelled: true);
    } else if (event is PointerUpEvent) {
      if (_phase == null && _close != null && _isCurrent(_close!)) _claim(_close!, _Phase.close);
      _finish();
    } else if (event is PointerMoveEvent) {
      // A move can reach Dart ahead of the timer after the native hold has elapsed.
      if (_source != null && _timer?.isActive == true && event.timeStamp - _downTime >= _holdDelay) {
        _startHold();
        if (_pointer == null) return;
      }
      final target = _target;
      if (target != null) {
        if (_phase == _Phase.localDrag) {
          if (_won) host.transfers.move(_position);
        } else if (!_isCurrent(target)) {
          _finish(cancelled: true);
        } else if (_phase == _Phase.swipeStart) {
          _send(target, _Phase.swipeUpdate);
        } else if (_phase == _Phase.moveStart) {
          _send(target, _Phase.moveUpdate);
        } else if (_phase == _Phase.sliderStart && _won) {
          _send(target, _Phase.sliderUpdate);
        }
        return;
      }
      final delta = _position - _origin;
      if (delta.distance <= computeHitSlop(event.kind, gestureSettings)) return;
      final slider = _slider;
      final swipe = _swipe;
      final row = _hold;
      if (slider != null && _isCurrent(slider) && delta.dx.abs() > delta.dy.abs()) {
        _claim(slider, _Phase.sliderStart);
      } else if (swipe != null && _isCurrent(swipe) && delta.dx.abs() > delta.dy.abs() &&
          (swipe.gesture!.isOpen || swipe.gesture!.canSwipe(delta.dx))) {
        _claim(swipe, _Phase.swipeStart);
        if (_target != null) _send(swipe, _Phase.swipeUpdate);
      } else if (event.kind == PointerDeviceKind.mouse && defaultTargetPlatform == TargetPlatform.windows &&
          delta.dy.abs() > delta.dx.abs() && _close == null && _source == null &&
          row != null && _isCurrent(row) && row.gesture!.canMove) {
        // Mouse users scroll with the wheel and can drag a row immediately.
        _claim(row, _Phase.moveStart);
        if (_target != null) _send(row, _Phase.moveUpdate);
      } else {
        if (_close != null && _isCurrent(_close!)) _send(_close!, _Phase.close);
        _finish();
      }
    }
  }

  void _autoScroll(Duration elapsed) {
    final node = _target!, scroll = _scroll!;
    if (!_isCurrent(node) || scroll.jumpVertically == null) {
      _finish(cancelled: true);
      return;
    }
    final seconds = (elapsed - _previous).inMicroseconds / Duration.microsecondsPerSecond;
    _previous = elapsed;
    final bounds = MatrixUtils.transformRect(scroll.toScene, Offset.zero & scroll.frame.size);
    final edge = math.min(node.gesture!.edge, bounds.height / 2);
    final direction = _position.dy < bounds.top + edge ? -1 : _position.dy > bounds.bottom - edge ? 1 : 0;
    if (direction == 0) return;
    final old = scroll.scrollOffset.dy;
    scroll.jumpVertically!(old + direction * node.gesture!.speed * seconds);
    if (old != scroll.scrollOffset.dy) _send(node, _Phase.moveUpdate);
  }

  void _finish({bool cancelled = false}) {
    final pointer = _pointer;
    if (pointer == null) return;
    final target = _target;
    final phase = _phase;
    final won = _won;
    _pointer = null;
    _won = false;
    _phase = null;
    _timer?.cancel();
    _ticker.stop();
    if (phase == null) resolve(GestureDisposition.rejected);
    stopTrackingPointer(pointer);
    if (phase == _Phase.localDrag && target != null) {
      final stationary = (_position - _origin).distance <= kTouchSlop;
      host.transfers.end(_position, cancelled: !won || cancelled || stationary);
      if (won && !cancelled && stationary) {
        final row = _hold;
        if (row != null && _isCurrent(row) && row.gesture!.hasMenu) _send(row, _Phase.menu);
      }
    } else if (target != null && _hasGesture(target)) {
      // A target that became disabled or hidden still needs to end its active gesture.
      cancelled = cancelled || !_isCurrent(target);
      if (phase == _Phase.sliderStart && won) {
        _send(target, cancelled ? _Phase.sliderCancel : _Phase.sliderEnd);
      } else if (phase == _Phase.swipeStart || phase == _Phase.moveStart) {
        _send(target, cancelled ? _Phase.cancel : phase == _Phase.swipeStart ? _Phase.swipeEnd : _Phase.moveEnd);
      }
    }
    _slider = _swipe = _hold = _source = _close = _target = _scroll = null;
    _startOffset = 0;
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer != _pointer) return;
    if (_phase == _Phase.localDrag) {
      _finish(cancelled: true);
      return;
    }
    _phase = null;
    _finish();
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    _finish(cancelled: true);
    _ticker.dispose();
    super.dispose();
  }
}

class _Touch {
  _Touch(this.node, this.origin) : gesture = node.gesture!;
  final SceneNode node;
  final GestureContent gesture;
  final Offset origin;
  final timers = <Timer, double>{};
  Offset? span;
  bool moved = false;

  void stopTimers() {
    for (final timer in timers.keys) {
      timer.cancel();
    }
    timers.clear();
  }
}

/// Each modifier on the hit path gets a chance until one recognizes.
/// Simultaneous observers keep their routes even if a button or scroll wins.
class _TouchRecognizer extends OneSequenceGestureRecognizer {
  _TouchRecognizer(this.host);
  final SwiftHost host;
  double left = 0, right = 0;
  final _points = <int, Offset>{};
  final _pendingTaps = <SceneNode, Timer>{};
  final _targets = <_Touch>[];
  Offset _origin = Offset.zero;
  bool _atEdge = false;
  _Touch? _winner;

  @override
  String get debugDescription => 'SwiftUI touch';

  bool _current(SceneNode node) =>
      identical(host.scene.nodes[node.id], node) &&
      node.gesture?.touchFlags != null && !node.gesture!.spatial && node.isTouchable &&
      node.accessibility?.isDisabled != true && !host.scene.isCoveredByModal(node);

  void _send(SceneNode node, double phase, Offset local) {
    if (identical(host.scene.nodes[node.id], node)) {
      host.send(HostEvent.accessibilityAction, node.id, phase, local.dx, local.dy);
    }
  }

  void _claim(_Touch target) {
    if (_winner != null || target.gesture.simultaneous) return;
    _winner = target;
    resolve(GestureDisposition.accepted);
    for (final other in _targets.toList()) {
      if (other != target && !other.gesture.simultaneous) _cancel(other);
    }
  }

  void _hold(_Touch target, double seconds, double tolerance, {bool extra = false}) {
    if (!seconds.isFinite || seconds < 0 || seconds > 9e12) return;
    late final Timer timer;
    timer = Timer(Duration(microseconds: (seconds * 1e6).round()), () {
      target.timers.remove(timer);
      final node = target.node;
      final local = node.localPoint(_points.values.first);
      if (!_current(node) || local == null) return _cancel(target);
      _claim(target);
      if (extra) {
        host.send(HostEvent.accessibilityAction, node.id, -49, seconds, tolerance);
      } else {
        _send(node, -44, local);
      }
    });
    target.timers[timer] = tolerance;
  }

  @override
  void handleNonAllowedPointer(PointerDownEvent event) {}

  @override
  void addAllowedPointer(PointerDownEvent event) {
    final point = event.localPosition;
    final hits = host.scene.gesturesAt(point);
    if (_points.isNotEmpty) {
      if (_points.length != 1) return;
      final pinches = _targets.where((t) => t.gesture.pinch && hits.contains(t.node)).toList();
      if (pinches.isEmpty) return;
      _points[event.pointer] = point;
      super.addAllowedPointer(event);
      for (final target in pinches) {
        if (!_targets.contains(target)) continue;
        final a = target.node.localPoint(_points.values.first);
        final b = target.node.localPoint(point);
        if (a == null || b == null || !_current(target.node)) {
          _cancel(target);
          continue;
        }
        target.span = b - a;
        _claim(target);
        _send(target.node, -45, (a + b) / 2);
      }
      // A previous claim only resolved the first pointer's arena.
      resolvePointer(event.pointer, _winner?.span != null
          ? GestureDisposition.accepted : GestureDisposition.rejected);
      return;
    }
    if (host.scene.openRowAt(point) != null) return;
    final control = hits.any((n) => n.gesture!.isSlider || n.gesture!.isHandle);
    final input = 1 << _inputKind(event.kind);
    final candidates = hits.where((n) => _current(n) && n.gesture!.inputKinds & input != 0).toList();
    for (final node in [
      ...candidates.reversed.where((n) => n.gesture!.high),
      ...candidates.where((n) => !n.gesture!.high && (!control || n.gesture!.simultaneous)),
    ]) {
      final local = node.localPoint(point);
      if (local != null) _targets.add(_Touch(node, local));
    }
    if (_targets.isEmpty) return;
    _atEdge = (event.position.dx < left || event.position.dx >= right) && !host.systemGestures.excludesBackAt(event.position);
    _origin = _points[event.pointer] = point;
    super.addAllowedPointer(event);
    for (final target in _targets) {
      final node = target.node, gesture = target.gesture;
      _pendingTaps.remove(node)?.cancel();
      if (gesture.inputKinds == 15) {
        _send(node, -40, target.origin);
      } else {
        _sample(host, node, event.pointer, _inputKind(event.kind), 0, target.origin);
      }
      _hold(target, gesture.hold, gesture.tolerance);
      for (final (seconds, tolerance) in gesture.extraHolds) {
        _hold(target, seconds, tolerance, extra: true);
      }
    }
    final primary = _targets.where((t) => !t.gesture.simultaneous);
    if (primary.isEmpty) resolve(GestureDisposition.rejected);
    final immediate = primary.where((t) => t.gesture.drag == 0).firstOrNull;
    if (!_atEdge && immediate != null) _claim(immediate);
  }

  bool _containsButton(SceneNode node) {
    for (var button = host.scene.buttonAt(_origin); button != null; button = button.parent) {
      if (button == node) return true;
    }
    return false;
  }

  @override
  void handleEvent(PointerEvent event) {
    if (!_points.containsKey(event.pointer)) return;
    _points[event.pointer] = event.localPosition;
    final position = _points.values.first;
    final secondary = event.pointer != _points.keys.first;
    final ending = event is PointerUpEvent || event is PointerCancelEvent;
    for (final target in _targets.toList()) {
      if (!_targets.contains(target)) continue;
      final node = target.node, gesture = target.gesture;
      final local = node.localPoint(position);
      if (!_current(node) || local == null) {
        _cancel(target);
        continue;
      }
      final distance = (local - target.origin).distance;
      if (distance > 10) target.moved = true;
      if (event is PointerMoveEvent) {
        target.timers.removeWhere((timer, tolerance) {
          if (distance <= tolerance) return false;
          timer.cancel();
          return true;
        });
        final initial = target.span;
        if (initial != null) {
          final second = node.localPoint(_points.values.last);
          if (second == null) {
            _cancel(target);
          } else if (initial.distance > 0) {
            final span = second - local;
            final theta = span.direction - initial.direction;
            host.send(HostEvent.accessibilityAction, node.id, -46, span.distance / initial.distance,
                math.atan2(math.sin(theta), math.cos(theta)) * 180 / math.pi);
          }
          continue;
        }
        if (secondary) continue;
        final delta = position - _origin;
        if (_atEdge && delta.dx.abs() > delta.dy.abs() && delta.distance > 5) {
          _cancel(target);
          continue;
        }
        if (gesture.drag >= 0 && distance >= gesture.drag) _claim(target);
        _send(node, -41, local);
      } else if (ending && secondary && target.span != null) {
        target.span = null;
        _send(node, -48, local);
      } else if (!secondary && event is PointerUpEvent && gesture.taps && !target.moved &&
          (gesture.high || !_containsButton(node))) {
        _claim(target);
      }
    }
    if (ending && secondary) {
      stopTrackingPointer(event.pointer);
      _points.remove(event.pointer);
    } else if (ending) {
      _finish(cancel: event is PointerCancelEvent);
    }
  }

  void _cancel(_Touch target) {
    target.stopTimers();
    if (_targets.remove(target)) _send(target.node, -43, target.origin);
  }

  void _finish({required bool cancel}) {
    if (_points.isEmpty) return;
    if (_winner == null) resolve(GestureDisposition.rejected);
    for (final target in _targets.toList()) {
      final node = target.node;
      final position = _points.values.first;
      final local = node.localPoint(position);
      if (cancel || !_current(node) || local == null || (_winner != target && !target.gesture.simultaneous)) {
        _cancel(target);
      } else {
        target.stopTimers();
        _send(node, -42, local);
        if (target.gesture.waitsForMoreTaps) {
          _pendingTaps[node] = Timer(const Duration(milliseconds: 400), () {
            _pendingTaps.remove(node);
            final end = node.localPoint(position);
            if (_current(node) && end != null) {
              _send(node, -47, end);
            } else {
              _send(node, -43, local);
            }
          });
        }
      }
    }
    for (final pointer in _points.keys) {
      stopTrackingPointer(pointer);
    }
    _points.clear();
    _targets.clear();
    _winner = null;
  }

  @override
  void rejectGesture(int pointer) {
    if (_points.isEmpty || pointer != _points.keys.first) return;
    for (final target in _targets.toList()) {
      if (!target.gesture.simultaneous) _cancel(target);
    }
  }

  @override
  void acceptGesture(int pointer) {}

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    _finish(cancel: true);
    for (final timer in _pendingTaps.values) { timer.cancel(); }
    super.dispose();
  }
}
