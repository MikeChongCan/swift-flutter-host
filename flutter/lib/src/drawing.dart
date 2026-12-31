import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'draw_effects.dart';
import 'image.dart';
import 'image_paint.dart';
import 'layer_bounds.dart';
import 'shader.dart';
import 'shape.dart';
import 'text.dart';

part 'color_matrix.dart';

typedef _Draw = void Function(ui.Canvas canvas, ui.Size size, double scale, SymbolFrame? frame);
typedef _Command = ({_Draw paint, ui.Rect? Function(ui.Size size, double scale) bounds});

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

  final _texts = <TextPainting>[];
  final _symbols = <WireSymbol>[];
  final _imagePaints = <WireImagePaint>[];
  final _matrices = <_ColorMatrix>[];
  final _paragraphs = <int, (TextPainting, ui.Rect, WirePaint?)>{};
  late final _Command _draw;

  Iterable<ui.Paragraph> get retainedParagraphs sync* {
    for (final text in _texts) {
      yield* text.retainedParagraphs;
    }
    for (final symbol in _symbols) {
      yield* symbol.retainedParagraphs;
    }
  }

  Iterable<ui.Image> get retainedImages sync* {
    for (final asset in _assets.values) {
      if (asset?.image case final image?) yield image;
    }
    for (final paint in _imagePaints) {
      if (paint.retainedCrop case final image?) yield image;
    }
  }

  void refreshImages() {
    for (final name in _assets.keys) {
      _assets[name] = _asset(name, _assets[name]);
    }
  }

  void dispose() {
    for (final image in _assets.values) {
      image?.dispose();
    }
    for (final text in _texts) { text.dispose(); }
    for (final symbol in _symbols) { symbol.dispose(); }
    for (final paint in _imagePaints) { paint.dispose(); }
    for (final matrix in _matrices) { matrix.dispose(); }
  }

  ui.Rect paintBounds(ui.Size size, double scale, ui.Rect clip) =>
      _draw.bounds(size, scale)?.intersect(clip) ?? clip;

  void paint(ui.Canvas canvas, ui.Size size, double scale, {ui.Rect? clip, SymbolFrame? symbolFrame}) {
    canvas.clipRect(clip ?? (ui.Offset.zero & size));
    _draw.paint(canvas, size, scale, symbolFrame);
  }

  static ui.Rect _rect(WireReader reader) => ui.Rect.fromLTWH(reader.f32(), reader.f32(), reader.f32(), reader.f32());

  _Command _readLayer(WireReader reader) {
    final draws = <({bool plusDarker, _Command command})>[];
    var usesPlusDarker = false;
    var state = const _State();
    for (var count = reader.i32(); count > 0; count--) {
      final tag = reader.u8();
      if (tag == 0) {
        state = _State.read(reader, _programs);
        _matrices.addAll(state.filters.whereType<_ColorMatrix>());
        continue;
      }
      final current = state;
      usesPlusDarker |= current.plusDarker;
      final shape = tag == 1 || tag == 2 ? WireShape.readCanvas(reader, _programs, _readImagePaint, isStroke: tag == 2) : null;
      // Impeller clips a path stroke to the path bounds when blending
      // directly with an advanced mode. Blend the complete stroke on restore.
      final blendStroke = tag == 2 && current.blend.index >= ui.BlendMode.screen.index;
      final directShape = shape != null && current.filters.isEmpty && !blendStroke;
      final _Command draw = switch (tag) {
        1 || 2 => (
          bounds: (_, _) => shape!.paintBounds(const ui.Size(1, 1)),
          paint: (canvas, size, scale, frame) {
            // Explicit gradient coordinates are in points. A style uses the path's bounds.
            if (directShape) {
              shape.paint(canvas, const ui.Size(1, 1), opacity: current.opacity, blend: current.blend, pixelRatio: scale);
            } else {
              shape!.paint(canvas, const ui.Size(1, 1), pixelRatio: scale);
            }
          },
        ),
        3 || 4 || 7 || 8 => _readText(reader, atPoint: tag == 3 || tag == 7, withPaint: tag >= 7),
        5 => _readImage(reader),
        6 => _readLayer(reader),
        9 => _readMeasuredText(reader),
        _ => throw FormatException('unknown drawing command $tag'),
      };
      draws.add((plusDarker: current.plusDarker, command: (
        bounds: (size, scale) => current.bounds(draw, size, scale, isLayer: tag == 6),
        paint: (canvas, size, scale, frame) {
          current.paint(canvas, size, scale, frame, draw, directShape: directShape, isLayer: tag == 6);
        },
      )));
    }
    if (usesPlusDarker) _programs.request(ShaderPrograms.plusDarker);
    return (
      bounds: (size, scale) {
        var result = ui.Rect.zero;
        for (final draw in draws) {
          final bounds = draw.command.bounds(size, scale);
          if (bounds == null) return null;
          if (!bounds.isEmpty) result = result.isEmpty ? bounds : result.expandToInclude(bounds);
        }
        return result;
      },
      paint: (canvas, size, scale, frame) {
        final program = usesPlusDarker ? _programs.lookup(ShaderPrograms.plusDarker) : null;
        if (program != null && PlusDarkerSurface.canCapture(size, scale)) {
          final surface = PlusDarkerSurface(program, size, scale);
          for (final draw in draws) {
            if (draw.plusDarker) {
              surface.composite((source) => draw.command.paint(source, size, scale, frame));
            } else {
              draw.command.paint(surface.canvas, size, scale, frame);
            }
          }
          surface.paint(canvas);
        } else {
          if (program != null) _programs.report('GraphicsContext.plusDarker: Canvas exceeds the capture size limit');
          for (final draw in draws) {
            draw.command.paint(canvas, size, scale, frame);
          }
        }
      },
    );
  }

  _Command _readText(WireReader reader, {required bool atPoint, required bool withPaint}) {
    final bounds = _rect(reader);
    final text = WireText.read(reader);
    final paint = withPaint ? WirePaint.read(reader, _programs, _readImagePaint) : null;
    final paragraph = atPoint ? text.layout(double.infinity) : text.layout(bounds.width + .01, height: bounds.height);
    final painting = TextPainting(text, paragraph);
    _texts.add(painting);
    final width = paragraph.longestLine;
    final height = text.lines?.paragraphHeight(paragraph) ?? paragraph.height;
    final origin = atPoint ? bounds.topLeft - ui.Offset(bounds.width * width, bounds.height * height) : bounds.topLeft;
    return (
      bounds: (_, scale) => painting.paintBounds(scale).shift(origin),
      paint: (canvas, size, scale, frame) {
        void draw() {
          canvas.save();
          canvas.translate(origin.dx, origin.dy);
          painting.paint(canvas, scale, frame);
          canvas.restore();
        }
        final ink = atPoint ? origin & ui.Size(width, height) : bounds;
        if (paint == null || !paint.paintMasked(canvas, ink, text.font.size, draw)) draw();
      },
    );
  }

  _Command _readMeasuredText(WireReader reader) {
    final index = reader.i32();
    if (reader.flag()) {
      final bounds = ui.Rect.fromLTWH(0, 0, reader.f32(), reader.f32());
      final withPaint = reader.flag();
      final text = WireText.read(reader);
      final painting = TextPainting(text, text.layout(bounds.width + .01, height: bounds.height));
      _texts.add(painting);
      _paragraphs[index] = (painting, bounds, withPaint ? WirePaint.read(reader, _programs, _readImagePaint) : null);
    }
    final (painting, bounds, paint) = _paragraphs[index] ?? (throw FormatException('unknown measured paragraph $index'));
    final count = reader.i32();
    final ui.Path? clip = count == 0 ? null : ui.Path();
    for (var i = 0; i < count; i++) {
      clip!.addRect(_rect(reader));
    }
    return (
      bounds: (_, scale) {
        final ink = painting.paintBounds(scale);
        final area = clip?.getBounds();
        return area == null ? ink : ink.intersect(area);
      },
      paint: (canvas, _, scale, frame) {
        canvas.save();
        if (clip != null) canvas.clipPath(clip, doAntiAlias: false);
        void draw() => painting.paint(canvas, scale, frame);
        if (paint == null || !paint.paintMasked(canvas, bounds, painting.text.font.size, draw)) draw();
        canvas.restore();
      },
    );
  }

  WireImagePaint _readImagePaint(WireReader reader) {
    final paint = WireImagePaint.read(reader, _programs.report,
        asset: (name) => _assets[name], encoded: _encoded,
        usesAsset: (name) => _assets.putIfAbsent(name, () => null), usesEncoded: _dataIds.add);
    _imagePaints.add(paint);
    return paint;
  }

  _Command _readImage(WireReader reader) {
    final bounds = _rect(reader);
    final kind = reader.u8();
    if (kind == 3) return (bounds: (_, _) => ui.Rect.zero, paint: (_, _, _, _) {});
    if (kind == 0) {
      final symbol = WireSymbol.read(reader);
      _symbols.add(symbol);
      return (
        bounds: (_, _) => bounds.inflate(math.max(bounds.longestSide, symbol.size)),
        paint: (canvas, size, scale, frame) {
          canvas.translate(bounds.left, bounds.top);
          symbol.paint(canvas, bounds.size, frame);
        },
      );
    }
    final picture = WireImage.read(reader, fromData: kind == 2)..readResize(reader);
    final name = picture.name;
    if (name != null) _assets[name] = null;
    if (picture.id case final id?) _dataIds.add(id);
    ui.Image? image() => name == null ? _encoded(picture.id!) : _assets[name]?.image;
    return (
      bounds: (_, _) => image() == null ? ui.Rect.zero : bounds,
      paint: (canvas, size, scale, frame) {
        final decoded = image();
        if (decoded == null) return;
        canvas.translate(bounds.left, bounds.top);
        picture.paint(canvas, bounds.size, decoded, scale: _assets[name]?.scale ?? picture.scale);
      },
    );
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

  ui.Rect? _sourceBounds(_Command draw, ui.Size size, double scale, bool isLayer) =>
      transformBounds(draw.bounds(size, scale), isLayer ? null : matrix);

  ui.Rect? bounds(_Command draw, ui.Size size, double scale, {required bool isLayer}) {
    if (opacity <= 0) return ui.Rect.zero;
    var result = _sourceBounds(draw, size, scale, isLayer);
    for (final filter in filters) {
      result = filter.bounds(result);
    }
    for (final clip in clips) {
      final area = clip.bounds(size);
      if (area.isFinite) result = result?.intersect(area) ?? area;
    }
    return result;
  }

  void paint(ui.Canvas canvas, ui.Size size, double scale, SymbolFrame? frame, _Command draw, {required bool directShape, required bool isLayer}) {
    if (opacity <= 0) return;
    // A filter produces a single source. Apply opacity and blend when restoring
    // that source over the destination, not when drawing into its empty layer.
    final group = isLayer || !directShape && (opacity < 1 || blend != ui.BlendMode.srcOver);
    final save = group || !directShape || clips.isNotEmpty || matrix != null;
    if (save) canvas.save();
    for (final clip in clips) {
      clip.apply(canvas, size);
    }
    void paintDraw() {
      // A child layer has recorded its inherited transform in its own state.
      if (!isLayer && matrix != null) canvas.transform(matrix!);
      draw.paint(canvas, size, scale, frame);
    }
    if (!group && filters.isEmpty) {
      paintDraw();
    } else {
      final extents = [_sourceBounds(draw, size, scale, isLayer)];
      for (final filter in filters) {
        extents.add(filter.bounds(extents.last));
      }
      void paintSource(int index) {
        if (index == 0) {
          paintDraw();
        } else {
          filters[index - 1].paint(canvas, size, extents[index - 1], extents[index], () => paintSource(index - 1));
        }
      }
      if (group) {
        paintLayer(canvas, layerArea(canvas, size, extents.last),
            ui.Paint()..blendMode = blend..color = ui.Color.fromRGBO(0, 0, 0, opacity), () => paintSource(filters.length));
      } else {
        paintSource(filters.length);
      }
    }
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
  late final ui.Rect _bounds = path.getBounds();

  ui.Rect bounds(ui.Size size) => (inverse ? ui.Offset.zero & size : _bounds).inflate(antialiased ? 1 : 0);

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

  ui.Rect? bounds(ui.Rect? source) => source;

  void paint(ui.Canvas canvas, ui.Size size, ui.Rect? input, ui.Rect? output, void Function() source);
}

class _Shader extends _Filter {
  _Shader(this.effects);
  final List<WireShaderEffect> effects;

  @override
  ui.Rect? bounds(ui.Rect? source) => effects.isEmpty ? source : null;

  @override
  void paint(ui.Canvas canvas, ui.Size size, ui.Rect? input, ui.Rect? output, void Function() source) {
    final prepared = WireShaderEffect.prepare(effects, size);
    final saves = canvas.getSaveCount();
    WireShaderEffect.beginAll(canvas, prepared, size, 1);
    source();
    if (prepared.isNotEmpty) canvas.restoreToCount(saves);
  }
}

class _Blur extends _Filter {
  _Blur(this.radius, this.opaque);
  final double radius;
  final bool opaque;

  @override
  ui.Rect? bounds(ui.Rect? source) => source == null || source.isEmpty ? source : source.inflate(radius * 3);

  @override
  void paint(ui.Canvas canvas, ui.Size size, ui.Rect? input, ui.Rect? output, void Function() source) {
    // GraphicsContext.Filter.blur specifies sigma directly.
    final blur = ui.ImageFilter.blur(sigmaX: radius, sigmaY: radius, tileMode: opaque ? ui.TileMode.clamp : ui.TileMode.decal);
    paintLayer(canvas, layerArea(canvas, size, output), ui.Paint()..imageFilter = blur, source);
  }
}

class _Shadow extends _Filter {
  _Shadow(this.shadow, {this.options = 0, this.blend = ui.BlendMode.srcOver});
  final DropShadow shadow;
  final int options;
  final ui.BlendMode blend;
  bool get _only => options & 1 != 0;
  bool get _above => options & 2 != 0;
  bool get _inverted => options & 4 != 0;
  bool get _grouped => options & 8 == 0 && blend != ui.BlendMode.srcOver;

  @override
  ui.Rect? bounds(ui.Rect? source) {
    if (shadow.color.a == 0) return _only ? ui.Rect.zero : source;
    if (_inverted) {
      if (!_grouped || blend != ui.BlendMode.srcATop) return null;
      // Keep the inverted mask's blur samples around the source even when
      // source-atop limits the restored image to the source itself.
      return _only || source?.isEmpty == true ? ui.Rect.zero : source?.inflate(shadow.radius * 3);
    }
    if (source == null || source.isEmpty) return source;
    final cast = source.inflate(shadow.radius * 3).shift(shadow.offset);
    return _only ? cast : source.expandToInclude(cast);
  }

  @override
  void paint(ui.Canvas canvas, ui.Size size, ui.Rect? input, ui.Rect? output, void Function() source) {
    void paintShadow() {
      if (_above && !_only) {
        canvas.save();
        source();
        canvas.restore();
      }
      if (shadow.color.a > 0 && (_inverted || input?.isEmpty != true)) {
        // Offset before clipping to the active canvas. Even a source outside
        // that clip can cast a shadow into it.
        final area = _inverted && output == null ? ui.Offset.zero & size :
            input ?? layerArea(canvas, size, null).shift(-shadow.offset);
        shadow.paint(canvas, area, source, inverted: _inverted, blend: blend);
      }
      if (!_above && !_only) source();
    }
    if (_grouped) {
      paintLayer(canvas, layerArea(canvas, size, output), ui.Paint(), paintShadow);
    } else {
      paintShadow();
    }
  }
}

class _Projection extends _Filter {
  _Projection(WireReader reader)
    : matrix = Float64List.fromList([
        reader.f32(), reader.f32(), 0, reader.f32(),
        reader.f32(), reader.f32(), 0, reader.f32(),
        0, 0, 1, 0, reader.f32(), reader.f32(), 0, reader.f32(),
      ]);
  final Float64List matrix;

  @override
  ui.Rect? bounds(ui.Rect? source) => transformBounds(source, matrix);

  @override
  void paint(ui.Canvas canvas, ui.Size size, ui.Rect? input, ui.Rect? output, void Function() source) {
    canvas.save();
    canvas.transform(matrix);
    source();
    canvas.restore();
  }
}

class _Identity extends _Filter {
  @override
  void paint(ui.Canvas canvas, ui.Size size, ui.Rect? input, ui.Rect? output, void Function() source) => source();
}
