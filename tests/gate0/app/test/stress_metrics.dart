import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/rendering.dart' show ClipPathLayer, ClipRectLayer, ClipRRectLayer,
    ClipRSuperellipseLayer, ContainerLayer, Layer, Matrix4, PictureLayer, RendererBinding;
import 'package:flutter_test/flutter_test.dart' show AutomatedTestWidgetsFlutterBinding;
import 'package:swift_host/swift_host.dart' show SceneProfile, SwiftHost, SwiftHostBinding;

/// Instrument Flutter's real picture recording, including the editor widgets.
/// Weak keys keep measurements on retained pictures without keeping them alive.
class StressBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  void drawFrame() {
    final host = SwiftHostBinding.host;
    if (host != null) host.scene.profile ??= SceneProfile();
    super.drawFrame();
  }

  @override
  PictureRecorder createPictureRecorder() => _Recorder(super.createPictureRecorder());

  @override
  Canvas createCanvas(PictureRecorder recorder) => recorder is _Recorder
      ? _Canvas(super.createCanvas(recorder.native), recorder.log)
      : super.createCanvas(recorder);
}

class _Recording {
  final layers = <(Rect?, Rect)>[];
  int nestedPictures = 0;
}

final _logs = Expando<_Recording>();

class _Recorder implements PictureRecorder {
  _Recorder(this.native);
  final PictureRecorder native;
  final log = _Recording();

  @override
  bool get isRecording => native.isRecording;

  @override
  Picture endRecording() {
    final picture = native.endRecording();
    _logs[picture] = log;
    return picture;
  }
}

// Keep every operation on the native canvas. In particular, a recording-only
// test double would neither draw images nor maintain the real clip stack.
class _Canvas implements Canvas {
  _Canvas(this.canvas, this.log);
  final Canvas canvas;
  final _Recording log;

  @override
  void saveLayer(Rect? bounds, Paint paint) {
    final rect = bounds == null ? null : MatrixUtils.transformRect(Matrix4.fromFloat64List(getTransform()), bounds);
    log.layers.add((rect, getDestinationClipBounds()));
    canvas.saveLayer(bounds, paint);
  }

  @override
  void drawPicture(Picture picture) {
    // Private recorders, e.g. cached sheet backdrops, bypass createCanvas.
    log.nestedPictures++;
    canvas.drawPicture(picture);
  }

