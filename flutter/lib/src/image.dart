import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'text.dart';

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
  ShownImage(this.key, double scale, AssetBundle? bundle, {required VoidCallback onLoaded, required void Function(Object error) onError}) {
    _listener = ImageStreamListener((info, _) {
      _info?.dispose();
      _info = info;
      onLoaded();
    }, onError: (error, _) => onError(error));
    _stream = ExactAssetImage(key, scale: scale, bundle: bundle).resolve(ImageConfiguration.empty)..addListener(_listener);
  }

  final String key;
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

/// A picture of the catalog as Swift describes it.
class WireImage {
  WireImage.read(WireReader reader) : name = reader.string(), tint = reader.flag() ? ui.Color(reader.u32()) : null;

  final String name;

  /// Every pixel gets this colour; the picture gives the opacity.
  final ui.Color? tint;

  /// Fills the node: Swift has made it as large as the picture, or as large as a `resizable` one shall be.
  void paint(ui.Canvas canvas, ui.Size size, ui.Image image) {
    final paint = ui.Paint()..filterQuality = ui.FilterQuality.medium;
    if (tint case final tint?) paint.colorFilter = ui.ColorFilter.mode(tint, ui.BlendMode.srcIn);
    canvas.drawImageRect(image, ui.Offset.zero & ui.Size(image.width.toDouble(), image.height.toDouble()), ui.Offset.zero & size, paint);
  }
}

/// A glyph of Material Symbols, whose fonts name each one by a ligature.
class WireSymbol {
  WireSymbol.read(WireReader reader)
    : glyph = reader.string(),
      isFilled = reader.flag(),
      weight = reader.u16(),
      size = reader.f32(),
      isResizable = reader.flag(),
      color = ui.Color(reader.u32());

  static const fontFamily = 'packages/swift_host/MaterialSymbolsOutlined';

  final String glyph;
  final bool isFilled, isResizable;
  final int weight;
  final double size;
  final ui.Color color;
  ui.Paragraph? _paragraph;

  ui.Paragraph get paragraph => _paragraph ??= _layout();

  ui.Paragraph _layout() {
    final builder = ui.ParagraphBuilder(ui.ParagraphStyle(textDirection: ui.TextDirection.ltr, maxLines: 1))
      ..pushStyle(
        ui.TextStyle(
          color: color,
          fontSize: size,
          height: 1,
          leadingDistribution: ui.TextLeadingDistribution.even,
          fontFamily: fontFamily,
          // The font has the weights 100 to 700.
          fontVariations: [ui.FontVariation('FILL', isFilled ? 1 : 0), ui.FontVariation('wght', weight.clamp(100, 700).toDouble())],
        ),
      )
      ..addText(glyph);
    return builder.build()..layout(const ui.ParagraphConstraints(width: double.infinity));
  }

  void paint(ui.Canvas canvas, ui.Size frame) {
    if (size <= 0 || frame.isEmpty) return;
    final paragraph = this.paragraph;
    canvas
      ..save()
      ..translate(frame.width / 2, frame.height / 2);
    // The glyph's square takes the shape of the node, as a resizable symbol does on iOS without `aspectRatio`.
    if (isResizable) canvas.scale(frame.width / size, frame.height / size);
    canvas
      ..drawParagraph(paragraph, ui.Offset(-paragraph.longestLine / 2, -paragraph.height / 2))
      ..restore();
  }

  void dispose() {
    _paragraph?.dispose();
    _paragraph = null;
  }
}
