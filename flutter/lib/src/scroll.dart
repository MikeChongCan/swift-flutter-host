import 'dart:math' as math;

// Keep the SDK spinner while the host supports Flutter 3.50 without extra packages.
// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'host.dart';
import 'scene.dart';

/// Turns fingers, flings and the wheel into the offset of one scroll view of the scene, with Flutter's own physics. It shows nothing but the
/// indicators: the scene paints the rows. The offset belongs to Flutter; Swift hears it before it lays out the same frame, and moves it only
/// with a request (`scrollTo`).
class SceneScroll extends StatelessWidget {
  const SceneScroll(this.host, this.node, {super.key});
  final SwiftHost host;
  final SceneNode node;

  @override
  Widget build(BuildContext context) => Directionality(
    // Offsets count from the left in Swift too.
    textDirection: TextDirection.ltr,
    child: Stack(
      children: [
        // One finger moves the content along one direction at a time. Swift reports that.
        if (node.scroll!.isHorizontal) Positioned.fill(key: const ValueKey(Axis.horizontal), child: PassOn(child: _Scroller(host, node, Axis.horizontal, node.scroll!))),
        if (node.scroll!.isVertical) Positioned.fill(key: const ValueKey(Axis.vertical), child: PassOn(child: _Scroller(host, node, Axis.vertical, node.scroll!))),
      ],
    ),
  );
}

// The thumb fades inside a repaint boundary, even after the last scroll event.
// A recorded thumb also needs to repaint its backdrop throughout the fade.
class _SceneScrollbar extends RawScrollbar {
  const _SceneScrollbar({
    required this.scene,
    required this.node,
    required this.axis,
    required super.controller,
    required EdgeInsets insets,
    required bool hasIndicator,
    required super.child,
  }) : super(
      interactive: false,
      thickness: 3,
      radius: const Radius.circular(1.5),
      mainAxisMargin: ScrollContent.thumbMargin,
      crossAxisMargin: 3,
      minThumbLength: ScrollContent.minThumbLength,
      minOverscrollLength: 8,
      padding: insets,
      timeToFade: const Duration(milliseconds: 700),
      fadeDuration: const Duration(milliseconds: 250),
      // Always the same widgets, so that a fling goes on when the indicator is hidden.
      thumbColor: hasIndicator ? const Color(0x80808080) : const Color(0x00000000),
    );

  final Scene scene;
  final SceneNode node;
  final Axis axis;

  @override
  RawScrollbarState<_SceneScrollbar> createState() => _SceneScrollbarState();
}

class _SceneScrollbarState extends RawScrollbarState<_SceneScrollbar> {
  @override
  void initState() {
    super.initState();
    widget.node.indicatorPainters[widget.axis] = scrollbarPainter.paint;
    scrollbarPainter.fadeoutOpacityAnimation.addListener(_updateIndicator);
  }

  void _updateIndicator() {
    final visible = scrollbarPainter.fadeoutOpacityAnimation.value > 0;
    final axes = widget.node.visibleIndicators;
    final changed = visible ? axes.add(widget.axis) : axes.remove(widget.axis);
    if (widget.node.paintsIndicatorInScene || (changed && widget.node.indicatorAffectsBackdrop)) {
      widget.scene.indicatorChanges.value++;
    }
  }

  @override
  void dispose() {
    scrollbarPainter.fadeoutOpacityAnimation.removeListener(_updateIndicator);
    widget.node.indicatorPainters.remove(widget.axis);
    widget.node.visibleIndicators.remove(widget.axis);
    super.dispose();
  }
}

class _Scroller extends StatefulWidget {
  const _Scroller(this.host, this.node, this.axis, this.content);
  final SwiftHost host;
  final SceneNode node;
  final Axis axis;
  final ScrollContent content;

  @override
  State<_Scroller> createState() => _ScrollerState();
}

class _ScrollerState extends State<_Scroller> {
  // A released refresh holds one indicator's height. Pulling farther arms it.
  static const double _refreshHeight = 60, _pullThreshold = 150;
  bool get _refreshable => _isVertical && widget.content.canRefresh;
  bool get _refreshing => _isVertical && widget.content.isRefreshing;
  bool get _hasRelease => _refreshable || widget.content.snaps;
  bool get _isVertical => widget.axis == Axis.vertical;
  double get _offset => _isVertical ? widget.node.scrollOffset.dy : widget.node.scrollOffset.dx;
  late final _controller = _Controller(_offset, onActivity: _began, onHold: _held, hasRelease: () => _hasRelease, onRelease: _release);

  void _held(bool wasMoving) => wasMoving ? widget.node.stoppedByTouch.add(widget.axis) : widget.node.stoppedByTouch.remove(widget.axis);

  @override
  void initState() {
    super.initState();
    _controller.addListener(_moved);
    widget.node.requestListeners[widget.axis] = _adopt;
    widget.node.movers[widget.axis] = _moveTo;
    if (_isVertical) {
      widget.node.jumpVertically = _jump;
      widget.node.startVerticalDrag = (details, cancel) => _controller.position.drag(details, cancel);
    }
  }

