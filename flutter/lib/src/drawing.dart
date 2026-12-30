import 'dart:typed_data';
import 'dart:ui' as ui;

import 'draw_effects.dart';
import 'image.dart';
import 'image_paint.dart';
import 'shader.dart';
import 'shape.dart';
import 'text.dart';

part 'color_matrix.dart';

typedef _Draw = void Function(ui.Canvas canvas, ui.Size size, double scale, SymbolFrame? frame);

/// Commands are decoded once. Repainting a different node never calls the Swift renderer
/// or lays out these paragraphs again. An asset can survive a timeline update.
class Drawing {
  Drawing.read(WireReader reader, this._asset, this._encoded, this._programs, Drawing? previous) {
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
  final ShaderPrograms _programs;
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
  final _paragraphs = <int, (TextPainting, ui.Rect, WirePaint?)>{};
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

  void paint(ui.Canvas canvas, ui.Size size, double scale, {ui.Rect? clip, SymbolFrame? symbolFrame}) {
    canvas.clipRect(clip ?? (ui.Offset.zero & size));
    _draw(canvas, size, scale, symbolFrame);
  }

  static ui.Rect _rect(WireReader reader) => ui.Rect.fromLTWH(reader.f32(), reader.f32(), reader.f32(), reader.f32());

  _Draw _readLayer(WireReader reader) {
    final draws = <({bool plusDarker, _Draw paint})>[];
    var usesPlusDarker = false;
    var state = const _State();
    for (var count = reader.i32(); count > 0; count--) {
      final tag = reader.u8();
      if (tag == 0) {
        state = _State.read(reader, _programs);
        for (final matrix in state.filters.whereType<_ColorMatrix>()) {
          _dispose.add(matrix.dispose);
        }
        continue;
      }
      final current = state;
      usesPlusDarker |= current.plusDarker;
      final shape = tag == 1 || tag == 2 ? WireShape.readCanvas(reader, _programs, _readImagePaint, isStroke: tag == 2) : null;
      // Impeller clips a path stroke to the path bounds when blending
      // directly with an advanced mode. Blend the complete stroke on restore.
      final blendStroke = tag == 2 && current.blend.index >= ui.BlendMode.screen.index;
      final directShape = shape != null && current.filters.isEmpty && !blendStroke;
      final draw = switch (tag) {
        1 || 2 => (ui.Canvas canvas, ui.Size size, double scale, SymbolFrame? frame) {
          // Explicit gradient coordinates are in points. A style uses the path's bounds.
          if (directShape) {
            shape.paint(canvas, const ui.Size(1, 1), opacity: current.opacity, blend: current.blend, pixelRatio: scale);
          } else {
            shape!.paint(canvas, const ui.Size(1, 1), pixelRatio: scale);
          }
        },
        3 || 4 || 7 || 8 => _readText(reader, atPoint: tag == 3 || tag == 7, withPaint: tag >= 7),
        5 => _readImage(reader),
        6 => _readLayer(reader),
        9 => _readMeasuredText(reader),
        _ => throw FormatException('unknown drawing command $tag'),
      };
      draws.add((plusDarker: current.plusDarker, paint: (canvas, size, scale, frame) {
        current.paint(canvas, size, scale, frame, draw, directShape: directShape, isLayer: tag == 6);
      }));
    }
    if (usesPlusDarker) _programs.request(ShaderPrograms.plusDarker);
    return (canvas, size, scale, frame) {
      final program = usesPlusDarker ? _programs.lookup(ShaderPrograms.plusDarker) : null;
      if (program != null && PlusDarkerSurface.canCapture(size, scale)) {
        final surface = PlusDarkerSurface(program, size, scale);
        for (final draw in draws) {
          if (draw.plusDarker) {
            surface.composite((source) => draw.paint(source, size, scale, frame));
          } else {
            draw.paint(surface.canvas, size, scale, frame);
          }
        }
        surface.paint(canvas);
      } else {
        if (program != null) _programs.report('GraphicsContext.plusDarker: Canvas exceeds the capture size limit');
        for (final draw in draws) {
          draw.paint(canvas, size, scale, frame);
        }
      }
    };
  }

  _Draw _readText(WireReader reader, {required bool atPoint, required bool withPaint}) {
    final bounds = _rect(reader);
    final text = WireText.read(reader);
    final paint = withPaint ? WirePaint.read(reader, _programs, _readImagePaint) : null;
    final paragraph = atPoint ? text.layout(double.infinity) : text.layout(bounds.width + .01, height: bounds.height);
    final painting = TextPainting(text, paragraph);
    _dispose.add(painting.dispose);
    final width = paragraph.longestLine;
    final height = text.lines?.paragraphHeight(paragraph) ?? paragraph.height;
    final origin = atPoint ? bounds.topLeft - ui.Offset(bounds.width * width, bounds.height * height) : bounds.topLeft;
    return (canvas, size, scale, frame) {
      void draw() {
        canvas.save();
        canvas.translate(origin.dx, origin.dy);
        painting.paint(canvas, scale, frame);
        canvas.restore();
      }
      final ink = atPoint ? origin & ui.Size(width, height) : bounds;
      if (paint == null || !paint.paintMasked(canvas, ink, text.font.size, draw)) draw();
    };
  }

  _Draw _readMeasuredText(WireReader reader) {
    final index = reader.i32();
    if (reader.flag()) {
      final bounds = ui.Rect.fromLTWH(0, 0, reader.f32(), reader.f32());
      final withPaint = reader.flag();
      final text = WireText.read(reader);
      final painting = TextPainting(text, text.layout(bounds.width + .01, height: bounds.height));
      _dispose.add(painting.dispose);
      _paragraphs[index] = (painting, bounds, withPaint ? WirePaint.read(reader, _programs, _readImagePaint) : null);
    }
    final (painting, bounds, paint) = _paragraphs[index] ?? (throw FormatException('unknown measured paragraph $index'));
    final count = reader.i32();
    final ui.Path? clip = count == 0 ? null : ui.Path();
    for (var i = 0; i < count; i++) {
      clip!.addRect(_rect(reader));
    }
    return (canvas, _, scale, frame) {
      canvas.save();
      if (clip != null) canvas.clipPath(clip, doAntiAlias: false);
      void draw() => painting.paint(canvas, scale, frame);
      if (paint == null || !paint.paintMasked(canvas, bounds, painting.text.font.size, draw)) draw();
      canvas.restore();
    };
  }

  WireImagePaint _readImagePaint(WireReader reader) {
    final paint = WireImagePaint.read(reader, _programs.report,
        asset: (name) => _assets[name], encoded: _encoded,
        usesAsset: (name) => _assets.putIfAbsent(name, () => null), usesEncoded: _dataIds.add);
    _dispose.add(paint.dispose);
    return paint;
  }

  _Draw _readImage(WireReader reader) {
    final bounds = _rect(reader);
    final kind = reader.u8();
    if (kind == 3) return (_, _, _, _) {};
    if (kind == 0) {
      final symbol = WireSymbol.read(reader);
      _dispose.add(symbol.dispose);
      return (canvas, size, scale, frame) {
        canvas.translate(bounds.left, bounds.top);
        symbol.paint(canvas, bounds.size, frame);
      };
    }
    final picture = WireImage.read(reader, fromData: kind == 2)..readResize(reader);
    final name = picture.name;
    if (name != null) _assets[name] = null;
    if (picture.id case final id?) _dataIds.add(id);
    return (canvas, size, scale, frame) {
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
  const _State() : matrix = null, opacity = 1, blendCode = 0, clips = const [], filters = const [];

  _State.read(WireReader reader, ShaderPrograms programs)
    : matrix = _matrix(reader),
      opacity = reader.f32().clamp(0.0, 1.0),
      blendCode = reader.u8(),
      clips = List.generate(reader.i32(), (_) => _Clip.read(reader)),
      filters = List.generate(reader.i32(), (_) => _Filter.read(reader, programs));

  final Float64List? matrix;
  final double opacity;
  final int blendCode;
  bool get plusDarker => blendCode == plusDarkerBlendCode;
  ui.BlendMode get blend => plusDarker ? ui.BlendMode.srcOver : drawBlendModes[blendCode];
  final List<_Clip> clips;
  final List<_Filter> filters;

  static Float64List? _matrix(WireReader reader) {
    final a = reader.f32(), b = reader.f32(), c = reader.f32(), d = reader.f32(), x = reader.f32(), y = reader.f32();
    if (a == 1 && b == 0 && c == 0 && d == 1 && x == 0 && y == 0) return null;
    return Float64List.fromList([a, b, 0, 0, c, d, 0, 0, 0, 0, 1, 0, x, y, 0, 1]);
  }

  void paint(ui.Canvas canvas, ui.Size size, double scale, SymbolFrame? frame, _Draw draw, {required bool directShape, required bool isLayer}) {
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
        draw(canvas, size, scale, frame);
      } else {
        filters[index - 1].paint(canvas, size, () => paintSource(index - 1));
      }
    }
    if (filters.isEmpty) {
      if (!isLayer && matrix != null) canvas.transform(matrix!);
      draw(canvas, size, scale, frame);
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
  static _Filter read(WireReader reader, ShaderPrograms programs) => switch (reader.u8()) {
    0 => _Blur(reader.f32(), reader.flag()),
    1 => _Shadow(DropShadow.read(reader)),
    2 => _Projection(reader),
    3 => _Identity(),
    4 => _Shader(WireShaderEffect.readList(reader, programs)),
    5 => _Shadow(DropShadow.read(reader), options: reader.u8(), blend: drawBlendModes[reader.u8()]),
    6 => _ColorMatrix.read(reader, programs),
    final kind => throw FormatException('unknown drawing filter $kind'),
  };

  void paint(ui.Canvas canvas, ui.Size size, void Function() source);
}

class _Shader implements _Filter {
  _Shader(this.effects);
  final List<WireShaderEffect> effects;

  @override
  void paint(ui.Canvas canvas, ui.Size size, void Function() source) {
    final prepared = WireShaderEffect.prepare(effects, size);
    final saves = canvas.getSaveCount();
    WireShaderEffect.beginAll(canvas, prepared, size, 1);
    source();
    if (prepared.isNotEmpty) canvas.restoreToCount(saves);
  }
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
  _Shadow(this.shadow, {this.options = 0, this.blend = ui.BlendMode.srcOver});
  final DropShadow shadow;
  final int options;
  final ui.BlendMode blend;

  @override
  void paint(ui.Canvas canvas, ui.Size size, void Function() source) {
    final only = options & 1 != 0, above = options & 2 != 0;
    final inverted = options & 4 != 0, grouped = options & 8 == 0 && blend != ui.BlendMode.srcOver;
    if (grouped) canvas.saveLayer(null, ui.Paint());
    if (above && !only) {
      canvas.save();
      source();
      canvas.restore();
    }
    shadow.paint(canvas, ui.Offset.zero & size, source, inverted: inverted, blend: blend);
    if (!above && !only) source();
    if (grouped) canvas.restore();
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
