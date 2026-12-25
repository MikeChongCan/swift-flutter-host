import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueNotifier, kDebugMode;
import 'package:flutter/widgets.dart' show Matrix4;

import 'image.dart';
import 'shape.dart';
import 'text.dart';

enum NodeKind {
  container(0),
  text(1),
  color(2),
  textField(3),
  button(4),
  shape(5),
  /// Makes its children transparent.
  opacity(6),
  /// Cuts its children to a path.
  clip(7),
  /// A picture of the asset catalog.
  image(8),
  symbol(9),
  unsupported(255);

  const NodeKind(this.code);
  final int code;
  static final _byCode = {for (final kind in values) kind.code: kind};
  static NodeKind of(int code) => _byCode[code] ?? (throw FormatException('unknown node kind $code'));
}

class FieldContent {
  FieldContent.read(WireReader reader)
    : carriesText = reader.flag(),
      text = reader.string(),
      selectionStart = reader.i32(),
      selectionEnd = reader.i32(),
      placeholder = reader.string(),
      font = WireFont.read(reader),
      color = ui.Color(reader.u32()),
      isEnabled = reader.flag(),
      isSecure = reader.flag(),
      isMultiline = reader.flag(),
      wantsFocus = reader.flag();

  /// False for the focused field: its text does not come with a batch.
  final bool carriesText;
  final String text, placeholder;
  final int selectionStart, selectionEnd;
  final WireFont font;
  final ui.Color color;
  final bool isEnabled, isSecure, isMultiline, wantsFocus;
}

/// One node of Swift's render tree. Positions are relative to the parent.
class SceneNode {
  SceneNode(this.id);

  final int id;
  NodeKind kind = NodeKind.container;
  SceneNode? parent;
  List<SceneNode> children = const [];
  ui.Rect frame = ui.Rect.zero;
  double opacity = 1, scaleX = 1, scaleY = 1, anchorX = 0.5, anchorY = 0.5, offsetX = 0, offsetY = 0, degrees = 0;

  bool get isTransformed => scaleX != 1 || scaleY != 1 || degrees != 0;

  WireText? text;
  ui.Color? color;
  FieldContent? field;
  WireShape? shape;
  WireSymbol? symbol;
  WireImage? image;

  /// The file of `image`, null if there is none.
  ShownImage? shownImage;

  /// Of a clip, in its own coordinates.
  ui.Path? clip;

  /// Of an opacity node. `opacity` is the one of a transition or an animation.
  double contentOpacity = 1;
  double get totalOpacity => (opacity * contentOpacity).clamp(0.0, 1.0);

  /// Whether the node has a picture of its own, not only that of its children.
  bool get drawsItself => switch (kind) {
    NodeKind.text || NodeKind.color || NodeKind.unsupported || NodeKind.shape || NodeKind.image || NodeKind.symbol => true,
    NodeKind.container || NodeKind.textField || NodeKind.button || NodeKind.opacity || NodeKind.clip => false,
  };

  bool isEnabled = true;

  /// Of a button: it is shown dimmed while it is held, or Swift is told, because the app's own style draws that.
  bool dimsWhenHeld = false, hearsPress = false;
  String unsupported = '';
  ui.Paragraph? _paragraph;

  /// Laid out for the node's own width, as it was measured.
  ui.Paragraph? get paragraph {
    final text = this.text;
    // Swift rounds sizes up to a pixel. The rest is for the rounding of numbers only: with more, a word that was measured on the next line
    // fits on this one.
    return text == null ? null : _paragraph ??= text.layout(frame.width + 0.01);
  }

  void _forgetParagraph() {
    _paragraph?.dispose();
    _paragraph = null;
  }

  /// Gives back what was made for painting. A symbol or a text that is painted again is made again.
  void _release() {
    _forgetParagraph();
    symbol?.dispose();
    shownImage?.dispose();
    shownImage = null;
  }

  /// From the origin of the scene.
  ui.Offset get position {
    var result = frame.topLeft + ui.Offset(offsetX, offsetY);
    for (var node = parent; node != null; node = node.parent) {
      result += node.frame.topLeft + ui.Offset(node.offsetX, node.offsetY);
    }
    return result;
  }

  /// From this node's own coordinates to those of the scene, as _paint does it.
  Matrix4 get toScene {
    final own = Matrix4.translationValues(frame.left + offsetX, frame.top + offsetY, 0);
    if (isTransformed) {
      final x = frame.width * anchorX, y = frame.height * anchorY;
      own
        ..multiply(Matrix4.translationValues(x, y, 0))
        ..multiply(Matrix4.rotationZ(degrees * math.pi / 180))
        ..multiply(Matrix4.diagonal3Values(scaleX, scaleY, 1))
        ..multiply(Matrix4.translationValues(-x, -y, 0));
    }
    final outer = parent;
    return outer == null ? own : (outer.toScene..multiply(own));
  }