  @override
  void dispose() {
    widget.node.requestListeners.remove(widget.axis);
    widget.node.movers.remove(widget.axis);
    if (_isVertical) {
      widget.node.jumpVertically = null;
      widget.node.startVerticalDrag = null;
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_Scroller oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isVertical || oldWidget.content.isRefreshing == _refreshing || !_controller.hasClients) return;
    final position = _controller.position;
    if (_refreshing && position.pixels <= 0) {
      position.animateTo(-_refreshHeight, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    } else if (!_refreshing && position.pixels < 0) {
      _moveTo(0);
    }
  }

  // Flutter can end a winning drag even on pointer cancellation.
  bool _cancelled = false;
  void _release(double velocity) {
    if (_cancelled) return;
    final position = _controller.position;
    if (_refreshable && !_refreshing && position.pixels <= -_pullThreshold) {
      widget.host.releaseScroll(widget.node, -60);
      return;
    }
    if (!widget.content.snaps || position.outOfRange) return;
    // Ask the same physics that will start the fling where it would end.
    final simulation = position.physics.createBallisticSimulation(position, velocity);
    final target = (simulation?.x(1) ?? position.pixels).clamp(position.minScrollExtent, position.maxScrollExtent).toDouble();
    widget.host.releaseScroll(widget.node, _isVertical ? -61 : -62, target, velocity);
  }

  /// Swift has moved the content.
  void _adopt(bool correctsLayout) {
    if (_controller.hasClients) (_controller.position as _Position).adopt(_offset, correctsLayout: correctsLayout);
  }

  /// For a screen reader.
  void _moveTo(double offset) {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    position.animateTo(offset.clamp(position.minScrollExtent, position.maxScrollExtent), duration: const Duration(milliseconds: 300), curve: Curves.ease);
  }

  void _jump(double offset) {
    if (!_controller.hasClients || !widget.content.isEnabled) return;
    final position = _controller.position;
    final target = offset.clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target != position.pixels) position.jumpTo(target);
  }

  void _moved() {
    final pixels = _controller.position.pixels, old = widget.node.scrollOffset;
    if (pixels != _offset) widget.host.scrolled(widget.node, _isVertical ? Offset(old.dx, pixels) : Offset(pixels, old.dy));
  }

