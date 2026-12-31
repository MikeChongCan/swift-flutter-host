import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'material_bounds.dart';
import 'text.dart';

part 'symbol_paint.dart';

/// A picture of the app's asset catalog.
class CatalogImage {
  const CatalogImage({required this.size, required this.isTemplate, required this.files});

  /// In points. Swift lays out with it.
  final ui.Size size;
  final bool isTemplate;

  /// The scale of each file and its key in the bundle, the smallest scale first.
  final List<(double, String)> files;

  /// The smallest file that is sharp on a screen, else the largest.
  (double, String) file(double pixelRatio) => files.firstWhere((file) => file.$1 >= pixelRatio, orElse: () => files.last);
}

/// The app's pictures, as `tools/image-assets` has made them from its asset catalogs. Swift must know every size before its first layout, so
/// the app loads the list before it attaches.
class ImageCatalog {
  const ImageCatalog(this.images, {this.bundle});

  final Map<String, CatalogImage> images;
  final AssetBundle? bundle;

  static const empty = ImageCatalog({});

  /// Reads the list; the pictures are loaded when they are shown. `folder` is what `tools/image-assets` has written to.
  static Future<ImageCatalog> load({String folder = 'assets/swift_images', AssetBundle? bundle}) async {
    final list = jsonDecode(await (bundle ?? rootBundle).loadString('$folder/index.json', cache: false)) as Map<String, dynamic>;
    if (list['version'] != 1) throw FormatException('$folder/index.json has the version ${list['version']}, not 1: run tools/image-assets again');
    return ImageCatalog({
      for (final MapEntry(key: name, value: image as Map<String, dynamic>) in (list['images'] as Map<String, dynamic>).entries)
        name: CatalogImage(
          size: ui.Size((image['width'] as num).toDouble(), (image['height'] as num).toDouble()),
          isTemplate: image['template'] as bool,
          files: [
            for (final MapEntry(key: scale, value: file) in (image['files'] as Map<String, dynamic>).entries) (double.parse(scale), '$folder/$file'),
          ]..sort((a, b) => a.$1.compareTo(b.$1)),
        ),
    }, bundle: bundle);
  }

  /// The list for Swift (`sf_attach_info.images`), nothing without a picture.
  Uint8List encode() {
    if (images.isEmpty) return Uint8List(0);
    final result = BytesBuilder();
    void number(void Function(ByteData data) set) {
      final data = ByteData(4);
      set(data);
      result.add(data.buffer.asUint8List());
    }

    number((data) => data.setUint32(0, images.length, Endian.little));
    for (final MapEntry(key: name, value: image) in images.entries) {
      final text = utf8.encode(name);
      number((data) => data.setUint32(0, text.length, Endian.little));
      result.add(text);
      number((data) => data.setFloat32(0, image.size.width, Endian.little));
      number((data) => data.setFloat32(0, image.size.height, Endian.little));
      result.addByte(image.isTemplate ? 1 : 0);
    }
    return result.takeBytes();
  }
}

/// A picture while a node shows it. Flutter's image cache shares it between nodes.
class ShownImage {
  ShownImage(this.key, this.scale, AssetBundle? bundle, {required VoidCallback onLoaded, required void Function(Object error) onError}) {
    _listener = ImageStreamListener((info, _) {
      _info?.dispose();
      _info = info;
      onLoaded();
    }, onError: (error, _) => onError(error));
    _stream = ExactAssetImage(key, scale: scale, bundle: bundle).resolve(ImageConfiguration.empty)..addListener(_listener);
  }

  final String key;
  final double scale;
  late final ImageStream _stream;
  late final ImageStreamListener _listener;
  ImageInfo? _info;

  /// Null until it is loaded.
  ui.Image? get image => _info?.image;

  void dispose() {
    _stream.removeListener(_listener);
    _info?.dispose();
    _info = null;
  }
}

/// One decode per Swift resource, shared by every node that uses it.
class EncodedPicture {
  EncodedPicture(Uint8List bytes, VoidCallback onLoaded, void Function(Object) onError) {
    decodeImageFromList(bytes).then((decoded) {
      if (_disposed) {
        decoded.dispose();
        return;
      }
      image = decoded;
      onLoaded();
    }, onError: (Object error) {
      if (!_disposed) onError(error);
    });
  }

  ui.Image? image;
  bool _disposed = false;

  void dispose() {
    _disposed = true;
    image?.dispose();
    image = null;
  }
}

ui.Image cropImageRegion(ui.Image image, ui.Rect source, {ui.FilterQuality quality = ui.FilterQuality.low}) {
  final recorder = ui.PictureRecorder();
  final width = source.width.ceil(), height = source.height.ceil();
  final paint = ui.Paint()..isAntiAlias = false..filterQuality = quality;
  ui.Canvas(recorder).drawImageRect(image, source, ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), paint);
  final picture = recorder.endRecording();
  try {
    return picture.toImageSync(width, height);
  } finally {
    picture.dispose();
  }
}

