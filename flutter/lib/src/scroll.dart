import 'dart:math' as math;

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
  bool get _isVertical => widget.axis == Axis.vertical;
  double get _offset => _isVertical ? widget.node.scrollOffset.dy : widget.node.scrollOffset.dx;
  late final _controller = _Controller(_offset, onActivity: _began, onHold: _held);

  void _held(bool wasMoving) => wasMoving ? widget.node.stoppedByTouch.add(widget.axis) : widget.node.stoppedByTouch.remove(widget.axis);

  @override
  void initState() {
    super.initState();
    _controller.addListener(_moved);
    widget.node.requestListeners[widget.axis] = _adopt;
    widget.node.movers[widget.axis] = _moveTo;
    if (_isVertical) widget.node.jumpVertically = _jump;
  }

  @override
  void dispose() {
    widget.node.requestListeners.remove(widget.axis);
    widget.node.movers.remove(widget.axis);
    if (_isVertical) widget.node.jumpVertically = null;
    _controller.dispose();
    super.dispose();
  }

  /// Swift has moved the content.
  void _adopt() {
    if (_controller.hasClients) (_controller.position as _Position).adopt(_offset);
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
    return RawScrollbar(
      controller: _controller,
      interactive: false,
      thickness: 3,
      radius: const Radius.circular(1.5),
      mainAxisMargin: 3,
      crossAxisMargin: 3,
      minThumbLength: 36,
      minOverscrollLength: 8,
      padding: content.indicatorInsets,
      timeToFade: const Duration(milliseconds: 700),
      fadeDuration: const Duration(milliseconds: 250),
      // Always the same widgets, so that a fling goes on when the indicator is hidden.
      thumbColor: hasIndicator ? const Color(0x80808080) : const Color(0x00000000),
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
        viewportBuilder: (context, offset) => _Extent(offset, widget.axis, _isVertical ? content.extent.height : content.extent.width),
      ),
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
  _Controller(double offset, {required this.onActivity, required this.onHold}) : super(initialScrollOffset: offset, keepScrollOffset: false);
  final void Function(ScrollActivity activity) onActivity;
  final void Function(bool wasMoving) onHold;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _Position(physics: physics, context: context, initialPixels: initialScrollOffset, keepScrollOffset: false, oldPosition: oldPosition, onActivity: onActivity, onHold: onHold);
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
  });
  final void Function(ScrollActivity activity) onActivity;
  final void Function(bool wasMoving) onHold;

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

  /// Without a word to the listeners: Swift knows it. The layout of this frame brings the bounds that belong to it.
  void adopt(double offset) {
    goIdle();
    correctPixels(offset);
  }
}

/// Tells the physics how large the viewport and the content are, in the layout of the frame that has the rows for it.
class _Extent extends LeafRenderObjectWidget {
  const _Extent(this.offset, this.axis, this.extent);
  final ViewportOffset offset;
  final Axis axis;
  final double extent;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderExtent(offset, axis, extent);

  @override
  void updateRenderObject(BuildContext context, _RenderExtent renderObject) => renderObject.update(offset, extent);
}

class _RenderExtent extends RenderBox {
  _RenderExtent(this._offset, this._axis, this._extent);
  ViewportOffset _offset;
  final Axis _axis;
  double _extent;

  void update(ViewportOffset offset, double extent) {
    if (identical(offset, _offset) && extent == _extent) return;
    _offset = offset;
    _extent = extent;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final viewport = _axis == Axis.vertical ? size.height : size.width;
    do {
      _offset.applyViewportDimension(viewport);
      // False: it has corrected the offset and wants to see the bounds again.
    } while (!_offset.applyContentDimensions(0, math.max(0, _extent - viewport)));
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
