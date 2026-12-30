import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

import 'scene.dart';

typedef GestureGeometry = ({ui.FlutterView view, ui.Size viewport, Matrix4 toWindow, List<ui.Path> clips});

/// Tracks the mounted SwiftView render objects and mirrors the scene's live
/// exclusion region to the native FlutterView. The channel owns no gestures.
class SystemGestureExclusions {
  SystemGestureExclusions(this.report);

  static const channel = MethodChannel('dev.swift_host/system_gestures');
  final void Function(String) report;
  final _views = <Object, GestureGeometry? Function(void Function(String))>{};
  List<ui.Rect>? _sent;
  List<ui.Rect> _applied = const [];
  double _pixelRatio = 1;
  int _revision = 0;
  bool _active = true, _closed = false, _missingPlugin = false, _needsUpdate = false, _listening = false;

  void attach() {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    _listening = true;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'invalidate') invalidate();
    });
  }

  void track(Object owner, GestureGeometry? Function(void Function(String)) geometry) => _views[owner] = geometry;

  void untrack(Object owner) {
    if (_views.remove(owner) != null && _views.isEmpty) _clear();
  }

  void invalidate() {
    if (_closed || !_active) return;
    // Keep the fact that the platform may own exclusions until the next update.
    _revision++;
    _applied = const [];
    _needsUpdate = true;
    WidgetsBinding.instance.scheduleFrame();
  }

  void setActive(bool active) {
    if (active == _active || _closed) return;
    _active = active;
    if (active) {
      invalidate();
    } else {
      _clear();
    }
  }

  void close() {
    _clear();
    _closed = true;
    _views.clear();
    if (_listening) channel.setMethodCallHandler(null);
  }

  void _clear() {
    _applied = const [];
    if (_sent == null) return;
    _sent = null;
    final revision = ++_revision;
    unawaited(_call('clear', null, revision));
  }

  /// SwiftUI's horizontal recognizers otherwise yield to Back in these strips.
  bool excludesBackAt(ui.Offset windowPoint) => _applied.any((rect) => rect.contains(windowPoint * _pixelRatio));

  /// Called after Flutter's layout and paint, including retained layers and
  /// Flutter route transitions where Swift may have no new batch.
  void update(Scene scene) {
    if (!_active || _closed || _views.isEmpty || !scene.hasSystemGestureRequests) {
      _clear();
      return;
    }
    if (defaultTargetPlatform != TargetPlatform.android) {
      report('defersSystemGestures: this Flutter platform cannot exclude system gestures');
      return;
    }
    if (scene.hasVerticalSystemGestureRequests) {
      report('defersSystemGestures: Android reserves its top and bottom system gestures');
    }
    if (_missingPlugin || !scene.hasBackGestureRequests) {
      _clear();
      return;
    }

    bool hasView = false;
    final rects = <ui.Rect>{};
    for (final read in _views.values) {
      final geometry = read(report);
      if (geometry == null) continue;
      final (:view, :viewport, :toWindow, :clips) = geometry;
      if (view.viewId != view.platformDispatcher.implicitView?.viewId) {
        report('defersSystemGestures: Android gesture exclusion requires the implicit Flutter view');
        continue;
      }
      hasView = true;
      _pixelRatio = view.devicePixelRatio;
      try {
        rects.addAll(scene.systemGestureExclusionRects(viewport: viewport, view: view,
          toWindow: toWindow, enclosingClips: clips, report: report));
      } on StateError {
        report('defersSystemGestures: the visible clip could not be converted to Android exclusion rectangles');
      }
    }
    if (!hasView) {
      _clear();
      return;
    }
    final next = rects.toList();
    if (!_needsUpdate && listEquals(_sent, next)) return;
    _needsUpdate = false;
    _sent = next;
    _applied = const [];
    final values = next.map((r) => [r.left.toInt(), r.top.toInt(), r.right.toInt(), r.bottom.toInt()]).toList();
    unawaited(_call('update', values, ++_revision));
  }

  Future<void> _call(String method, List<List<int>>? values, int revision) async {
    try {
      final reply = await channel.invokeMapMethod<String, Object?>(method, values);
      if (_closed || revision != _revision || reply == null) return;
      if (reply['rects'] case final List<Object?> rects) {
        _applied = [for (final entry in rects)
          if (entry case [int left, int top, int right, int bottom])
            ui.Rect.fromLTRB(left.toDouble(), top.toDouble(), right.toDouble(), bottom.toDouble())];
      }
      if (reply['reason'] case final String reason) report('defersSystemGestures: $reason');
    } on MissingPluginException {
      if (_closed || revision != _revision) return;
      _missingPlugin = true;
      _sent = null;
      report('defersSystemGestures: the native Flutter host has no Android gesture exclusion bridge');
    } on PlatformException catch (error) {
      if (!_closed && revision == _revision) report('defersSystemGestures: Android rejected the exclusion request (${error.code})');
    }
  }
}

GestureGeometry? readGestureGeometry(RenderBox box, ui.FlutterView view, void Function(String) report) {
  if (!box.attached || !box.hasSize || box.size.isEmpty) return null;
  final clips = <ui.Path>[];
  for (RenderObject child = box; child.parent != null; child = child.parent!) {
    final parent = child.parent!;
    if (!parent.paintsChild(child) ||
        (parent is RenderIgnorePointer && parent.ignoring) ||
        (parent is RenderAbsorbPointer && parent.absorbing)) return null;
    if (parent is RenderShaderMask) {
      report('defersSystemGestures: a Flutter shader mask cannot define an Android exclusion region');
      return null;
    }
    final bounds = parent.describeApproximatePaintClip(child);
    if (bounds == null) continue;
    final path = switch (parent) {
      RenderClipPath(:final clipper, :final size) => clipper?.getClip(size) ?? (ui.Path()..addRect(bounds)),
      RenderClipOval(:final clipper, :final size) => ui.Path()..addOval(clipper?.getClip(size) ?? bounds),
      RenderClipRRect(:final clipper, :final borderRadius, :final textDirection, :final size) =>
        ui.Path()..addRRect(clipper?.getClip(size) ?? borderRadius.resolve(textDirection).toRRect(ui.Offset.zero & size)),
      RenderClipRSuperellipse(:final clipper, :final borderRadius, :final textDirection, :final size) =>
        ui.Path()..addRSuperellipse(clipper?.getClip(size) ?? borderRadius.resolve(textDirection).toRSuperellipse(ui.Offset.zero & size)),
      RenderPhysicalShape(:final clipper, :final size) => clipper?.getClip(size) ?? (ui.Path()..addRect(bounds)),
      RenderPhysicalModel(:final shape, :final borderRadius, :final size) => switch (shape) {
        BoxShape.circle => ui.Path()..addOval(ui.Offset.zero & size),
        BoxShape.rectangle => ui.Path()..addRRect((borderRadius ?? BorderRadius.zero).toRRect(ui.Offset.zero & size)),
      },
      _ => ui.Path()..addRect(bounds),
    };
    clips.add(path.transform(parent.getTransformTo(null).storage));
  }
  return (view: view, viewport: box.size, toWindow: box.getTransformTo(null), clips: clips);
}
