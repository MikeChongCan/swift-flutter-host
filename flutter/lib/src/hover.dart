import 'dart:async';

import 'package:flutter/widgets.dart';

import 'host.dart';
import 'scene.dart';

/// One mouse region per host. The scene owns the transforms and clips of painted views.
class SceneHover extends StatefulWidget {
  const SceneHover(this.host, {required this.child, super.key});
  final SwiftHost host;
  final Widget child;

  @override
  State<SceneHover> createState() => _SceneHoverState();
}

class _SceneHoverState extends State<SceneHover> {
  Offset? _point;
  Map<SceneNode, Offset> _inside = {};
  (SceneNode, String)? _pending;
  Timer? _timer;
  Offset? _anchor;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    widget.host.addListener(_moved);
  }

  @override
  void dispose() {
    widget.host.removeListener(_moved);
    _timer?.cancel();
    _exit({});
    super.dispose();
  }

  // A stationary pointer may enter or leave when the view scrolls or changes.
  void _moved() {
    if (_point == null || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _inspect(_point);
    });
  }

  void _exit(Map<SceneNode, Offset> now) {
    for (final node in _inside.keys) {
      if (node.listensForHover && !now.containsKey(node)) widget.host.send(HostEvent.hover, node.id);
    }
  }

  void _inspect(Offset? point) {
    _point = point;
    final scene = widget.host.scene;
    if (_inside.isEmpty && !scene.hasPointerTargets) return;
    final now = point == null ? <SceneNode, Offset>{} : scene.pointerTargetsAt(point);
    final before = _inside;
    _exit(now);
    _inside = now;
    (SceneNode, String)? tip;
    for (final entry in now.entries) {
      final node = entry.key, local = entry.value;
      if (node.help case final message? when message.isNotEmpty) tip ??= (node, message);
      if (!node.listensForHover || before[node] == local) continue;
      widget.host.send(HostEvent.hover, node.id, before.containsKey(node) ? 2 : 1, local.dx, local.dy);
    }
    if (_pending == tip) return;
    _timer?.cancel();
    _pending = tip;
    if (_anchor != null) setState(() => _anchor = null);
    if (tip != null) {
      _timer = Timer(const Duration(milliseconds: 500), () {
        if (mounted) setState(() => _anchor = _point);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (event) => _inspect(event.localPosition),
      onHover: (event) => _inspect(event.localPosition),
      onExit: (_) => _inspect(null),
      child: Listener(
        onPointerDown: (_) => _inspect(null),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            if (_anchor case final point?)
              Positioned.fill(
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: CustomSingleChildLayout(
                      delegate: _TipPosition(point),
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: const Color(0xe6222222), borderRadius: BorderRadius.circular(6)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          child: Text(_pending!.$2, style: const TextStyle(inherit: false, color: Color(0xffffffff), fontSize: 13)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TipPosition extends SingleChildLayoutDelegate {
  const _TipPosition(this.point);
  final Offset point;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      const BoxConstraints(maxWidth: 320).enforce(constraints.loosen());

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final below = point.dy + 18;
    final y = below + childSize.height <= size.height ? below : point.dy - childSize.height - 8;
    return Offset(point.dx.clamp(0.0, size.width - childSize.width), y.clamp(0.0, size.height - childSize.height));
  }

  @override
  bool shouldRelayout(_TipPosition oldDelegate) => oldDelegate.point != point;
}