ui.ImageShader repeatingImageShader(ui.Image image, ui.Offset origin, double scaleX, double scaleY) {
  final matrix = Float64List(16)
    ..[0] = scaleX
    ..[5] = scaleY
    ..[10] = 1
    ..[12] = origin.dx
    ..[13] = origin.dy
    ..[15] = 1;
  return ui.ImageShader(image, ui.TileMode.repeated, ui.TileMode.repeated, matrix);
}

/// A picture of the catalog or an encoded resource as Swift describes it.
class WireImage {
  WireImage.read(WireReader reader, {bool fromData = false})
    : name = fromData ? null : reader.string(),
      id = fromData ? reader.i32() : null,
      scale = fromData ? reader.f32() : 1,
      tint = reader.flag() ? ui.Color(reader.u32()) : null;

  final String? name;
  final int? id;
  final double scale;
  bool tile = false;
  EdgeInsets caps = EdgeInsets.zero;

  void readResize(WireReader reader) {
    tile = reader.flag();
    caps = EdgeInsets.fromLTRB(reader.f32(), reader.f32(), reader.f32(), reader.f32());
  }

  /// Every pixel gets this colour; the picture gives the opacity.
  final ui.Color? tint;

  /// Fills the node: Swift has made it as large as the picture, or as large as a `resizable` one shall be.
  void paint(ui.Canvas canvas, ui.Size size, ui.Image image, {double scale = 1, double opacity = 1}) {
    if (size.isEmpty || !size.isFinite || !scale.isFinite || scale <= 0) return;
    final paint = ui.Paint()..filterQuality = ui.FilterQuality.medium;
    if (opacity < 1) paint.color = ui.Color.fromRGBO(0, 0, 0, opacity);
    if (tint case final tint?) paint.colorFilter = ui.ColorFilter.mode(tint, ui.BlendMode.srcIn);
    final bounds = ui.Offset.zero & size;
    if (caps == EdgeInsets.zero) {
      if (tile) {
        // Even a one-pixel pattern takes one draw, independent of the destination area.
        final unit = 1 / scale;
        final shader = repeatingImageShader(image, ui.Offset.zero, unit, unit);
        _paintTiling(canvas, bounds, paint, shader);
      } else {
        canvas.drawImageRect(image, ui.Offset.zero & ui.Size(image.width.toDouble(), image.height.toDouble()), bounds, paint);
      }
      return;
    }
    // Adjacent slices share an edge. Two half-covered pixels would otherwise
    // leave a translucent seam when their caps shrink to fractional points.
    paint
      ..isAntiAlias = false
      ..filterQuality = ui.FilterQuality.low;
    final clip = tile ? canvas.getLocalClipBounds().intersect(bounds) : bounds;
    if (clip.isEmpty || !clip.isFinite) return;
    final x = _slices(image.width, size.width, caps.left, caps.right, scale);
    final y = _slices(image.height, size.height, caps.top, caps.bottom, scale);
    for (final column in x) {
      for (final row in y) {
        final source = ui.Rect.fromLTRB(column.start, row.start, column.end, row.end);
        final target = ui.Rect.fromLTRB(column.left, row.left, column.right, row.right);
        final visible = target.intersect(clip);
        if (visible.isEmpty || source.isEmpty) continue;
        if (!column.repeat && !row.repeat) {
          canvas.drawImageRect(image, source, target, paint);
          continue;
        }
        final width = column.repeat ? source.width / scale : target.width;
        final height = row.repeat ? source.height / scale : target.height;
        // Keep the phase of the original tile grid even if the clip starts
        // halfway through a tile. Never advance a floating-point coordinate
        // until it reaches the far edge of an unbounded destination.
        final left = visible.left - (visible.left - target.left) % width;
        final top = visible.top - (visible.top - target.top) % height;
        final nx = ((visible.right - left) / width).ceilToDouble();
        final ny = ((visible.bottom - top) / height).ceilToDouble();
        if (nx <= 0 || ny <= 0) continue;
        if (nx * ny > 256 || !nx.isFinite || !ny.isFinite) {
          _pattern(canvas, image, source, visible, target.topLeft, width, height, paint);
          continue;
        }
        for (var ix = 0; ix < nx; ix++) {
          for (var iy = 0; iy < ny; iy++) {
            final dx = left + ix * width, dy = top + iy * height;
            final w = math.min(width, target.right - dx), h = math.min(height, target.bottom - dy);
            if (w <= 0 || h <= 0) continue;
            final crop = ui.Rect.fromLTWH(source.left, source.top, source.width * (w / width), source.height * (h / height));
            canvas.drawImageRect(image, crop, ui.Rect.fromLTWH(dx, dy, w, h), paint);
          }
        }
      }
    }
  }

