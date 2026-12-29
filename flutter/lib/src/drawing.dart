import 'dart:typed_data';
import 'dart:ui' as ui;

import 'draw_effects.dart';
import 'image.dart';
import 'shape.dart';
import 'text.dart';

typedef _Draw = void Function(ui.Canvas canvas, ui.Size size, double scale);

/// Commands are decoded once. Repainting a different node never calls the Swift renderer
/// or lays out these paragraphs again. An asset can survive a timeline update.
class Drawing {
  Drawing.read(WireReader reader, this._asset, this._encoded, Drawing? previous) {
    _draw = _readLayer(reader);
    if (previous != null) {
      for (final name in _assets.keys) {
        _assets[name] = previous._assets.remove(name);
      }
      previous.dispose();
    }
    refreshImages();
  }

  final ShownImage? Function(String, ShownImage?) _asset;
  final ui.Image? Function(int) _encoded;
  final _assets = <String, ShownImage?>{};
  final _dataIds = <int>{};

  // A decoded picture can arrive without a new drawing command.
  Iterable<ui.Image?> get paintedImages sync* {
    for (final asset in _assets.values) {
      yield asset?.image;
    }
    yield* _dataIds.map(_encoded);
  }

  final _dispose = <void Function()>[];
  late final _Draw _draw;

  void refreshImages() {
    for (final name in _assets.keys) {
      _assets[name] = _asset(name, _assets[name]);
    }
  }

  void dispose() {
    for (final image in _assets.values) {
      image?.dispose();
    }
    for (final release in _dispose) {
      release();
    }
  }

  void paint(ui.Canvas canvas, ui.Size size, double scale) {
    canvas.clipRect(ui.Offset.zero & size);
    _draw(canvas, size, scale);
  }

  static ui.Rect _rect(WireReader reader) => ui.Rect.fromLTWH(reader.f32(), reader.f32(), reader.f32(), reader.f32());

  _Draw _readLayer(WireReader reader) {
    final draws = <_Draw>[];
    var state = const _State();
    for (var count = reader.i32(); count > 0; count--) {
      final tag = reader.u8();
      if (tag == 0) {
        state = _State.read(reader);
        continue;
      }
      final current = state;
      final shape = tag == 1 || tag == 2 ? WireShape.readCanvas(reader, isStroke: tag == 2) : null;
      // Impeller clips a path stroke to the path bounds when blending
      // directly with an advanced mode. Blend the complete stroke on restore.
      final blendStroke = tag == 2 && current.blend.index >= ui.BlendMode.screen.index;
      final directShape = shape != null && current.filters.isEmpty && !blendStroke;
      final draw = switch (tag) {
        1 || 2 => (ui.Canvas canvas, ui.Size size, double scale) {
          // Explicit gradient coordinates are in points. A style uses the path's bounds.
          if (directShape) {
            shape.paint(canvas, const ui.Size(1, 1), opacity: current.opacity, blend: current.blend);
          } else {
            shape!.paint(canvas, const ui.Size(1, 1));
          }
        },
        3 || 4 => _readText(reader, atPoint: tag == 3),
        5 => _readImage(reader),
        6 => _readLayer(reader),
        _ => throw FormatException('unknown drawing command $tag'),
      };
      draws.add((canvas, size, scale) => current.paint(canvas, size, scale, draw, directShape: directShape, isLayer: tag == 6));
    }
    return (canvas, size, scale) {
      for (final draw in draws) {
        draw(canvas, size, scale);
      }
    };
  }

  _Draw _readText(WireReader reader, {required bool atPoint}) {
    final bounds = _rect(reader);
    final text = WireText.read(reader);
    final paragraph = atPoint ? text.layout(double.infinity) : text.layout(bounds.width + .01, height: bounds.height);
    final painting = TextPainting(text, paragraph);
    _dispose.add(painting.dispose);
    final width = paragraph.longestLine;
    final height = text.lines?.paragraphHeight(paragraph) ?? paragraph.height;
    final origin = atPoint ? bounds.topLeft - ui.Offset(bounds.width * width, bounds.height * height) : bounds.topLeft;
    return (canvas, size, scale) {
      canvas.translate(origin.dx, origin.dy);
      painting.paint(canvas, scale);
    };
  }

  _Draw _readImage(WireReader reader) {
    final bounds = _rect(reader);
    final kind = reader.u8();
    if (kind == 3) return (_, _, _) {};
    if (kind == 0) {
      final symbol = WireSymbol.read(reader);
      _dispose.add(symbol.dispose);
      return (canvas, size, scale) {
        canvas.translate(bounds.left, bounds.top);
        symbol.paint(canvas, bounds.size);
      };
    }
    final picture = WireImage.read(reader, fromData: kind == 2)..readResize(reader);
    final name = picture.name;
    if (name != null) _assets[name] = null;
    if (picture.id case final id?) _dataIds.add(id);
    return (canvas, size, scale) {
      final asset = _assets[name];
      final image = name == null ? _encoded(picture.id!) : asset?.image;
      if (image == null) return;
      canvas.translate(bounds.left, bounds.top);
      picture.paint(canvas, bounds.size, image, scale: asset?.scale ?? picture.scale);
    };
  }
}