  /// The numbers are those of Session.Event.scrollPhase.
  void _began(ScrollActivity activity) {
    if (activity is DragScrollActivity && widget.content.dismissesKeyboard) FocusManager.instance.primaryFocus?.unfocus();
    widget.host.scrollPhase(widget.node, switch (activity) {
      HoldScrollActivity() => 1,
      DragScrollActivity() => 2,
      BallisticScrollActivity() => 3,
      DrivenScrollActivity() => 4,
      _ => 0,
    });
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.content;
    final bouncesAlways = !(_isVertical ? content.bouncesOnlyIfLargeVertically : content.bouncesOnlyIfLargeHorizontally);
    final hasIndicator = _isVertical ? content.showsVerticalIndicator : content.showsHorizontalIndicator;
    // As on iOS: only while the content moves. The numbers are chosen by eye.
    final scrollbar = _SceneScrollbar(
      scene: widget.host.scene,
      node: widget.node,
      axis: widget.axis,
      controller: _controller,
      insets: content.indicatorInsets,
      hasIndicator: hasIndicator,
      child: Scrollable(
        axisDirection: _isVertical ? AxisDirection.down : AxisDirection.right,
        controller: _controller,
        excludeFromSemantics: true,
        scrollBehavior: const _Behavior(),
        physics: !content.isEnabled
            ? const NeverScrollableScrollPhysics()
            : bouncesAlways
            ? const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics())
            : const BouncingScrollPhysics(),
        viewportBuilder: (context, offset) => _Extent(offset, widget.axis, _isVertical ? content.extent.height : content.extent.width, _refreshing ? _refreshHeight : 0),
      ),
    );
    // Keep the same Scrollable through option changes, including during a fling.
    final surface = Listener(
      onPointerDown: (_) => _cancelled = false,
      onPointerCancel: (_) => _cancelled = true,
      // A mask always paints its own thumb. For glass, the scene chooses
      // during paint whether to include this widget or draw its thumb. A
      // refresh spinner is a sibling and can still need the mounted widget.
      child: Opacity(opacity: widget.node.hasMaskAncestor ? 0 : 1, child: scrollbar),
    );
    final pull = math.max(0.0, -_offset);
    final bottom = content.indicatorInsets.top - content.refreshTitleHeight + pull;
    final top = math.max(0.0, bottom - _refreshHeight);
    return Stack(
      children: [
        Positioned.fill(child: surface),
        if ((_refreshable || _refreshing) && pull > 0 && bottom > top)
          Positioned(
            top: top,
            left: 0,
            right: 0,
            height: bottom - top,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _refreshing
                      ? const CupertinoActivityIndicator()
                      : CupertinoActivityIndicator.partiallyRevealed(progress: math.min(1.0, pull / _pullThreshold)),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// iOS on every platform, like the rest of the scene.
class _Behavior extends ScrollBehavior {
  const _Behavior();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const BouncingScrollPhysics();

  @override
  GestureVelocityTrackerBuilder velocityTrackerBuilder(BuildContext context) =>
      (event) => IOSScrollViewFlingVelocityTracker(event.kind);

  @override
  bool shouldNotify(_Behavior old) => false;
}

class _Controller extends ScrollController {
  _Controller(double offset, {required this.onActivity, required this.onHold, required this.hasRelease, required this.onRelease}) : super(initialScrollOffset: offset, keepScrollOffset: false);
  final void Function(ScrollActivity activity) onActivity;
  final void Function(bool wasMoving) onHold;
  final bool Function() hasRelease;
  final void Function(double velocity) onRelease;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _Position(physics: physics, context: context, initialPixels: initialScrollOffset, keepScrollOffset: false, oldPosition: oldPosition, onActivity: onActivity, onHold: onHold, hasRelease: hasRelease, onRelease: onRelease);
}

class _Position extends ScrollPositionWithSingleContext {
  _Position({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    required this.onActivity,
    required this.onHold,
    required this.hasRelease,
    required this.onRelease,
  });
  final void Function(ScrollActivity activity) onActivity;
  final void Function(bool wasMoving) onHold;
  final bool Function() hasRelease;
  final void Function(double velocity) onRelease;

  @override
  ScrollHoldController hold(VoidCallback holdCancelCallback) {
    onHold(activity?.isScrolling ?? false);
    return super.hold(holdCancelCallback);
  }

  @override
  void beginActivity(ScrollActivity? newActivity) {
    super.beginActivity(newActivity);
    if (newActivity != null) onActivity(newActivity);
  }

  @override
  Drag drag(DragStartDetails details, VoidCallback dragCancelCallback) {
    final drag = super.drag(details, dragCancelCallback);
    return hasRelease() ? _ReleaseDrag(drag, onRelease) : drag;
  }

  /// Without a word to the listeners: Swift knows it. The layout of this frame brings the bounds that belong to it.
  void adopt(double offset, {required bool correctsLayout}) {
    if (!correctsLayout) goIdle();
    final moving = activity;
    correctPixels(offset);
    if (correctsLayout && moving is BallisticScrollActivity) goBallistic(moving.velocity);
  }
}

/// Scrollable cancels and releases both enter goBallistic. Only a real
/// release can arm refresh or request a new scroll target.
class _ReleaseDrag implements Drag {
  _ReleaseDrag(this.delegate, this.onRelease);
  final Drag delegate;
  final void Function(double velocity) onRelease;

  @override
  void update(DragUpdateDetails details) => delegate.update(details);

  @override
  void end(DragEndDetails details) {
    onRelease(-(details.primaryVelocity ?? 0));
    delegate.end(details);
  }

  @override
  void cancel() => delegate.cancel();
}

/// Tells the physics how large the viewport and the content are, in the layout of the frame that has the rows for it.
class _Extent extends LeafRenderObjectWidget {
  const _Extent(this.offset, this.axis, this.extent, this.inset);
  final ViewportOffset offset;
  final Axis axis;
  final double extent, inset;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderExtent(offset, axis, extent, inset);

  @override
  void updateRenderObject(BuildContext context, _RenderExtent renderObject) => renderObject.update(offset, extent, inset);
}

class _RenderExtent extends RenderBox {
  _RenderExtent(this._offset, this._axis, this._extent, this._inset);
  ViewportOffset _offset;
  final Axis _axis;
  double _extent, _inset;

  void update(ViewportOffset offset, double extent, double inset) {
    if (identical(offset, _offset) && extent == _extent && inset == _inset) return;
    _offset = offset;
    _extent = extent;
    _inset = inset;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final viewport = _axis == Axis.vertical ? size.height : size.width;
    do {
      _offset.applyViewportDimension(viewport);
      // False: it has corrected the offset and wants to see the bounds again.
    } while (!_offset.applyContentDimensions(-_inset, math.max(0, _extent - viewport)));
  }
}

/// Lets a touch go on to what lies behind its child as well. Who gets it is decided in Flutter's gesture arena, where the front one is asked first.
class PassOn extends SingleChildRenderObjectWidget {
  const PassOn({super.key, this.accepts, required super.child});

  /// Whether the child is there at all at a position.
  final bool Function(Offset position)? accepts;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPassOn(accepts);

  @override
  void updateRenderObject(BuildContext context, _RenderPassOn renderObject) => renderObject.accepts = accepts;
}

class _RenderPassOn extends RenderProxyBox {
  _RenderPassOn(this.accepts);
  bool Function(Offset position)? accepts;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (accepts?.call(position) ?? true) super.hitTest(result, position: position);
    return false;
  }
}