  // For dense grids repeat just this slice on the GPU. The intermediate
  // texture is bounded by the source image, independent of destination size.
  static void _pattern(ui.Canvas canvas, ui.Image image, ui.Rect source, ui.Rect visible,
      ui.Offset origin, double width, double height, ui.Paint paint) {
    final cell = cropImageRegion(image, source);
    final shader = repeatingImageShader(cell, origin, width / cell.width, height / cell.height);
    _paintTiling(canvas, visible, paint, shader);
    cell.dispose();
  }

  static void _paintTiling(ui.Canvas canvas, ui.Rect bounds, ui.Paint paint, ui.ImageShader shader) {
    // A repeating pattern can span a huge layout rectangle. Let the raster
    // target supply the coverage geometry so texture coordinates stay precise.
    canvas
      ..save()
      ..clipRect(bounds, doAntiAlias: paint.isAntiAlias)
      ..drawPaint(paint..shader = shader)
      ..restore();
    paint.shader = null;
    shader.dispose();
  }

  /// Each axis has at most three regions, regardless of the number of tiles.
  List<({double start, double end, double left, double right, bool repeat})> _slices(
      int pixels, double extent, double before, double after, double scale) {
    final result = <({double start, double end, double left, double right, bool repeat})>[];
    final source = pixels / scale;
    before = before.clamp(0.0, source).toDouble();
    after = after.clamp(0.0, source).toDouble();
    final total = before + after;
    if (total > source - 1 / scale) {
      // Leave one source pixel for an oversized pair of insets.
      final fraction = (source - 1 / scale) / total;
      before *= fraction;
      after *= fraction;
    }
    final fit = before + after > extent ? extent / (before + after) : 1.0;
    final first = before * fit, last = extent - after * fit;
    final start = before * scale, end = pixels - after * scale;
    if (first > 0) result.add((start: 0, end: start, left: 0, right: first, repeat: false));
    if (first < last) result.add((start: start, end: end, left: first, right: last, repeat: tile));
    if (last < extent) result.add((start: end, end: pixels.toDouble(), left: last, right: extent, repeat: false));
    return result;
  }
}

/// A glyph of Material Symbols, whose fonts name each one by a ligature.
class WireSymbol {
  WireSymbol.read(WireReader reader)
    : glyph = reader.string(),
      isFilled = reader.flag(),
      _weightFlags = reader.u16(),
      size = reader.f32(),
      isResizable = reader.flag(),
      color = ui.Color(reader.u32()) {
    if (_weightFlags & 0x8000 != 0) {
      box = ui.Size(reader.f32(), reader.f32());
      baseline = reader.f32();
      _ink = ui.Rect.fromLTWH(reader.f32(), reader.f32(), reader.f32(), reader.f32());
      _mirror = reader.flag();
    } else {
      box = ui.Size.square(size.roundToDouble());
      baseline = box.height;
      _ink = null;
      _mirror = false;
    }
    _painting = _weightFlags & 0x4000 == 0 ? null : _SymbolPaint.read(reader);
  }

  static const fontFamily = 'packages/swift_host/MaterialSymbolsOutlined';

  final String glyph;
  final bool isFilled, isResizable;
  final int _weightFlags;
  int get weight => _weightFlags & 0x0fff;
  late final ui.Size box;
  late final double baseline;
  late final ui.Rect? _ink;
  late final bool _mirror;
  late final _SymbolPaint? _painting;
  late final _fit = _fitGlyph();
  final double size;
  final ui.Color color;
  ui.Paragraph? _paragraph;

  ui.Paragraph get paragraph => _paragraph ??= _layout();

  Iterable<ui.Paragraph> get retainedParagraphs sync* {
    if (_paragraph case final paragraph?) yield paragraph;
    if (_painting?._mark case final mark?) yield mark.paragraph;
  }

  /// Fit the visible outline, whose centre can differ from the em centre on both axes.
  /// Adjusting wght also changes that outline. Solve for the original stroke width
  /// in points after fitting, bounded by the two ends of the font's weight axis.
  /// The result and paragraph are both cached for subsequent paints and resizes.
  ({double weight, double em, ui.Offset center})? _fitGlyph() {
    final ink = _ink;
    if (ink == null || ink.isEmpty) return null;
    final row = (isFilled ? materialBounds['$glyph.fill'] : null) ?? materialBounds[glyph];
    if (row == null) return null;
    final targetStroke = materialStroke[(weight ~/ 100).clamp(1, 7) - 1] * size / materialEm;
    var low = 0.0, high = 6.0;
    // Interpolate adjacent rows in 100-unit steps. Ten bisections give sub-unit weight accuracy.
    for (var step = 0; ; step++) {
      final index = (low + high) / 2, i = index.floor(), fraction = index - i;
      double edge(int n) {
        final at = 4 * i + n;
        final start = row.codeUnitAt(at);
        return start - materialBias + (row.codeUnitAt(at + 4) - start) * fraction;
      }

      final bounds = ui.Rect.fromLTRB(edge(0), -edge(3), edge(2), -edge(1));
      final unit = math.min(ink.width / bounds.width, ink.height / bounds.height);
      final stroke = materialStroke[i] + (materialStroke[i + 1] - materialStroke[i]) * fraction;
      if (step == 10) return (weight: 100 * (1 + index), em: materialEm * unit, center: bounds.center * unit);
      if (unit * stroke < targetStroke) {
        low = index;
      } else {
        high = index;
      }
    }
  }