  @override
  void save() => canvas.save();
  @override
  void restore() => canvas.restore();
  @override
  void restoreToCount(int count) => canvas.restoreToCount(count);
  @override
  int getSaveCount() => canvas.getSaveCount();
  @override
  void translate(double dx, double dy) => canvas.translate(dx, dy);
  @override
  void scale(double sx, [double? sy]) => canvas.scale(sx, sy);
  @override
  void rotate(double radians) => canvas.rotate(radians);
  @override
  void skew(double sx, double sy) => canvas.skew(sx, sy);
  @override
  void transform(Float64List matrix4) => canvas.transform(matrix4);
  @override
  Float64List getTransform() => canvas.getTransform();
  @override
  void clipRect(Rect rect, {ClipOp clipOp = ClipOp.intersect, bool doAntiAlias = true}) =>
      canvas.clipRect(rect, clipOp: clipOp, doAntiAlias: doAntiAlias);
  @override
  void clipRRect(RRect rect, {bool doAntiAlias = true}) => canvas.clipRRect(rect, doAntiAlias: doAntiAlias);
  @override
  void clipRSuperellipse(RSuperellipse rect, {bool doAntiAlias = true}) => canvas.clipRSuperellipse(rect, doAntiAlias: doAntiAlias);
  @override
  void clipPath(Path path, {bool doAntiAlias = true}) => canvas.clipPath(path, doAntiAlias: doAntiAlias);
  @override
  Rect getLocalClipBounds() => canvas.getLocalClipBounds();
  @override
  Rect getDestinationClipBounds() => canvas.getDestinationClipBounds();
  @override
  void drawColor(Color color, BlendMode mode) => canvas.drawColor(color, mode);
  @override
  void drawLine(Offset from, Offset to, Paint paint) => canvas.drawLine(from, to, paint);
  @override
  void drawPaint(Paint paint) => canvas.drawPaint(paint);
  @override
  void drawRect(Rect rect, Paint paint) => canvas.drawRect(rect, paint);
  @override
  void drawRRect(RRect rect, Paint paint) => canvas.drawRRect(rect, paint);
  @override
  void drawDRRect(RRect outer, RRect inner, Paint paint) => canvas.drawDRRect(outer, inner, paint);
  @override
  void drawRSuperellipse(RSuperellipse rect, Paint paint) => canvas.drawRSuperellipse(rect, paint);
  @override
  void drawOval(Rect rect, Paint paint) => canvas.drawOval(rect, paint);
  @override
  void drawCircle(Offset center, double radius, Paint paint) => canvas.drawCircle(center, radius, paint);
  @override
  void drawArc(Rect rect, double start, double sweep, bool center, Paint paint) => canvas.drawArc(rect, start, sweep, center, paint);
  @override
  void drawPath(Path path, Paint paint) => canvas.drawPath(path, paint);
  @override
  void drawImage(Image image, Offset offset, Paint paint) => canvas.drawImage(image, offset, paint);
  @override
  void drawImageRect(Image image, Rect src, Rect dst, Paint paint) => canvas.drawImageRect(image, src, dst, paint);
  @override
  void drawImageNine(Image image, Rect center, Rect dst, Paint paint) => canvas.drawImageNine(image, center, dst, paint);
  @override
  void drawParagraph(Paragraph paragraph, Offset offset) => canvas.drawParagraph(paragraph, offset);
  @override
  void drawPoints(PointMode mode, List<Offset> points, Paint paint) => canvas.drawPoints(mode, points, paint);
  @override
  void drawRawPoints(PointMode mode, Float32List points, Paint paint) => canvas.drawRawPoints(mode, points, paint);
  @override
  void drawVertices(Vertices vertices, BlendMode mode, Paint paint) => canvas.drawVertices(vertices, mode, paint);
  @override
  void drawAtlas(Image image, List<RSTransform> transforms, List<Rect> rects, List<Color>? colors,
      BlendMode? mode, Rect? cull, Paint paint) => canvas.drawAtlas(image, transforms, rects, colors, mode, cull, paint);
  @override
  void drawRawAtlas(Image image, Float32List transforms, Float32List rects, Int32List? colors,
      BlendMode? mode, Rect? cull, Paint paint) => canvas.drawRawAtlas(image, transforms, rects, colors, mode, cull, paint);
  @override
  void drawShadow(Path path, Color color, double elevation, bool transparent) => canvas.drawShadow(path, color, elevation, transparent);
}

int _pixels(Rect rect) => rect.isEmpty ? 0 :
    (rect.right.ceil() - rect.left.floor()) * (rect.bottom.ceil() - rect.top.floor());

class _Frame {
  int pictures = 0, nested = 0, missing = 0, layers = 0, requested = 0, visible = 0, unbounded = 0;

  // The root transform already includes the device pixel ratio. Apply each
  // offset anew so a retained sheet moving into view incurs its visible cost.
  void visit(Layer layer, Matrix4 transform, Rect clip) {
    if (layer is PictureLayer) {
      final picture = layer.picture;
      if (picture == null) return;
      final log = _logs[picture];
      if (log == null) {
        missing++;
        return;
      }
      pictures++;
      nested += log.nestedPictures;
      for (final (area, bounds) in log.layers) {
        layers++;
        if (area != null && area.isFinite && area.isEmpty) continue;
        final rect = area == null || !area.isFinite ? null : MatrixUtils.transformRect(transform, area);
        final active = clip.intersect(MatrixUtils.transformRect(transform, bounds));
        if (rect == null || !rect.isFinite) {
          unbounded++;
          visible += _pixels(active);
        } else {
          requested += _pixels(rect);
          visible += _pixels(rect.intersect(active));
        }
      }
    }
    if (layer is! ContainerLayer) return;
    final local = switch (layer) {
      ClipRectLayer() => layer.clipRect,
      ClipRRectLayer() => layer.clipRRect?.outerRect,
      ClipRSuperellipseLayer() => layer.clipRSuperellipse?.outerRect,
      ClipPathLayer() => layer.clipPath?.getBounds(),
      _ => null,
    };
    if (local != null) clip = clip.intersect(MatrixUtils.transformRect(transform, local));
    for (var child = layer.firstChild; child != null; child = child.nextSibling) {
      final next = transform.clone();
      layer.applyTransform(child, next);
      visit(child, next, clip);
    }
  }
}