  /// With that of everything around it.
  double get visibleOpacity {
    var result = totalOpacity;
    for (var node = parent; node != null; node = node.parent) {
      result *= node.totalOpacity;
    }
    return result;
  }

  /// What the clips around this node leave of the scene, null without any.
  ui.Path? get visibleArea {
    ui.Path? result;
    for (var node = parent; node != null; node = node.parent) {
      final own = node.clip?.transform(node.toScene.storage);
      if (own != null) result = result == null ? own : ui.Path.combine(ui.PathOperation.intersect, result, own);
    }
    return result;
  }
}

/// The nodes as of the last batch. Batches of hidden steps are applied like all others and painted with the next visible frame.
class Scene {
  Scene({this.images = ImageCatalog.empty});

  static const magic = 0x31424653, major = 1;

  final ImageCatalog images;

  /// Counts the pictures that came after the batch that shows them.
  final loadedImages = ValueNotifier(0);

  /// The button under the finger.
  final heldButton = ValueNotifier<SceneNode?>(null);

  /// How much of a held button is left to see. Chosen by eye, not measured on iOS.
  static const heldOpacity = 0.3;

  /// Told when a picture of the catalog cannot be loaded.
  void Function(String name, Object error) onImageError = (_, _) {};

  /// Pixels per point: which file of a picture is shown.
  double get pixelRatio => _pixelRatio;
  double _pixelRatio = 1;
  set pixelRatio(double value) {
    if (value == _pixelRatio) return;
    _pixelRatio = value;
    nodes.values.forEach(_showImage);
  }

  void _showImage(SceneNode node) {
    final name = node.image?.name, file = images.images[name]?.file(pixelRatio);
    if (file?.$2 == node.shownImage?.key) return;
    node.shownImage?.dispose();
    node.shownImage = file == null
        ? null
        : ShownImage(
            file.$2,
            file.$1,
            images.bundle,
            onLoaded: () => loadedImages.value++,
            onError: (error) => onImageError(name!, error),
          );
  }

  /// Gives the pictures back to Flutter. The scene shows no batch afterwards.
  void dispose() {
    for (final node in nodes.values) {
      node._release();
    }
  }

  final root = SceneNode(0);
  late final Map<int, SceneNode> nodes = {0: root};

  /// What the app uses and Swift or this package does not support. Swift has logged it.
  final reports = <String>[];

  Iterable<SceneNode> get fields => nodes.values.where((node) => node.kind == NodeKind.textField);

  /// Applies one or more batches, in order.
  void apply(Uint8List bytes) {
    final reader = WireReader(bytes);
    while (reader.offset < bytes.length) {
      final start = reader.offset;
      if (reader.u32() != magic) throw const FormatException('not a batch');
      final version = reader.u16();
      if (version != major) throw FormatException('batch version $version, not $major');
      reader
        ..u16()
        ..i32()
        ..u32();
      final end = start + reader.u32();
      for (var count = reader.u32(); count > 0; count--) {
        _operation(reader);
      }
      if (reader.offset != end) throw FormatException('a batch of ${end - start} bytes ends at ${reader.offset - start}');
    }
  }

  void _operation(WireReader reader) {
    final op = reader.u8(), id = reader.i32();
    if (op == 1) {
      nodes[id] = SceneNode(id);
      return;
    }
    final node = nodes[id] ?? (throw FormatException('operation $op on the unknown node $id'));
    switch (op) {
      case 2:
        _content(node, reader);
      case 3:
        final frame = ui.Rect.fromLTWH(reader.f32(), reader.f32(), reader.f32(), reader.f32());
        if (frame.width != node.frame.width) node._forgetParagraph();
        node.frame = frame;
      case 4:
        final children = List.generate(reader.i32(), (_) => nodes[reader.i32()] ?? (throw const FormatException('unknown child')));
        for (final child in node.children) {
          if (child.parent == node) child.parent = null;
        }
        for (final child in children) {
          child.parent = node;
        }
        node.children = children;
      case 5:
        node._release();
        nodes.remove(id);
      case 6:
        node
          ..opacity = reader.f32()
          ..scaleX = reader.f32()
          ..scaleY = reader.f32()
          ..anchorX = reader.f32()
          ..anchorY = reader.f32()
          ..offsetX = reader.f32()
          ..offsetY = reader.f32()
          ..degrees = reader.f32();
      case 7:
        reports.add(reader.string());
      default:
        throw FormatException('unknown operation $op');
    }
  }