  ui.Paragraph _layout() {
    final builder = ui.ParagraphBuilder(ui.ParagraphStyle(textDirection: ui.TextDirection.ltr, maxLines: 1))
      ..pushStyle(
        ui.TextStyle(
          color: color,
          fontSize: _fit?.em ?? size,
          height: 1,
          leadingDistribution: ui.TextLeadingDistribution.even,
          fontFamily: fontFamily,
          // The font has the weights 100 to 700.
          fontVariations: [ui.FontVariation('FILL', isFilled ? 1 : 0), ui.FontVariation('wght', _fit?.weight ?? weight.clamp(100, 700).toDouble())],
        ),
      )
      ..addText(glyph);
    return builder.build()..layout(const ui.ParagraphConstraints(width: double.infinity));
  }

  void paint(ui.Canvas canvas, ui.Size frame, [SymbolFrame? transition]) {
    if (size <= 0 || !size.isFinite || frame.isEmpty || !frame.isFinite || _weightFlags & 0x1000 != 0) return;
    if (_weightFlags & 0x2000 != 0) transition = null;
    if (transition == null || transition.visibility >= 1) {
      _paint(canvas, frame, null);
    } else if (transition.visibility > 0) {
      if ((_painting?.recipe ?? 0) != 0 && (transition.draw || transition.grouping != 0)) {
        _paint(canvas, frame, transition);
      } else {
        transition.appear(canvas, ui.Offset.zero & frame, () => _paint(canvas, frame, null));
      }
    }
  }

  void _paint(ui.Canvas canvas, ui.Size frame, SymbolFrame? transition) {
    if (_painting case final painting?) {
      if (painting.recipe != 0) {
        if (box.isEmpty) return;
        final x = isResizable ? frame.width / box.width : 1.0;
        final y = isResizable ? frame.height / box.height : 1.0;
        final ink = _ink ?? (ui.Offset.zero & box).deflate(box.shortestSide * 0.12);
        canvas
          ..save()
          ..translate(frame.width / 2, frame.height / 2)
          ..scale(_mirror ? -x : x, y);
        painting.paint(canvas, ink.shift(-box.center(ui.Offset.zero)), weight, transition);
        canvas.restore();
        return;
      }
      final bounds = ui.Offset.zero & frame;
      canvas..save()..clipRect(bounds, doAntiAlias: false)..saveLayer(bounds, ui.Paint());
      _paintGlyph(canvas, frame);
      final shader = _symbolGradient(bounds, painting.primary.withValues(alpha: 1));
      canvas
        ..drawRect(bounds, ui.Paint()..shader = shader..blendMode = ui.BlendMode.srcIn)
        ..restore()
        ..restore();
      shader.dispose();
      return;
    }
    _paintGlyph(canvas, frame);
  }

  void _paintGlyph(ui.Canvas canvas, ui.Size frame) {
    final paragraph = this.paragraph;
    if (_fit case final fit?) {
      // A resizable symbol fills the node, as on iOS: Swift sends its ink as the box. `aspectRatio` gives the node the symbol's own shape.
      final x = isResizable ? frame.width / box.width : 1.0, y = isResizable ? frame.height / box.height : 1.0;
      final offset = _ink!.center - box.center(ui.Offset.zero);
      canvas
        ..save()
        ..translate(frame.width / 2 + x * offset.dx, frame.height / 2 + y * offset.dy)
        ..scale(_mirror ? -x : x, y)
        ..drawParagraph(paragraph, -fit.center - ui.Offset(0, paragraph.alphabeticBaseline))
        ..restore();
      return;
    }
    // Preserve the old square and resize rules for names without measurements.
    canvas
      ..save()
      ..translate(frame.width / 2, frame.height / 2);
    if (isResizable) canvas.scale(frame.width / size, frame.height / size);
    canvas
      ..drawParagraph(paragraph, ui.Offset(-paragraph.longestLine / 2, -paragraph.height / 2))
      ..restore();
  }

  void dispose() {
    _paragraph?.dispose();
    _paragraph = null;
    _painting?.dispose();
  }
}