({int count, int area, int visible}) recordedLayerArea() {
  final view = RendererBinding.instance.renderViews.single;
  final frame = _Frame()..visit(view.debugLayer!, Matrix4.identity(), view.paintBounds);
  return (count: frame.layers, area: frame.requested, visible: frame.visible);
}

/// Call after a completed pump. These are visible saveLayer request rectangles
/// from framework pictures, not GPU allocations or compositor filter passes.
class StressMetrics {
  StressMetrics(this.host);
  final SwiftHost host;
  int framePictures = 0, _peakPictures = 0;
  int _samples = 0, _missing = 0, _nested = 0, _unbounded = 0;
  int _peakRequested = 0, _peakVisible = 0, _peakLayers = 0, _nodes = 0, _images = 0, _fields = 0;
  int _decoded = 0, _glass = 0, _overCount = 0, _overNodes = 0;
  double _screens = 0, _requestedScreens = 0;

  void sample() {
    final view = RendererBinding.instance.renderViews.single;
    final viewport = view.paintBounds;
    if (viewport.isEmpty || !viewport.isFinite) throw StateError('Invalid test viewport $viewport');
    final frame = _Frame()..visit(view.debugLayer!, Matrix4.identity(), viewport);
    _samples++;
    framePictures = frame.pictures;
    _peakPictures = math.max(_peakPictures, framePictures);
    _missing += frame.missing + (frame.pictures == 0 ? 1 : 0);
    _nested = math.max(_nested, frame.nested);
    _unbounded += frame.unbounded;
    _peakRequested = math.max(_peakRequested, frame.requested);
    _peakVisible = math.max(_peakVisible, frame.visible);
    _peakLayers = math.max(_peakLayers, frame.layers);
    _screens = math.max(_screens, frame.visible / _pixels(viewport));
    _requestedScreens = math.max(_requestedScreens, frame.requested / _pixels(viewport));

    final scene = host.scene;
    _nodes = math.max(_nodes, scene.nodes.length);
    _images = math.max(_images, scene.nodes.values.where((node) => node.image != null).length);
    _fields = math.max(_fields, scene.fields.length);
    _decoded = math.max(_decoded, scene.dataImageBytes);
    _glass = math.max(_glass, scene.profile?.glassBytes ?? 0);

    // Allow one layer per 32 pt square and one node per 12 pt square, plus
    // fixed window chrome. Recompute on every resize, including rotations.
    final points = view.size.width * view.size.height;
    if (frame.layers > 8 + (points / (32 * 32)).ceil()) _overCount++;
    if (scene.nodes.length > 64 + (points / (12 * 12)).ceil()) _overNodes++;
  }

  void finish(void Function(String, bool, Object) check) {
    final scene = host.scene, stats = scene.profile;
    final recording = stats?.recording.elapsedMicroseconds ?? 0;
    check('host-paint', _samples > 0 && _missing == 0 && _nested == 0 && recording > 0,
        'samples=$_samples missing=$_missing peakPictures=$_peakPictures peakNestedPictures=$_nested sceneRecordingUs=$recording '
        'paragraphs=${stats?.paragraphs} liveBlurs=${stats?.liveBlurs}');
    check('host-layers', _unbounded == 0 && _overCount == 0,
        'peakSaveLayers=$_peakLayers unbounded=$_unbounded overCount=$_overCount');
    check('host-area', _screens <= 4 && _requestedScreens <= 4,
        'peakRequestedPixels=$_peakRequested peakVisibleLayerPixels=$_peakVisible '
        'requestedScreens=${_requestedScreens.toStringAsFixed(3)}/4 peakScreens=${_screens.toStringAsFixed(3)}/4');
    check('host-scene', _nodes > 1 && _overNodes == 0,
        'peakNodes=$_nodes overBudget=$_overNodes peakImageNodes=$_images peakFields=$_fields '
        'peakDataImageBytes=$_decoded peakGlassBytes=$_glass shaderRequests=${scene.shaderRequests}');
  }
}