  void _content(SceneNode node, WireReader reader) {
    node
      ..kind = NodeKind.of(reader.u8())
      ..clip = null
      ..contentOpacity = 1;
    node.symbol?.dispose();
    // The file stays while only the colour of a picture changes.
    if (node.kind != NodeKind.image && node.image != null) {
      node.image = null;
      _showImage(node);
    }
    switch (node.kind) {
      case NodeKind.container:
        break;
      case NodeKind.text:
        node
          .._forgetParagraph()
          ..text = WireText.read(reader);
      case NodeKind.color:
        node.color = ui.Color(reader.u32());
      case NodeKind.textField:
        node.field = FieldContent.read(reader);
      case NodeKind.button:
        final flags = reader.u8();
        node
          ..isEnabled = flags & 1 != 0
          ..dimsWhenHeld = flags & 2 != 0
          ..hearsPress = flags & 4 != 0;
      case NodeKind.shape:
        node.shape = WireShape.read(reader);
      case NodeKind.opacity:
        node.contentOpacity = reader.f32();
      case NodeKind.clip:
        node.clip = readPath(reader);
      case NodeKind.image:
        node.image = WireImage.read(reader);
        _showImage(node);
      case NodeKind.symbol:
        node.symbol = WireSymbol.read(reader);
      case NodeKind.unsupported:
        node.unsupported = reader.string();
    }
  }

  /// The front-most enabled button at a position of the scene.
  SceneNode? buttonAt(ui.Offset position) => _buttonAt(root, position);

  SceneNode? _buttonAt(SceneNode node, ui.Offset position) {
    if (node.totalOpacity <= 0) return null;
    var local = position - node.frame.topLeft - ui.Offset(node.offsetX, node.offsetY);
    if (node.isTransformed) {
      if (node.scaleX == 0 || node.scaleY == 0) return null;
      // The way back of what _paint does.
      final anchor = ui.Offset(node.frame.width * node.anchorX, node.frame.height * node.anchorY), from = local - anchor;
      final angle = -node.degrees * math.pi / 180, sine = math.sin(angle), cosine = math.cos(angle);
      local = anchor + ui.Offset((from.dx * cosine - from.dy * sine) / node.scaleX, (from.dx * sine + from.dy * cosine) / node.scaleY);
    }
    if (node.clip?.contains(local) == false) return null;
    for (final child in node.children.reversed) {
      final hit = _buttonAt(child, local);
      if (hit != null) return hit;
    }
    return node.kind == NodeKind.button && node.isEnabled && (ui.Offset.zero & node.frame.size).contains(local) ? node : null;
  }

  void paint(ui.Canvas canvas) => _paint(canvas, root);

  static void _paintUnsupported(ui.Canvas canvas, SceneNode node) {
    const red = ui.Color(0xFFCC0000);
    canvas.drawRect(
      (ui.Offset.zero & node.frame.size).deflate(1),
      ui.Paint()
        ..color = red
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final builder = ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: 10))
      ..pushStyle(ui.TextStyle(color: red))
      ..addText(node.unsupported);
    final name = builder.build()..layout(const ui.ParagraphConstraints(width: 200));
    canvas.drawParagraph(name, const ui.Offset(3, 2));
    name.dispose();
  }

  /// `around` is the opacity of everything around the node. Like SwiftUI, an opacity fades each part of what is in it by itself, so
  /// where two of them overlap the lower one shines through the upper one.
  void _paint(ui.Canvas canvas, SceneNode node, [double around = 1]) {
    final isHeld = node.kind == NodeKind.button && node.dimsWhenHeld && node.isEnabled && identical(node, heldButton.value);
    final opacity = around * node.totalOpacity * (isHeld ? heldOpacity : 1);
    if (opacity <= 0) return;
    final size = node.frame.size;
    canvas
      ..save()
      ..translate(node.frame.left + node.offsetX, node.frame.top + node.offsetY);
    if (node.isTransformed) {
      final x = size.width * node.anchorX, y = size.height * node.anchorY;
      canvas
        ..translate(x, y)
        ..rotate(node.degrees * math.pi / 180)
        ..scale(node.scaleX, node.scaleY)
        ..translate(-x, -y);
    }
    if (node.clip case final clip?) canvas.clipPath(clip);
    final isFaded = opacity < 1 && node.drawsItself;
    if (isFaded) canvas.saveLayer(null, ui.Paint()..color = ui.Color.fromRGBO(0, 0, 0, opacity));
    switch (node.kind) {
      case NodeKind.text:
        canvas.drawParagraph(node.paragraph!, ui.Offset.zero);
      case NodeKind.color:
        canvas.drawRect(ui.Offset.zero & size, ui.Paint()..color = node.color!);
      case NodeKind.unsupported:
        // Swift has logged it. A release build shows nothing.
        if (kDebugMode) _paintUnsupported(canvas, node);
      case NodeKind.shape:
        node.shape!.paint(canvas, size);
      case NodeKind.image:
        if (node.shownImage?.image case final image?) node.image!.paint(canvas, size, image);
      case NodeKind.symbol:
        node.symbol!.paint(canvas, size);
      case NodeKind.container || NodeKind.textField || NodeKind.button || NodeKind.opacity || NodeKind.clip:
        break;
    }
    if (isFaded) canvas.restore();
    for (final child in node.children) {
      _paint(canvas, child, opacity);
    }
    canvas.restore();
  }
}
