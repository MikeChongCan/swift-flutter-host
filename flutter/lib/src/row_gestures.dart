import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'host.dart';
import 'scene.dart';
import 'scroll.dart';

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
  sliderStart, sliderUpdate, sliderEnd, sliderCancel,
}

class _RowRecognizer extends OneSequenceGestureRecognizer {
  _RowRecognizer(this.host);
  final SwiftHost host;
  double leftEdge = 0, rightEdge = 0;
  int? _pointer;
  bool _won = false;
  Offset _origin = Offset.zero, _position = Offset.zero;
  SceneNode? _slider, _swipe, _hold, _close, _target, _scroll;
  _Phase? _phase;
  Timer? _timer;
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
        final local = MatrixUtils.transformPoint(Matrix4.inverted(open.toScene), event.localPosition);
        if (!open.coversActions(local)) return;
      }
      _close = open;
    }
    _slider = hits.where((node) => node.gesture!.isSlider).firstOrNull;
    if (_slider == null) {
      // Reserve back gestures only against row swipes. Controls and holds still work at the edge.
      if (event.position.dx >= leftEdge && event.position.dx < rightEdge) {
        _swipe = hits.where((node) => node.gesture!.canSwipe(1) || node.gesture!.canSwipe(-1)).firstOrNull;
      }
      _hold = hits.where((node) => node.gesture!.isHandle).firstOrNull ??
          hits.where((node) => node.gesture!.hasMenu || node.gesture!.canMove).firstOrNull;
      if (_swipe == null && _hold == null && _close == null) return;
    }
    _pointer = event.pointer;
    _origin = _position = event.localPosition;
    super.addAllowedPointer(event);
    if (_hold?.gesture?.isHandle == true && _close == null) {
      _claim(_hold!, _Phase.moveStart);
    } else if (_hold != null && _close == null) {
      _timer = Timer(const Duration(milliseconds: 500), () {
        final node = _hold!;
        if (!_isCurrent(node) || !(node.gesture!.hasMenu || node.gesture!.canMove)) return;
        _claim(node, node.gesture!.hasMenu ? _Phase.menu : _Phase.moveStart);
      });
    }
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
    if (target == null || !_isCurrent(target)) return;
    if (_phase == _Phase.moveStart) {
      _scroll = host.scene.scrollsAt(_origin).where((node) => node.scroll!.isVertical).firstOrNull;
      _startOffset = _scroll?.scrollOffset.dy ?? 0;
      _previous = Duration.zero;
      if (_scroll != null) _ticker.start();
    }
    _send(target, _phase!);
    if (_phase == _Phase.sliderStart) _send(target, _Phase.sliderUpdate);
  }

  void _send(SceneNode node, _Phase phase) {
    if (node.gesture!.isSlider) {
      final point = phase == _Phase.sliderStart ? _origin : _position;
      final local = MatrixUtils.transformPoint(Matrix4.inverted(node.toScene), point);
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
      final target = _target;
      if (target != null) {
        if (!_isCurrent(target)) {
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
      if (slider != null && _isCurrent(slider) && delta.dx.abs() > delta.dy.abs()) {
        _claim(slider, _Phase.sliderStart);
      } else if (swipe != null && _isCurrent(swipe) && delta.dx.abs() > delta.dy.abs() &&
          (swipe.gesture!.isOpen || swipe.gesture!.canSwipe(delta.dx))) {
        _claim(swipe, _Phase.swipeStart);
        if (_target != null) _send(swipe, _Phase.swipeUpdate);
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
    if (target != null && _hasGesture(target)) {
      // A target that became disabled or hidden still needs to end its active gesture.
      cancelled = cancelled || !_isCurrent(target);
      if (phase == _Phase.sliderStart && won) {
        _send(target, cancelled ? _Phase.sliderCancel : _Phase.sliderEnd);
      } else if (phase == _Phase.swipeStart || phase == _Phase.moveStart) {
        _send(target, cancelled ? _Phase.cancel : phase == _Phase.swipeStart ? _Phase.swipeEnd : _Phase.moveEnd);
      }
    }
    _slider = _swipe = _hold = _close = _target = _scroll = null;
    _startOffset = 0;
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer != _pointer) return;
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