/// A snapshot replaces the preceding drawing state. Paths in the clip array have
/// already been transformed into canvas coordinates at the time of clipping.
class _State {
  const _State() : matrix = null, opacity = 1, blend = ui.BlendMode.srcOver, clips = const [], filters = const [];

  _State.read(WireReader reader)
    : matrix = _matrix(reader),
      opacity = reader.f32().clamp(0.0, 1.0),
      blend = drawBlendModes[reader.u8()],
      clips = List.generate(reader.i32(), (_) => _Clip.read(reader)),
      filters = List.generate(reader.i32(), (_) => _Filter.read(reader));

  final Float64List? matrix;
  final double opacity;
  final ui.BlendMode blend;
  final List<_Clip> clips;
  final List<_Filter> filters;

  static Float64List? _matrix(WireReader reader) {
    final a = reader.f32(), b = reader.f32(), c = reader.f32(), d = reader.f32(), x = reader.f32(), y = reader.f32();
    if (a == 1 && b == 0 && c == 0 && d == 1 && x == 0 && y == 0) return null;
    return Float64List.fromList([a, b, 0, 0, c, d, 0, 0, 0, 0, 1, 0, x, y, 0, 1]);
  }

  void paint(ui.Canvas canvas, ui.Size size, double scale, _Draw draw, {required bool directShape, required bool isLayer}) {
    if (opacity <= 0) return;
    // A filter produces a single source. Apply opacity and blend when restoring
    // that source over the destination, not when drawing into its empty layer.
    final group = isLayer || !directShape && (opacity < 1 || blend != ui.BlendMode.srcOver);
    final save = group || !directShape || clips.isNotEmpty || matrix != null;
    if (save) canvas.save();
    for (final clip in clips) {
      clip.apply(canvas, size);
    }
    if (group) {
      canvas.saveLayer(null, ui.Paint()..blendMode = blend..color = ui.Color.fromRGBO(0, 0, 0, opacity));
    }
    void paintSource(int index) {
      if (index == 0) {
        // A child layer has recorded its inherited transform in its own state.
        if (!isLayer && matrix != null) canvas.transform(matrix!);
        draw(canvas, size, scale);
      } else {
        filters[index - 1].paint(canvas, size, () => paintSource(index - 1));
      }
    }
    if (filters.isEmpty) {
      if (!isLayer && matrix != null) canvas.transform(matrix!);
      draw(canvas, size, scale);
    } else {
      paintSource(filters.length);
    }
    if (group) canvas.restore();
    if (save) canvas.restore();
  }
}

class _Clip {
  _Clip.read(WireReader reader)
    : path = WirePath.read(reader).path,
      evenOdd = reader.flag(),
      inverse = reader.flag(),
      antialiased = reader.flag() {
    if (evenOdd) path.fillType = ui.PathFillType.evenOdd;
  }

  final ui.Path path;
  final bool evenOdd, inverse, antialiased;

  void apply(ui.Canvas canvas, ui.Size size) {
    final area = inverse ? ui.Path.combine(ui.PathOperation.difference, ui.Path()..addRect(ui.Offset.zero & size), path) : path;
    canvas.clipPath(area, doAntiAlias: antialiased);
  }
}

abstract class _Filter {
  static _Filter read(WireReader reader) => switch (reader.u8()) {
    0 => _Blur(reader.f32(), reader.flag()),
    1 => _Shadow(DropShadow.read(reader)),
    2 => _Projection(reader),
    3 => _Identity(),
    final kind => throw FormatException('unknown drawing filter $kind'),
  };

  void paint(ui.Canvas canvas, ui.Size size, void Function() source);
}

class _Blur implements _Filter {
  _Blur(this.radius, this.opaque);
  final double radius;
  final bool opaque;

  @override
  void paint(ui.Canvas canvas, ui.Size size, void Function() source) {
    // GraphicsContext.Filter.blur specifies sigma directly.
    final blur = ui.ImageFilter.blur(sigmaX: radius, sigmaY: radius, tileMode: opaque ? ui.TileMode.clamp : ui.TileMode.decal);
    canvas.saveLayer(null, ui.Paint()..imageFilter = blur);
    source();
    canvas.restore();
  }
}

class _Shadow implements _Filter {
  _Shadow(this.shadow);
  final DropShadow shadow;

  @override
  void paint(ui.Canvas canvas, ui.Size size, void Function() source) {
    canvas.save();
    canvas.translate(shadow.offset.dx, shadow.offset.dy);
    canvas.saveLayer(null, shadow.layerPaint);
    source();
    canvas.restore();
    canvas.restore();
    source();
  }
}

class _Projection implements _Filter {
  _Projection(WireReader reader)
    : matrix = Float64List.fromList([
        reader.f32(), reader.f32(), 0, reader.f32(),
        reader.f32(), reader.f32(), 0, reader.f32(),
        0, 0, 1, 0, reader.f32(), reader.f32(), 0, reader.f32(),
      ]);
  final Float64List matrix;

  @override
  void paint(ui.Canvas canvas, ui.Size size, void Function() source) {
    canvas.save();
    canvas.transform(matrix);
    source();
    canvas.restore();
  }
}

class _Identity implements _Filter {
  @override
  void paint(ui.Canvas canvas, ui.Size size, void Function() source) => source();
}
