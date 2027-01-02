import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueNotifier, kDebugMode, visibleForTesting;
import 'package:flutter/gestures.dart' show Drag, DragStartDetails;
import 'package:flutter/painting.dart' show BorderRadius, BorderSide, EdgeInsets, MatrixUtils, RoundedRectangleBorder, ShapeBorder, StadiumBorder;
import 'package:flutter/widgets.dart' show Axis, Matrix4, VoidCallback;

import 'draw_effects.dart';
import 'drawing.dart';
import 'editor.dart';
import 'glass.dart';
import 'image.dart';
import 'image_paint.dart';
import 'layer_bounds.dart';
import 'live_resources.dart';
import 'semantics.dart';
import 'services.dart';
import 'shader.dart';
import 'shape.dart';
import 'text.dart';
import 'viewport_effects.dart';

part 'scene_bounds.dart';
part 'scene_controls.dart';
part 'scene_system_gestures.dart';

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
  /// Its children are moved by an offset.
  scroll(10),
  /// Nothing in it takes a touch.
  untouchable(11),
  /// Changes hit testing without cutting the painting.
  contentShape(12),
  gesture(13),
  transform(0x60),
  projection(0x61),
  drawing(0x78),
  texture(0x79),
  sheet(0x94),
  unsupported(255);

  const NodeKind(this.code);
  final int code;
  static final _byCode = {for (final kind in values) kind.code: kind};
  static NodeKind of(int code) => _byCode[code] ?? (throw FormatException('unknown node kind $code'));
}

/// Field line byte, shared with Wire.FieldFlag in Swift.
abstract final class _FieldFlag {
  static const multiline = 1, strike = 2, wraps = 4;
  static const center = 8, trailing = 16, rightToLeft = 32;
  static const roundedBorder = 64, squareBorder = 128;
}

class FieldContent {
  FieldContent.read(WireReader reader)
    : hasResolvedType = reader.minor >= 1,
      carriesText = reader.flag(),
      text = reader.string(),
      selectionStart = reader.i32(),
      selectionEnd = reader.i32(),
      placeholder = reader.string(),
      font = WireFont.read(reader),
      color = ui.Color(reader.u32()),
      isEnabled = reader.flag(),
      isSecure = reader.flag(),
      _lineFlags = reader.u8(),
      wantsFocus = reader.flag();

  /// False for the focused field: its text does not come with a batch.
  final bool carriesText, hasResolvedType;
  final String text, placeholder;
  final int selectionStart, selectionEnd;
  final WireFont font;
  final ui.Color color;
  final bool isEnabled, isSecure, wantsFocus;
  final int _lineFlags;
  bool get roundedBorder => _lineFlags & _FieldFlag.roundedBorder != 0;
  bool get squareBorder => _lineFlags & _FieldFlag.squareBorder != 0;
  int borderShape = 0;
  bool get hasBorderShape => borderShape == 1 || borderShape == 2;
  ShapeBorder? borderContour({BorderSide side = BorderSide.none}) => switch (borderShape) {
    1 => StadiumBorder(side: side),
    2 => RoundedRectangleBorder(borderRadius: const BorderRadius.all(ui.Radius.circular(6)), side: side),
    _ => null,
  };
  bool get isMultiline => _lineFlags & _FieldFlag.multiline != 0;
  bool get isStruckThrough => _lineFlags & _FieldFlag.strike != 0;
  bool get wrapsWithAction => _lineFlags & _FieldFlag.wraps != 0 && const {1, 2, 3, 6, 8}.contains(submitLabel);
  ui.TextAlign get textAlign {
    if (_lineFlags & _FieldFlag.center != 0) return ui.TextAlign.center;
    final trailing = _lineFlags & _FieldFlag.trailing != 0;
    final right = alignmentRightToLeft;
    if (right == null || right == (textDirection == ui.TextDirection.rtl)) {
      return trailing ? ui.TextAlign.end : ui.TextAlign.start;
    }
    return right != trailing ? ui.TextAlign.right : ui.TextAlign.left;
  }
  ui.TextDirection get textDirection =>
      _lineFlags & _FieldFlag.rightToLeft != 0 ? ui.TextDirection.rtl : ui.TextDirection.ltr;
  bool? alignmentRightToLeft;
  ui.TextAffinity? selectionAffinity;
  ui.Locale? locale;
  double nominalSize = 0;
  int submitLabel = 0;
  int keyboard = 0, capitalization = 0;
  bool disableCorrection = false;
  String autofillHint = '';
  bool? darkKeyboard;
  EditorStyles? styles;
}

/// What Swift says of a scroll view. The offset is not in it: that belongs to Flutter.
class ScrollContent {
  // Also used to bound the thumb when it fades outside a glass control.
  static const thumbMargin = 3.0, minThumbLength = 36.0;

  ScrollContent.read(WireReader reader)
    : _flags = reader.u8(),
      _bounce = reader.u8(),
      extent = ui.Size(reader.f32(), reader.f32()),
      request = reader.i32(),
      requestedOffset = ui.Offset(reader.f32(), reader.f32()),
      _hasAnchor = reader.flag(),
      _anchor = ui.Offset(reader.f32(), reader.f32()) {
    indicatorInsets = _flags & 128 == 0
        ? EdgeInsets.zero
        : EdgeInsets.fromLTRB(reader.f32(), reader.f32(), reader.f32(), reader.f32());
    refreshTitleHeight = _bounce & 64 == 0 ? 0 : reader.f32();
  }

  final int _flags, _bounce;

  /// Of the whole content, from the origin of the scroll view.
  final ui.Size extent;

  /// Counts the `scrollTo` calls. A new number asks for `requestedOffset`.
  final int request;
  final ui.Offset requestedOffset, _anchor;
  final bool _hasAnchor;
  late final EdgeInsets indicatorInsets;
  late final double refreshTitleHeight;

  /// Which part of the content is shown first, 0 to 1.
  ui.Offset? get anchor => _hasAnchor ? _anchor : null;

  bool get isHorizontal => _flags & 1 != 0;
  bool get isVertical => _flags & 2 != 0;
  bool get showsHorizontalIndicator => _flags & 4 != 0;
  bool get showsVerticalIndicator => _flags & 8 != 0;
  bool get isEnabled => _flags & 16 != 0;
  bool get clips => _flags & 32 != 0;
  bool get dismissesKeyboard => _flags & 64 != 0;
  bool get bouncesOnlyIfLargeHorizontally => _bounce & 1 != 0;
  bool get bouncesOnlyIfLargeVertically => _bounce & 2 != 0;
  bool get canRefresh => _bounce & 4 != 0;
  bool get isRefreshing => _bounce & 8 != 0;
  bool get snaps => _bounce & 16 != 0;
  bool get animatesRequest => _bounce & 32 != 0;
  bool get correctsLayout => _bounce & 128 != 0;
}

/// The directions are physical. Swift resolves leading and trailing before sending them.
class GestureContent {
  GestureContent.read(WireReader reader) : _flags = reader.u8() {
    if (canMove) {
      edge = reader.f32();
      speed = reader.f32();
    }
  }

  GestureContent.touch(WireReader reader)
      : _flags = 0,
        touchFlags = reader.u8(),
        drag = reader.f32(),
        hold = reader.f32(),
        tolerance = reader.f32() {
    if (touchFlags! & 32 != 0) {
      final count = reader.u8();
      extraHolds = [for (var i = 0; i < count; i++) (reader.f32(), reader.f32())];
    }
    if (needsInputKind) inputKinds = reader.u8();
  }

  List<(double, double)> extraHolds = const [];

  int? touchFlags;
  int inputKinds = 15;
  // A filtered child can need the kind even when the union accepts every device.
  bool get needsInputKind => (touchFlags ?? 0) & 128 != 0;
  bool get spatial => (touchFlags ?? 0) & 64 != 0;
  double drag = -1, hold = -1, tolerance = 0;
  bool get high => (touchFlags ?? 0) & 1 != 0;
  bool get simultaneous => (touchFlags ?? 0) & 2 != 0;
  bool get pinch => (touchFlags ?? 0) & 4 != 0;
  bool get waitsForMoreTaps => (touchFlags ?? 0) & 16 != 0;
  bool get taps => (touchFlags ?? 0) & 8 != 0;

  final int _flags;
  double edge = 0, speed = 0;
  bool get canMove => _flags & 2 != 0;
  bool get hasMenu => _flags & 4 != 0;
  bool get isOpen => _flags & 8 != 0;
  bool get isHandle => _flags & 16 != 0;
  bool get isMoving => _flags & 128 != 0;
  bool get isSlider => _flags & 64 != 0;
  bool canSwipe(double dx) => _flags & (dx > 0 ? 1 : 32) != 0;
}

/// One node of Swift's render tree. Positions are relative to the parent.
class SceneNode {
  SceneNode(this.id, [this._scene]);

  final Scene? _scene;

  final int id;
  NodeKind kind = NodeKind.container;
  SceneNode? parent;
  List<SceneNode> children = const [];
  ui.Rect frame = ui.Rect.zero;
  int _systemGestureEdges = 0;
  double opacity = 1, scaleX = 1, scaleY = 1, anchorX = 0.5, anchorY = 0.5, offsetX = 0, offsetY = 0, degrees = 0;

  // Content and transition transforms can animate independently on the same node.
  Matrix4? _effect;
  (double, double, double, double, double, double, double)? _anchored;

  void _updateAnchor() {
    final (dx, dy, sx, sy, angle, ax, ay) = _anchored!;
    final x = frame.width * ax, y = frame.height * ay;
    _effect = Matrix4.translationValues(dx + x, dy + y, 0)
      ..multiply(Matrix4.rotationZ(angle * math.pi / 180))
      ..multiply(Matrix4.diagonal3Values(sx, sy, 1))
      ..multiply(Matrix4.translationValues(-x, -y, 0));
  }

  bool get isTransformed => _effect != null || scaleX != 1 || scaleY != 1 || degrees != 0;

  WireText? text;
  ui.Color? color;
  FieldContent? field;
  int textureId = -1;
  bool textureFill = false;
  WireShape? shape;
  Drawing? drawing;
  DropShadow? shadow;
  bool innerShadow = false;
  SceneLayer? layer;
  List<WireShaderEffect> shaderEffects = const [];
  WirePaint? textPaint;
  Map<String, ShownImage?>? _paintAssets;
  EdgeInsets? textRendererPadding;
  BackgroundExtension? backgroundExtension;
  ScrollEdgeEffects? scrollEdges;
  GlassEffect? glass;
  bool get isMaskSource => layer?.kind == LayerKind.maskSource;
  bool get inMaskSource {
    for (SceneNode? n = this; n != null; n = n.parent) {
      if (n.isMaskSource) return true;
    }
    return false;
  }
  WireSymbol? symbol;
  WireImage? image;

  /// The file of `image`, null if there is none.
  ShownImage? shownImage;

  WirePath? _clip;
  bool _hardClip = false, _rectangularClip = false;
  bool get _needsClipMask => _hardClip && !_rectangularClip && ui.ImageFilter.isShaderFilterSupported;
  ui.Path? hitPath;
  ui.Path? get clip => _clip?.path;
  set clip(ui.Path? value) => _clip = value == null ? null : WirePath.native(value);

  /// In the node's coordinates, including the displacement to the pixel grid.
  ui.Path? get _placedClip {
    final outline = _clip;
    if (outline == null) return null;
    final (shift, size) = _placement;
    final path = outline.inSize(frame.size, size).path;
    return shift == ui.Offset.zero ? path : path.shift(shift);
  }

  /// Hit tests can run before painting, or after scrolling.
  (ui.Offset, ui.Size) get _placement {
    for (SceneNode? node = this; node != null; node = node.parent) {
      if (node.isTransformed) return (ui.Offset.zero, frame.size);
    }
    return _scene?._snap(position, frame.size) ?? (ui.Offset.zero, frame.size);
  }

  late final visibleIndicators = <Axis>{};

  // A separate Flutter layer cannot inherit a scene mask or contribute
  // to a recorded backdrop. Use the same painter above the rows in those cases.
  late final indicatorPainters = <Axis, void Function(ui.Canvas, ui.Size)>{};
  bool _indicatorUnderGlass = false;
  bool get indicatorAffectsBackdrop => _indicatorUnderGlass || _scene?.hasGlassSheets == true;
  bool get paintsIndicatorInScene => hasMaskAncestor || (_indicatorUnderGlass && visibleOpacity == 1 && !_pullingRefresh);
  bool get _pullingRefresh => scrollOffset.dy < 0 && (scroll?.canRefresh == true || scroll?.isRefreshing == true);

  /// An embedded widget draws pixels that are absent from the scene picture.
  bool get needsLiveBackdrop {
    final content = scroll;
    if (content == null) return kind == NodeKind.texture || field != null;
    if (_pullingRefresh) return true;
    return indicatorAffectsBackdrop &&
        (content.showsVerticalIndicator && visibleIndicators.contains(Axis.vertical) ||
         content.showsHorizontalIndicator && visibleIndicators.contains(Axis.horizontal));
  }

  bool get hasMaskAncestor {
    for (var node = parent; node != null; node = node.parent) {
      if (node.layer?.kind == LayerKind.mask) return true;
    }
    return false;
  }

  ScrollContent? scroll;
  GestureContent? gesture;
  double sheetExpansion = 0;
  bool sheetScrollsFirst = false;

  /// Corner radius in scene points for the sheet backdrop.
  double? sheetGlassRadius;
  double? sheetGlassBottomRadius;

  /// A held row must follow the finger on every frame, without an animation per step.
  void Function(double offset)? jumpVertically;
  Drag Function(DragStartDetails, VoidCallback)? startVerticalDrag;

  /// How far the children are moved to the left and up. Zero for all but scroll views.
  ui.Offset scrollOffset = ui.Offset.zero;

  /// The last request that `scrollOffset` follows.
  int scrollRequest = 0;

  /// The first offset is set (`ScrollContent.anchor`).
  bool isAnchored = false;

  /// Where the touch that is down has stopped a movement, so it is not a tap.
  final stoppedByTouch = <Axis>{};

  /// It is held, dragged, flung or animated.
  bool isMoving = false;

  /// Scroll the content to an offset, as far as it goes.
  final movers = <Axis, void Function(double offset)>{};

  /// What accessibility modifiers say.
  WireAccessibility? accessibility;
  List<ui.TextRange> spelledRanges = const [];
  bool? wantsFocus;
  int transferRoles = 0;
  (ui.Offset, String)? spokenDragPoint, spokenDropPoint;
  bool listensForHover = false;
  String? help;

  bool get isVisibleModal {
    if (accessibility?.adds(Trait.modal) != true) return false;
    for (SceneNode? node = this; node != null; node = node.parent) {
      if (node.accessibility?.isHidden == true) return false;
    }
    return true;
  }

  /// What a screen reader calls a picture. Empty: nothing.
  String pictureName = '';

  /// Told when Swift has set `scrollOffset`.
  final requestListeners = <Axis, void Function(bool correctsLayout)>{};

  /// Of an opacity node. `opacity` is the one of a transition or an animation.
  double contentOpacity = 1;
  double get totalOpacity => (opacity * contentOpacity).clamp(0.0, 1.0);

  /// Whether the node has a picture of its own, not only that of its children.
  bool get drawsItself => switch (kind) {
    NodeKind.text || NodeKind.color || NodeKind.unsupported || NodeKind.shape || NodeKind.image || NodeKind.symbol || NodeKind.drawing => true,
    NodeKind.transform || NodeKind.projection || NodeKind.container || NodeKind.texture || NodeKind.textField || NodeKind.button || NodeKind.opacity || NodeKind.clip || NodeKind.scroll || NodeKind.untouchable || NodeKind.contentShape || NodeKind.gesture || NodeKind.sheet => false,
  };

  bool isEnabled = true;

  /// A custom ButtonStyle receives enablement updates through the accessibility operation.
  bool get takesTap => kind == NodeKind.button && isEnabled && accessibility?.isDisabled != true;

  /// Opacity applied while this button is held (`1` when it does not dim itself), or Swift is told for an app's own style.
  double heldOpacity = 1;
  bool get dimsWhenHeld => heldOpacity < 1;
  bool hearsPress = false;
  String unsupported = '';
  TextPainting? _painting;
  ({String text, ui.TextRange range, ui.Color color})? _textSelection;

  (ui.Offset, ui.Size) get selectionPlacement => _placement;

  void setTextSelection(ui.TextRange? range, ui.Color color) {
    final source = text;
    final selection = range == null || range.isCollapsed || source?.isSelectable != true
        ? null : (text: source!.string, range: range, color: color);
    if (selection == _textSelection) return;
    _textSelection = selection;
    if (_scene case final scene?) scene.textSelectionChanges.value++;
  }
  ui.Size? _paintedSize;
  NumericTransition? _digits;

  /// Laid out for the node's own width, as it was measured.
  ui.Paragraph? get paragraph => painting?.paragraph;

  TextPainting? get painting {
    final text = this.text;
    // A frame can precede the transition in the same batch. Keep the last
    // shaped paragraph until we need the new size or transfer it to the roll.
    if (_paintedSize != frame.size) {
      _forgetParagraph();
      _paintedSize = frame.size;
    }
    // Swift rounds sizes up to a pixel. The rest is for the rounding of numbers only: with more, a word that was measured on the next line
    // fits on this one.
    if (text == null) return null;
    if (_painting != null) return _painting;
    final stats = _scene?.profile;
    stats?.paragraphs++;
    stats?.layout.start();
    try {
      return _painting = TextPainting(text, text.layout(frame.width + 0.01, height: frame.height));
    } finally {
      stats?.layout.stop();
    }
  }

  void _forgetParagraph() {
    _painting?.dispose();
    _painting = null;
  }

  /// Gives back what was made for painting. A symbol or a text that is painted again is made again.
  void _release() {
    _digits?.previous.dispose();
    _digits = null;
    _forgetParagraph();
    drawing?.dispose();
    drawing = null;
    shape?.dispose();
    textPaint?.dispose();
    _paintAssets?.values.forEach((image) => image?.dispose());
    _paintAssets = null;
    symbol?.dispose();
    shownImage?.dispose();
    shownImage = null;
  }

  /// From the origin of the scene.
  ui.Offset get position {
    var result = frame.topLeft + ui.Offset(offsetX, offsetY);
    for (var node = parent; node != null; node = node.parent) {
      result += node.frame.topLeft + ui.Offset(node.offsetX, node.offsetY) - node.scrollOffset;
    }
    return result;
  }

  /// The scene position in this node's own coordinates.
  ui.Offset? localPoint(ui.Offset position) {
    final transform = toScene;
    if (transform.determinant().abs() < 1e-12) return null;
    final inverse = Matrix4.tryInvert(transform);
    if (inverse == null) return null;
    final local = MatrixUtils.transformPoint(inverse, position);
    return local.isFinite ? local : null;
  }

  /// From this node's own coordinates to those of the scene, as _paint does it.
  Matrix4 get toScene {
    final ancestor = parent;
    if (ancestor == null) return toParent;
    // A stack of list, clip and button nodes usually only translates.
    // Accumulate into the one matrix owned by this query.
    final result = ancestor.childrenToScene;
    if (isTransformed) return result..multiply(toParent);
    return result..translateByDouble(frame.left + offsetX, frame.top + offsetY, 0, 1);
  }

  /// The same for what is in it: it can be scrolled.
  Matrix4 get childrenToScene {
    final result = toScene;
    if (scrollOffset != ui.Offset.zero) result.translateByDouble(-scrollOffset.dx, -scrollOffset.dy, 0, 1);
    return result;
  }

  /// From this node's own coordinates to those of its parent's children.
  Matrix4 get toParent {
    final own = Matrix4.translationValues(frame.left + offsetX, frame.top + offsetY, 0);
    if (scaleX != 1 || scaleY != 1 || degrees != 0) {
      final x = frame.width * anchorX, y = frame.height * anchorY;
      own
        ..multiply(Matrix4.translationValues(x, y, 0))
        ..multiply(Matrix4.rotationZ(degrees * math.pi / 180))
        ..multiply(Matrix4.diagonal3Values(scaleX, scaleY, 1))
        ..multiply(Matrix4.translationValues(-x, -y, 0));
    }
    if (_effect case final effect?) own.multiply(effect);
    return own;
  }

  /// At the vanishing line the projected rectangle has no finite extent.
  bool hasFiniteBounds(ui.Rect bounds) {
    if (bounds.isFinite && bounds.size.isFinite) return true;
    _scene?._reportProjectionError();
    return false;
  }

  /// Scrolls it into view, in all scroll views around it.
  void reveal() {
    // Scroll offsets are local distances. Project into each viewport before
    // measuring the displacement so a rotated axis or a scale is applied once.
    var from = toParent;
    var bounds = ui.Offset.zero & frame.size;
    for (var node = parent; node != null; node = node.parent) {
      final scroll = node.scroll;
      if (scroll == null) {
        from = node.toParent..multiply(from);
        continue;
      }
      final target = MatrixUtils.transformRect(from, bounds).shift(-node.scrollOffset);
      if (!hasFiniteBounds(target)) return;
      final view = ui.Offset.zero & node.frame.size;
      double move(double start, double end, double from, double to) => start < from || end - start > to - from ? start - from : math.max(0, end - to);
      final dx = move(target.left, target.right, view.left, view.right), dy = move(target.top, target.bottom, view.top, view.bottom);
      if (scroll.isHorizontal && dx != 0) node.movers[Axis.horizontal]?.call(node.scrollOffset.dx + dx);
      if (scroll.isVertical && dy != 0) node.movers[Axis.vertical]?.call(node.scrollOffset.dy + dy);
      // It is somewhere in there then.
      from = node.toParent;
      bounds = view;
    }
  }

  /// The way back of what _paint does, from the coordinates of the parent's children. Null: nothing of it can be there.
  ui.Offset? toLocal(ui.Offset position) {
    final local = position - frame.topLeft - ui.Offset(offsetX, offsetY);
    if (!isTransformed) return local;
    final inverse = Matrix4.tryInvert(toParent);
    if (inverse == null) return null;
    final point = MatrixUtils.transformPoint(inverse, position);
    return point.isFinite ? point : null;
  }

  /// What cuts the children, in its own coordinates.
  ui.Path? get _childClip => scroll?.clips == true || backgroundExtension != null
      ? (ui.Path()..addRect(ui.Offset.zero & frame.size)) : _placedClip;

  ui.Rect? get childClipBounds => _childClip?.getBounds();

  /// For `.contentShape(...).onTapGesture`, the tap target wraps the shape.
  /// Follow only the single chain of effects, never a sibling or another control.
  bool? _wrappedShapeContains(ui.Offset local) {
    var node = this;
    ui.Offset? point = local;
    while (node.children.length == 1) {
      node = node.children.single;
      if (node.kind != NodeKind.contentShape && node.kind != NodeKind.opacity &&
          node.kind != NodeKind.clip && node.kind != NodeKind.transform && node.kind != NodeKind.projection && node.kind != NodeKind.container) break;
      // A clip can restrict a wrapped content shape. Without a content shape,
      // the label's clip and hit-testing settings belong to the label alone.
      if (point != null) point = node.toLocal(point);
      if (point != null && node._childClip?.contains(point) == false) point = null;
      if (node.hitPath case final path?) return point != null && path.contains(point);
    }
    return null;
  }

  /// Null excludes the whole branch. Outside the frame, children can still
  /// take a touch. An explicit content shape defines the control's own area.
  bool? _isInside(ui.Offset local, ui.Rect bounds) {
    if (_childClip?.contains(local) == false) return null;
    if (kind == NodeKind.textField && field?.borderContour()?.getOuterPath(bounds).contains(local) == false) return null;
    final shape = kind == NodeKind.button || kind == NodeKind.gesture ? _wrappedShapeContains(local) : hitPath?.contains(local);
    if (shape != null) return shape ? true : null;
    return bounds.contains(local);
  }

  /// Whether a scroll view has a size and content. Without them its first offset is not known yet.
  bool get hasScrollSizes => scroll?.extent.isEmpty == false && !frame.isEmpty;

  /// Sets the first offset of a scroll view as far as its content is known. Returns whether that has moved it.
  bool anchor() {
    final scroll = this.scroll, anchor = scroll?.anchor;
    if (scroll == null || anchor == null || isAnchored || !hasScrollSizes) return false;
    final target = ui.Offset(
      scroll.isHorizontal ? math.max(0, scroll.extent.width - frame.width) * anchor.dx : 0,
      scroll.isVertical ? math.max(0, scroll.extent.height - frame.height) * anchor.dy : 0,
    );
    if (target == scrollOffset) return false;
    _moveScroll(target);
    return true;
  }

  void _moveScroll(ui.Offset offset, {bool correctsLayout = false}) {
    scrollOffset = offset;
    for (final listener in requestListeners.values) {
      listener(correctsLayout);
    }
  }

  /// Whether a touch can reach it.
  bool get isTouchable {
    for (SceneNode? node = this; node != null; node = node.parent) {
      if (node.isMaskSource || node.kind == NodeKind.untouchable || node.totalOpacity <= 0) return false;
    }
    return true;
  }

  /// The actions are behind the translated body. Only the uncovered strip can take their taps.
  bool coversActions(ui.Offset local) {
    if (gesture?.isOpen != true || children.isEmpty) return false;
    final body = children.last;
    final point = body.toLocal(local);
    return point != null && (ui.Offset.zero & body.frame.size).contains(point);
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
  ui.Path? get visibleArea => _visibleArea();

  /// Embedded controls can have a smooth outer clip and a hard inner one.
  /// Keep separate clips so changing an edge never remounts an editor.
  (ui.Path?, ui.Path?) get widgetClips => (_visibleArea(hard: false), _visibleArea(hard: true));

  ui.Path? _visibleArea({bool? hard}) {
    ui.Path? result;
    for (var node = parent; node != null; node = node.parent) {
      if (hard != null && hard != node._hardClip) continue;
      final own = node._childClip?.transform(node.toScene.storage);
      if (own != null) result = result == null ? own : ui.Path.combine(ui.PathOperation.intersect, result, own);
    }
    return result;
  }
}

/// Optional counters for a frame probe. Attach before the first paint and
/// difference cumulative values at frame boundaries. No text or images retained.
class SceneProfile {
  /// Recording includes any uncached paragraph layouts made while painting.
  final recording = Stopwatch(), layout = Stopwatch();
  int paragraphs = 0, effectLayers = 0, liveBlurs = 0;

  /// Source-layer clip area inside mask frames, in estimated physical pixels.
  /// Actual driver allocation depends on the renderer and hardware.
  int maskPixels = 0;

  /// Current decoded RGBA estimate for retained sheet backdrops.
  int glassBytes = 0;

  /// Clipped control blurs drawn in the most recent scene recording.
  int controlBlurs = 0;
}

/// The nodes as of the last batch. Batches of hidden steps are applied like all others and painted with the next visible frame.
class Scene {
  Scene({this.images = ImageCatalog.empty, this.screenReply});

  static const magic = 0x31424653, major = 2;

  final ImageCatalog images;
  /// Only a visit from a native activity can receive screen-specific services.
  ScreenReply? screenReply;
  SceneProfile? profile;

  int _fontGeneration = 0;

  void fontsChanged() {
    _fontGeneration++;
    for (final node in nodes.values) {
      node._forgetParagraph();
    }
  }

  // Attached render objects contribute resources that the wire scene does not
  // own. These readers run only when a caller asks for a snapshot.
  final renderResourceReaders = <void Function(LiveResources)>{};
  int _dragPictures = 0, _dragImages = 0;

  LiveResources liveResources() {
    final live = LiveResources()..dragPictures = _dragPictures..dragImages = _dragImages;
    for (final encoded in _dataImages.values) {
      if (encoded.image case final image?) live.images.add(image);
    }
    if (_shaderPrograms.retainedSamplerProbe case final image?) live.images.add(image);
    for (final node in nodes.values) {
      // Inspect the cached paragraph directly. The painting getter lays out text.
      if (node._painting case final painting?) live.paragraphs.addAll(painting.retainedParagraphs);
      if (node._digits?.previous case final painting?) live.paragraphs.addAll(painting.retainedParagraphs);
      if (node.symbol case final symbol?) live.paragraphs.addAll(symbol.retainedParagraphs);
      if (node.drawing case final drawing?) {
        live.paragraphs.addAll(drawing.retainedParagraphs);
        live.images.addAll(drawing.retainedImages);
      }
      if (node.shownImage?.image case final image?) live.images.add(image);
      for (final asset in node._paintAssets?.values ?? const <ShownImage?>[]) {
        if (asset?.image case final image?) live.images.add(image);
      }
      if (node.shape case final shape?) live.images.addAll(shape.retainedCrops);
      if (node.textPaint?.retainedCrop case final image?) live.images.add(image);
    }
    for (final read in renderResourceReaders) {
      read(live);
    }
    return live;
  }

  /// Decoded in-memory data images only. Asset images use Flutter's cache.
  int get dataImageBytes => _dataImages.values.fold(0, (sum, picture) {
    final image = picture.image;
    return image == null ? sum : sum + image.width * image.height * 4;
  });

  /// Distinct fragment assets requested, including pending and failed loads.
  /// This cannot measure graphics driver pipeline compilation.
  int get shaderRequests => _shaderPrograms.requestCount;

  final _dataImages = <int, EncodedPicture>{};
  final _plusDarkerNodes = <SceneNode>{};
  int _shaderRevision = 0;
  late final _shaderPrograms = ShaderPrograms(
    onLoaded: () { _shaderRevision++; loadedImages.value++; },
    report: (message) => _reportRenderingError(message, onDrawingError),
  );

  @visibleForTesting
  Future<void> get pendingShaders => _shaderPrograms.pending;

  ui.Image? encodedImage(int id) => _dataImages[id]?.image;
  bool? dark;
  final keyHandlers = <int>{};
  final _pointerTargets = <SceneNode>{};
  final _systemGestureNodes = <SceneNode>{};
  bool get hasPointerTargets => _pointerTargets.isNotEmpty;
  final _focusable = <SceneNode>{};
  Iterable<SceneNode> get focusable => _focusable.where((node) => !node.inMaskSource);

  /// Of the whole view, for the screen reader. Texts bring their own.
  ui.TextDirection textDirection = ui.TextDirection.ltr;

  /// Counts the pictures that came after the batch that shows them.
  final loadedImages = ValueNotifier(0);
  final indicatorChanges = ValueNotifier(0);

  final _dragSources = <SceneNode>{};
  final _dropTargets = <SceneNode>{};
  bool get hasDropTargets => _dropTargets.isNotEmpty;
  SceneNode? _dragPreview;
  final localDrag = ValueNotifier<(ui.Offset, SceneNode?, SceneNode?)?>(null);
  int? spokenDragSource;
  /// The button under the finger.
  final heldButton = ValueNotifier<SceneNode?>(null);

  /// How much of a held button is left to see, measured on iOS 27.3:
  /// Default/borderless 0.2 in light and 0.4 in dark. Plain 0.75 in both.
  /// Bordered and prominent 0.75 in light and 0.8 in dark.
  static const heldOpacity = 0.2;
  static const heldOpacityDark = 0.4;
  static const heldOpacityPlain = 0.75;
  static const heldOpacityBorderedDark = 0.8;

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
    node.drawing?.refreshImages();
    node._paintAssets?.updateAll(_loadAsset);
    if (node.image case final picture?) node.shownImage = _loadAsset(picture.name, node.shownImage);
  }

  ShownImage? _loadAsset(String? name, ShownImage? previous) {
    final file = images.images[name]?.file(pixelRatio);
    if (file?.$2 == previous?.key) return previous;
    previous?.dispose();
    return file == null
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
    _fixedControls = null;
    _shaderPrograms.dispose();
    for (final node in nodes.values) {
      node._release();
    }
    for (final picture in _dataImages.values) {
      picture.dispose();
    }
    _dataImages.clear();
  }

  final _symbolFrames = <int, SymbolFrame>{};

  SymbolFrame? _symbolFrame(SceneNode node) {
    for (SceneNode? ancestor = node; ancestor != null; ancestor = ancestor.parent) {
      final frame = _symbolFrames[ancestor.id];
      if (frame != null) return frame;
    }
    return null;
  }

  final root = SceneNode(0);
  late final Map<int, SceneNode> nodes = {0: root};

  /// What the app uses and Swift or this package does not support. Swift has logged it.
  final reports = <String>[];

  void Function(String message) onProjectionError = (_) {};
  void Function(String message) onNumericTextError = (_) {};
  void Function(String message) onDrawingError = (_) {};

  void _reportProjectionError() {
    _reportRenderingError('projectionEffect / rotation3DEffect: non-finite bounds for accessibility or scrolling', onProjectionError);
  }

  void _reportRenderingError(String message, void Function(String) notify) {
    if (reports.contains(message)) return;
    reports.add(message);
    notify(message);
  }

  /// What Swift asks for and nobody has done yet.
  final services = <ServiceRequest>[];

  /// The scroll views, those around others first.
  List<SceneNode> get scrolls {
    int depth(SceneNode node) => node.parent == null ? 0 : 1 + depth(node.parent!);
    final depths = {for (final node in _scrolls) node: depth(node)};
    return _scrolls.where((node) => !node.inMaskSource).toList()..sort((a, b) => depths[a]!.compareTo(depths[b]!));
  }

  final _scrolls = <SceneNode>{};
  final _gestures = <SceneNode>{};
  final _sheets = <SceneNode>{};
  final _glassNodes = <SceneNode>{};
  bool get hasGlassSurfaces => _glassNodes.isNotEmpty;
  bool get needsControlBlur => _glassNodes.any((node) => !node.glass!.reduceTransparency);
  Map<int, GlassSurface> _glassFrame = const {};
  _FixedControls? _fixedControls;
  bool get sharesControlBackdrop => identical(_glassFrame, _fixedControls?.surfaces);

  Map<int, GlassSurface> _composeGlass() {
    if (!hasGlassSurfaces) return const {};
    final members = <GlassMember>[];
    final button = heldButton.value;
    final pressedBounds = button == null || !button.takesTap
        ? null
        : MatrixUtils.transformRect(button.toScene, ui.Offset.zero & button.frame.size);
    void visit(SceneNode node, int presentation, double opacity, bool inButton) {
      if (node.isMaskSource || opacity <= 0) return;
      final visible = opacity * node.totalOpacity;
      final scope = node.kind == NodeKind.sheet ? node.id : presentation;
      if (node.glass case final glass? when visible > 0 && !node.frame.isEmpty) {
        final path = glass.path.inSize(glass.pathSize, node.frame.size).path.transform(node.toScene.storage);
        final bounds = path.getBounds();
        if (node.hasFiniteBounds(bounds) && !bounds.isEmpty) {
          members.add((id: node.id, effect: glass, path: path, clip: node.visibleArea, opacity: visible,
              progress: node.opacity.clamp(0.0, 1.0), presentation: scope, inButton: inButton,
              pressed: glass.interactive && pressedBounds?.overlaps(bounds) == true));
        }
      }
      for (final child in node.children) {
        visit(child, scope, visible, inButton || node.kind == NodeKind.button);
      }
    }
    visit(root, 0, 1, false);
    return glassSurfaces(members);
  }
  // Only a single, vertically translated card can reuse the page below.
  // Stacked sheets may themselves be part of another glass backdrop.
  SceneNode? get singleSheet => _sheets.length == 1 ? _sheets.single : null;
  SceneNode? get movingSheet {
    final sheet = singleSheet;
    if (sheet == null || sheet.offsetY == 0 || sheet.isTransformed || sheet.opacity != 1 || sheet.offsetX != 0) return null;
    return sheet;
  }

  final sheetMotion = ValueNotifier(0);
  final textSelectionChanges = ValueNotifier(0);
  bool onlySheetMotion = false;

  bool get hasSheets => _sheets.isNotEmpty;
  int get glassSheetCount => _sheets.where((node) => node.sheetGlassRadius != null).length;
  bool get hasGlassSheets => _sheets.any((node) => node.sheetGlassRadius != null);
  final _movingRows = <SceneNode>{};
  bool get hasTouch => _gestures.any((node) => node.gesture?.touchFlags != null && !node.gesture!.spatial);
  bool get hasSpatial => _gestures.any((node) => node.gesture?.spatial == true);
  bool get hasGestures => _gestures.isNotEmpty || _dragSources.isNotEmpty;

  /// A tap away from the row closes it, except on a layer in front of its list.
  SceneNode? openRowAt(ui.Offset position) {
    final rows = _gestures.where((node) => node.gesture!.isOpen && node.isTouchable);
    if (rows.isEmpty) return null;
    final target = _hit(root, position);
    if (target == null) return rows.first;
    final branches = <SceneNode, SceneNode>{};
    for (var child = target; child.parent != null; child = child.parent!) {
      if (child.isVisibleModal) break;
      branches[child.parent!] = child;
    }
    for (final row in rows) {
      if (row == target || branches.containsKey(row)) return row;
      for (var child = row; child.parent != null; child = child.parent!) {
        final parent = child.parent!, hit = branches[parent];
        if (parent == target) return row;
        if (hit == null) continue;
        // Other rows in the same list are ordinary outside taps.
        if (parent.kind == NodeKind.scroll || parent.children.indexOf(hit) <= parent.children.indexOf(child)) return row;
        break;
      }
    }
    return null;
  }

  /// What a screen reader finds. Made when one asks, from the scene as it was last shown.
  List<SpokenElement> get spoken => _spoken ??= spokenElements(this);
  List<SpokenElement>? _spoken;
  int get spokenRevision => _spokenRevision;
  int _spokenRevision = 0;
  final _decorations = <SceneNode>{};

  /// The text fields among them.
  Map<int, SpokenElement> get spokenFields => _spokenFields ??= {
    for (final element in _all(spoken))
      if (element.node.kind == NodeKind.textField) element.node.id: element,
  };
  Map<int, SpokenElement>? _spokenFields;

  /// The same modal scope, clipping and activation as the accessibility tree.
  Iterable<SpokenElement> get keyboardButtons sync* {
    if (!nodes.values.any((node) => node.takesTap)) return;
    for (final stop in _all(spoken)) {
      if (stop.isKeyboardButton) yield stop;
    }
  }

  static Iterable<SpokenElement> _all(List<SpokenElement> elements) => elements.expand((element) => [element, ..._all(element.children)]);

  /// Something has changed or moved.
  void changed() {
    if (_spoken == null) return;
    _spokenRevision++;
    _spoken = null;
    _spokenFields = null;
    _decorations.clear();
  }

  /// Check only a moving branch, once per projection for decorations.
  /// Everything that can give it a new stop invalidates the projection.
  void _moved(SceneNode node) {
    if (_spoken == null || _decorations.contains(node)) return;
    if (canMoveSpokenElement(node)) {
      changed();
    } else {
      _decorations.add(node);
    }
  }

  Iterable<SceneNode> get fields => nodes.values.where((node) => node.kind == NodeKind.textField && !node.inMaskSource);

  /// Applies one or more batches, in order.
  void apply(Uint8List bytes) {
    onlySheetMotion = movingSheet != null;
    final reader = WireReader(bytes);
    while (reader.offset < bytes.length) {
      final start = reader.offset;
      if (reader.u32() != magic) throw const FormatException('not a batch');
      final version = reader.u16();
      if (version != major) throw FormatException('batch version $version, not $major');
      reader.minor = reader.u16();
      reader
        ..i32()
        ..u32();
      final end = start + reader.u32();
      int? created;
      for (var count = reader.u32(); count > 0; count--) {
        final op = reader.u8(), id = reader.i32();
        _operation(reader, op, id, created == id);
        created = op == 1 ? id : null;
      }
      if (reader.offset != end) throw FormatException('a batch of ${end - start} bytes ends at ${reader.offset - start}');
    }
  }

  void _operation(WireReader reader, int op, int id, bool fresh) {
    if (_fixedControls?.dependencies.contains(id) == true) _fixedControls = null;
    if (onlySheetMotion && (op != 6 || id != singleSheet?.id)) onlySheetMotion = false;
    // By default a batch can change what a reader finds. Content, frame
    // and transition updates below can often keep the same projection.
    // Spoken drag actions depend on hit testing even a decorative layer.
    if (_spoken != null && (op != 2 && op != 3 && op != 6 && op != 0xa3 && op != 0xb2 ||
        _dragSources.isNotEmpty || _dropTargets.isNotEmpty)) changed();
    if (op == 0x70) {
      _dataImages[id] = EncodedPicture(reader.bytes(), () => loadedImages.value++, (error) => onImageError('data', error));
      return;
    }
    if (op == 0x71) {
      _dataImages.remove(id)?.dispose();
      return;
    }
    if (op == 1) {
      nodes[id] = SceneNode(id, this);
      return;
    }
    final node = nodes[id] ?? (throw FormatException('operation $op on the unknown node $id'));
    switch (op) {
      case 2 || 0x72:
        final kind = node.kind, visible = _spoken != null && node.totalOpacity > 0;
        _content(node, reader, fromData: op == 0x72, fresh: fresh);
        if (_spoken == null) break;
        if (kind != node.kind || visible != (node.totalOpacity > 0)) {
          changed();
          break;
        }
        switch (kind) {
          case NodeKind.color || NodeKind.shape || NodeKind.drawing || NodeKind.opacity ||
              NodeKind.symbol || NodeKind.image || NodeKind.texture:
            // Names and accessibility annotations have their own operations.
            break;
          case NodeKind.transform || NodeKind.projection:
            _moved(node);
          default:
            changed();
        }
      case 0x73:
        node.image!.readResize(reader);
      case 3:
        final frame = ui.Rect.fromLTWH(reader.f32(), reader.f32(), reader.f32(), reader.f32());
        if (frame != node.frame) _moved(node);
        node.frame = frame;
        if (node._anchored != null) node._updateAnchor();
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
        _symbolFrames.remove(id);
        _scrolls.remove(node);
        _gestures.remove(node);
        _dragSources.remove(node);
        _dropTargets.remove(node);
        if (_dragPreview == node) _dragPreview = null;
        _sheets.remove(node);
        _glassNodes.remove(node);
        _movingRows.remove(node);
        keyHandlers.remove(id);
        _focusable.remove(node);
        _pointerTargets.remove(node);
        _systemGestureNodes.remove(node);
        _plusDarkerNodes.remove(node);
      case 6:
        final opacity = reader.f32(), sx = reader.f32(), sy = reader.f32(), ax = reader.f32(), ay = reader.f32();
        final dx = reader.f32(), dy = reader.f32(), angle = reader.f32();
        if (_spoken != null) {
          if ((node.totalOpacity > 0) != (opacity * node.contentOpacity > 0)) {
            changed();
          } else if (node.scaleX != sx || node.scaleY != sy || node.anchorX != ax || node.anchorY != ay ||
              node.offsetX != dx || node.offsetY != dy || node.degrees != angle) {
            _moved(node);
          }
        }
        node
          ..opacity = opacity
          ..scaleX = sx
          ..scaleY = sy
          ..anchorX = ax
          ..anchorY = ay
          ..offsetX = dx
          ..offsetY = dy
          ..degrees = angle;
        if (onlySheetMotion && (node.opacity != 1 || node.isTransformed || node.offsetX != 0)) onlySheetMotion = false;
      case 7:
        reports.add(reader.string());
      case 8:
        node.accessibility = WireAccessibility.read(reader);
      case 9:
        node.pictureName = reader.string();
      case 10:
        services.add(ServiceRequest.read(reader, screenReply: screenReply));
      case 0x9c:
        final scheme = reader.u8();
        dark = scheme == 0 ? null : scheme == 2;
      case 0x9d:
        node.field!
          ..submitLabel = reader.u8()
          ..darkKeyboard = reader.flag();
      case 0x9e:
        node.accessibility!
          ..inputLabels = List.generate(reader.i32(), (_) => reader.string())
          ..customContent = List.generate(reader.i32(), (_) => (reader.string(), reader.string(), reader.flag()));
      case 0x9f:
        if (reader.flag()) {
          keyHandlers.add(id);
        } else {
          keyHandlers.remove(id);
        }
      case 0xa4:
        node.listensForHover = true;
        _pointerTargets.add(node);
      case 0xa5:
        node.help = reader.string();
        _pointerTargets.add(node);
      case 0xa8:
        node.scrollEdges = ScrollEdgeEffects.read(reader);
      case 0xad:
        node.field!
          ..alignmentRightToLeft = reader.flag()
          ..selectionAffinity = switch (reader.u8()) { 1 => ui.TextAffinity.upstream, 2 => ui.TextAffinity.downstream, _ => null }
          ..locale = typesettingLocale(reader.string())
          ..nominalSize = reader.f32();
      case 0xae:
        node.spelledRanges = List.generate(reader.i32(), (_) => ui.TextRange(start: reader.i32(), end: reader.i32()));
      case 0xaf:
        node.field!.borderShape = reader.u8();
      case 0xb3:
        node._systemGestureEdges = reader.u8();
        if (node._systemGestureEdges != 0) {
          _systemGestureNodes.add(node);
        } else {
          _systemGestureNodes.remove(node);
        }
      case 0xb1:
        final flags = reader.u8();
        node
          .._hardClip = flags & 2 != 0
          .._rectangularClip = flags & 4 != 0;
        node._clip!.fillType = flags & 1 != 0 ? ui.PathFillType.evenOdd : ui.PathFillType.nonZero;
        if (node._needsClipMask) _shaderPrograms.request(ShaderPrograms.binaryCoverage);
      case 0xb2:
        final motion = reader.u8();
        if (motion == 0) {
          _symbolFrames.remove(id);
        } else {
          _symbolFrames[id] = SymbolFrame(motion, reader.u8(), reader.f32());
        }
      case 0xa3:
        final action = reader.u8();
        if (action == 0) {
          final progress = reader.f32();
          node._digits?.progress = progress;
        } else {
          node._digits?.previous.dispose();
          node._digits = null;
          if (action != 3 && node._painting != null) {
            node._digits = NumericTransition(node._painting!, down: action == 2);
            node._painting = null;
          }
        }
      case 0xa2:
        node.transferRoles = reader.u8();
        if (node.transferRoles & 1 != 0) {
          _dragSources.add(node);
        } else {
          _dragSources.remove(node);
        }
        if (node.transferRoles & 2 != 0) {
          _dropTargets.add(node);
        } else {
          _dropTargets.remove(node);
        }
        if (node.transferRoles & 4 != 0) {
          _dragPreview = node;
        } else if (_dragPreview == node) {
          _dragPreview = null;
        }
      case 0xaa:
        (ui.Offset, String)? point() => reader.flag() ? (ui.Offset(reader.f32(), reader.f32()), reader.string()) : null;
        node.spokenDragPoint = point();
        node.spokenDropPoint = point();
      case 0xa0:
        node.wantsFocus = reader.flag();
        _focusable.add(node);
      case 0xb0:
        node.field!.styles = EditorStyles.read(reader);
      case 0xa1:
        node.field!
          ..keyboard = reader.u8()
          ..capitalization = reader.u8()
          ..disableCorrection = reader.flag()
          ..autofillHint = reader.string();
      default:
        throw FormatException('unknown operation $op');
    }
  }

  void _content(SceneNode node, WireReader reader, {required bool fromData, required bool fresh}) {
    final code = reader.u8();
    node.backgroundExtension = code == 0x6c ? BackgroundExtension.read(reader) : null;
    node.glass = code == 0x6d ? GlassEffect.read(reader) : null;
    if (node.glass != null) {
      _glassNodes.add(node);
    } else if (!fresh) {
      _glassNodes.remove(node);
    }
    node.layer = code >= 0x64 && code <= 0x68 ? SceneLayer.read(code, reader) : null;
    if (!fresh) _plusDarkerNodes.remove(node);
    if (node.layer?.plusDarker == true) {
      _plusDarkerNodes.add(node);
      _shaderPrograms.request(ShaderPrograms.plusDarker);
    }
    node.shaderEffects = code == 0x69 ? WireShaderEffect.readList(reader, _shaderPrograms) : const [];
    node.innerShadow = code == 0x6a;
    node.shadow = code == 0x62 || code == 0x63 || node.innerShadow ? DropShadow.read(reader) : null;
    node.kind = switch (code) {
      0x62 || >= 0x64 && <= 0x69 || 0x6c || 0x6d => NodeKind.container,
      0x63 || 0x6a => NodeKind.shape,
      0x6b || 0x6e => NodeKind.text,
      0x90 => NodeKind.gesture,
      0x95 || 0x96 => NodeKind.sheet,
      _ => NodeKind.of(code),
    };
    final previousPaintAssets = node._paintAssets;
    // A create followed immediately by content has no old resources,
    // interaction registrations or effects to clear.
    if (!fresh) {
      if (_focusable.remove(node)) node.wantsFocus = null;
      node
        ..scrollEdges = null
        .._anchored = null
        .._effect = null
        .._clip = null
        .._hardClip = false
        .._rectangularClip = false
        ..hitPath = null
        ..sheetGlassRadius = null
        ..sheetGlassBottomRadius = null
        ..sheetScrollsFirst = false
        .._systemGestureEdges = 0
        ..contentOpacity = 1;
      _systemGestureNodes.remove(node);
      node.symbol?.dispose();
      node.shape?.dispose();
      node.textPaint?.dispose();
      node._paintAssets = null;
      node
        ..symbol = null
        ..field = null
        ..shape = null
        ..textPaint = null
        ..textRendererPadding = null
        ..color = null
        ..isEnabled = true
        ..heldOpacity = 1
        ..hearsPress = false;
      if (node.text != null) {
        node
          .._forgetParagraph()
          ..text = null;
      }
      if (node.kind != NodeKind.drawing && code != 0x6e) {
        node.drawing?.dispose();
        node.drawing = null;
      }
      // The file stays while only the colour of a picture changes.
      if (node.kind != NodeKind.image && node.image != null) {
        node.image = null;
        node.shownImage?.dispose();
        node.shownImage = null;
      }
      if (node.kind != NodeKind.scroll && _scrolls.remove(node)) {
        node
          ..scroll = null
          ..scrollOffset = ui.Offset.zero;
      }
      if (_gestures.remove(node)) {
        node.gesture = null;
        _movingRows.remove(node);
      }
      _sheets.remove(node);
    }
    if (node.kind == NodeKind.scroll) _scrolls.add(node);
    WireImagePaint readImagePaint(WireReader reader) => WireImagePaint.read(reader, _shaderPrograms.report,
      asset: (name) => node._paintAssets?[name], encoded: encodedImage, usesAsset: (name) {
        (node._paintAssets ??= {}).putIfAbsent(name, () => _loadAsset(name, previousPaintAssets?.remove(name)));
      });
    switch (node.kind) {
      case NodeKind.transform:
        final dx = reader.f32(), dy = reader.f32(), sx = reader.f32(), sy = reader.f32(), angle = reader.f32();
        final ax = reader.f32(), ay = reader.f32();
        node._anchored = (dx, dy, sx, sy, angle, ax, ay);
        node._updateAnchor();
      case NodeKind.projection:
        final a = reader.f32(), b = reader.f32(), p = reader.f32();
        final c = reader.f32(), d = reader.f32(), q = reader.f32();
        node._effect = Matrix4(a,b,0,p, c,d,0,q, 0,0,1,0, reader.f32(),reader.f32(),0,reader.f32());
      case NodeKind.sheet:
        final expansion = reader.f32();
        node.sheetScrollsFirst = expansion < 0;
        node.sheetExpansion = node.sheetScrollsFirst ? -expansion - 1 : expansion;
        if (code == 0x95 || code == 0x96) node.sheetGlassRadius = reader.f32();
        if (code == 0x96) node.sheetGlassBottomRadius = reader.f32();
        _sheets.add(node);
      case NodeKind.gesture:
        node.gesture = code == 0x90 ? GestureContent.touch(reader) : GestureContent.read(reader);
        _gestures.add(node);
        if (node.gesture!.isMoving) _movingRows.add(node);
      case NodeKind.container || NodeKind.untouchable:
        break;
      case NodeKind.text:
        node.text = WireText.read(reader);
        if (code == 0x6b) node.textPaint = WirePaint.read(reader, _shaderPrograms, readImagePaint);
        if (code == 0x6e) {
          final top = reader.f32(), left = reader.f32(), bottom = reader.f32(), right = reader.f32();
          node.textRendererPadding = EdgeInsets.fromLTRB(left, top, right, bottom);
          node.drawing = Drawing.read(reader, _loadAsset, encodedImage, _shaderPrograms, node.drawing);
        }
      case NodeKind.color:
        node.color = ui.Color(reader.u32());
      case NodeKind.texture:
        node.textureId = reader.i32();
        node.textureFill = reader.flag();
      case NodeKind.textField:
        node.field = FieldContent.read(reader);
      case NodeKind.button:
        final flags = reader.u8();
        node
          ..isEnabled = flags & 1 != 0
          ..heldOpacity = flags & 2 == 0
              ? 1
              : flags & 24 == 24
              ? heldOpacityBorderedDark
              : flags & 16 != 0
              ? heldOpacityPlain
              : flags & 8 != 0
              ? heldOpacityDark
              : heldOpacity
          ..hearsPress = flags & 4 != 0;
      case NodeKind.shape:
        node.shape = WireShape.read(reader, _shaderPrograms, readImagePaint);
      case NodeKind.drawing:
        node.drawing = Drawing.read(reader, _loadAsset, encodedImage, _shaderPrograms, node.drawing);
      case NodeKind.opacity:
        node.contentOpacity = reader.f32();
      case NodeKind.clip:
        node._clip = WirePath.read(reader);
      case NodeKind.contentShape:
        final path = WirePath.read(reader).path;
        if (reader.flag()) path.fillType = ui.PathFillType.evenOdd;
        node.hitPath = path;
      case NodeKind.image:
        node.image = WireImage.read(reader, fromData: fromData);
        _showImage(node);
      case NodeKind.symbol:
        node.symbol = WireSymbol.read(reader);
      case NodeKind.scroll:
        final scroll = node.scroll = ScrollContent.read(reader);
        if (scroll.request != node.scrollRequest) {
          node
            ..scrollRequest = scroll.request
            ..isAnchored = true;
          if (scroll.animatesRequest && node.movers.isNotEmpty) {
            node.movers[Axis.horizontal]?.call(scroll.requestedOffset.dx);
            node.movers[Axis.vertical]?.call(scroll.requestedOffset.dy);
          } else {
            node._moveScroll(scroll.requestedOffset, correctsLayout: scroll.correctsLayout);
          }
        }
      case NodeKind.unsupported:
        node.unsupported = reader.string();
    }
    previousPaintAssets?.values.forEach((image) => image?.dispose());
  }

  /// Solid backgrounds at the status bar, blended in paint order.
  ui.Color? barColorAt(ui.Offset position) {
    ui.Color? find(SceneNode node, ui.Offset point) {
      if (node.isMaskSource || node.totalOpacity <= 0) return null;
      final local = node.toLocal(point);
      if (local == null || node._childClip?.contains(local) == false) return null;
      ui.Color? front;
      for (final child in node.children.reversed) {
        final color = find(child, local + node.scrollOffset);
        if (color == null) continue;
        front = front == null ? color : ui.Color.alphaBlend(front, color);
        if (front.a == 1) return front;
      }
      if (node.kind != NodeKind.color && node.kind != NodeKind.shape) return front;
      final (shift, size) = node._placement;
      if (!(shift & size).contains(local)) return front;
      final color = node.kind == NodeKind.color ? node.color : node.shape!.solidFillAt(local - shift, size);
      if (color == null || color.a == 0) return front;
      final back = color.withValues(alpha: color.a * node.visibleOpacity);
      return front == null ? back : ui.Color.alphaBlend(front, back);
    }
    return find(root, position);
  }

  SceneNode? transferAt(ui.Offset position, {required bool source, bool Function(SceneNode)? matches}) {
    final role = source ? 1 : 2;
    for (var node = _hit(root, position); node != null; node = node.parent) {
      if (node.transferRoles & role != 0 && canFocus(node) && (matches == null || matches(node))) return node;
    }
    return null;
  }

  /// The front-most enabled button at a position of the scene, unless a text field lies in front of it.
  SceneNode? buttonAt(ui.Offset position) {
    final node = _buttonOrFieldAt(root, position);
    return node?.kind == NodeKind.button ? node : null;
  }

  bool fieldAt(SceneNode field, ui.Offset position) =>
      identical(_hit(root, position), field) && identical(_buttonOrFieldAt(root, position), field);

  Iterable<SceneNode> get selectableTexts => nodes.values.where((node) {
    if (node.text?.isSelectable != true || node.text!.string.isEmpty || node.frame.isEmpty || !canFocus(node)) return false;
    // A Button owns its label and keeps its tap and press behavior.
    for (var ancestor = node.parent; ancestor != null; ancestor = ancestor.parent) {
      if (ancestor.kind == NodeKind.button) return false;
    }
    return true;
  });

  bool selectableTextAt(SceneNode node, ui.Offset position) =>
      node.text?.isSelectable == true && identical(_hit(root, position), node);

  bool canFocus(SceneNode node) {
    if (!node.isTouchable || isCoveredByModal(node)) return false;
    for (SceneNode? current = node; current != null; current = current.parent) {
      if (current.accessibility?.isDisabled == true) return false;
    }
    return true;
  }

  SceneNode? focusAt(ui.Offset position) {
    for (var node = _hit(root, position); node != null; node = node.parent) {
      if (node.kind == NodeKind.textField) return null;
      if (node.wantsFocus != null) return canFocus(node) ? node : null;
    }
    return null;
  }

  bool isCoveredByModal(SceneNode node) {
    final scope = modalScope(root);
    for (SceneNode? current = node; current != null; current = current.parent) {
      if (scope.contains(current)) return false;
    }
    return true;
  }

  SceneNode? _buttonOrFieldAt(SceneNode node, ui.Offset position) {
    if (node.transferRoles & 4 != 0 || node.isMaskSource || node.totalOpacity <= 0 || node.kind == NodeKind.untouchable) return null;
    final local = node.toLocal(position);
    if (local == null) return null;
    final isInside = node._isInside(local, ui.Offset.zero & node.frame.size);
    if (isInside == null) return null;
    if (node.coversActions(local)) return _buttonOrFieldAt(node.children.last, local);
    for (final child in node.children.reversed) {
      final hit = _buttonOrFieldAt(child, local + node.scrollOffset);
      if (hit != null) return hit;
    }
    // The backdrop belongs to the modal. Empty space in a sheet must not
    // fall through to a button or an editable field in the presenting page.
    if (!isInside) return null;
    if (node.isVisibleModal || node.kind == NodeKind.sheet) return node;
    return node.kind == NodeKind.textField || node.takesTap ? node : null;
  }

  /// The scroll views at a position, the inner ones first. What covers them, for example a sheet, keeps them still.
  List<SceneNode> scrollsAt(ui.Offset position) {
    final result = <SceneNode>[];
    _hit(root, position, scrolls: result);
    return result;
  }

  SceneNode? sheetAt(ui.Offset position) {
    for (var node = _hit(root, position); node != null; node = node.parent) {
      if (node.kind == NodeKind.sheet) return node;
    }
    return null;
  }

  /// Like scrollsAt, but for a slider, a row, its handle and any menu around it.
  List<SceneNode> gesturesAt(ui.Offset position) {
    final result = <SceneNode>[];
    _hit(root, position, gestures: result);
    return result;
  }

  /// Inner first. Use the same clips, scrolling, transforms and frontmost branch as touch.
  Map<SceneNode, ui.Offset> pointerTargetsAt(ui.Offset position) {
    final targets = <SceneNode, ui.Offset>{};
    if (hasPointerTargets) _hit(root, position, pointers: targets);
    return targets;
  }

  /// The front-most node at the position, collecting the scroll views and gestures around it.
  SceneNode? _hit(SceneNode node, ui.Offset position, {List<SceneNode>? scrolls, List<SceneNode>? gestures, Map<SceneNode, ui.Offset>? pointers}) {
    if (node.transferRoles & 4 != 0 || node.isMaskSource || node.totalOpacity <= 0 || node.kind == NodeKind.untouchable) return null;
    final local = node.toLocal(position);
    if (local == null) return null;
    final (shift, size) = node.kind == NodeKind.shape ? node._placement : (ui.Offset.zero, node.frame.size);
    final isInside = node._isInside(local, shift & size);
    if (isInside == null) return null;
    SceneNode? hit;
    for (final child in node.children.reversed) {
      hit = _hit(child, local + node.scrollOffset, scrolls: scrolls, gestures: gestures, pointers: pointers);
      if (hit != null) break;
    }
    final covers = isInside && node.isVisibleModal ||
        (isInside &&
            switch (node.kind) {
              NodeKind.container => node.wantsFocus != null || node.transferRoles != 0 ||
                  (node.glass?.isMaterial == true && node.glass!.path.inSize(node.glass!.pathSize, size).path.contains(local)),
              NodeKind.transform || NodeKind.projection || NodeKind.opacity || NodeKind.clip || NodeKind.untouchable => false,
              NodeKind.contentShape => true,
              NodeKind.color => node.color!.a > 0,
              // Not a border: the fingers go through its inside.
              NodeKind.shape => node.shape!.isFilledAt(local - shift, size),
              // It is only an effect on its children.
              NodeKind.unsupported => !node.unsupported.startsWith('effect '),
              _ => true,
            });
    if (isInside && pointers != null && _pointerTargets.contains(node)) {
      pointers[node] = local;
      return hit ?? node;
    }
    if (hit == null && !covers) return null;
    if (isInside && node.kind == NodeKind.scroll) scrolls?.add(node);
    if (isInside && node.kind == NodeKind.gesture && node.accessibility?.isDisabled != true) gestures?.add(node);
    return hit ?? node;
  }

  void paint(ui.Canvas canvas) => _draw(canvas, null);

  // Paint the lifted subtree alone, without the source's parent scroll or clip.
  // Use the same drawing for the in-app preview and Android's drag shadow.
  double _dragScale(SceneNode node) => math.min(1, math.min(240 / node.frame.width, 200 / node.frame.height));

  void paintDrag(ui.Canvas canvas, ui.Offset point, SceneNode source) {
    final node = _dragPreview ?? source;
    if (node.frame.isEmpty || !node.frame.isFinite || nodes[node.id] != node) return;
    final scale = _dragScale(node);
    canvas.save();
    canvas.translate(point.dx - node.frame.width * scale / 2, point.dy - node.frame.height * scale + 8);
    canvas.scale(scale);
    canvas.translate(-node.frame.left - node.offsetX, -node.frame.top - node.offsetY);
    _paint(canvas, node, 0.9, null, null, null, null, preview: true);
    canvas.restore();
  }

  Future<Uint8List?> dragImage(SceneNode source) async {
    final node = _dragPreview ?? source;
    if (node.frame.isEmpty || !node.frame.isFinite || nodes[node.id] != node) return null;
    final size = node.frame.size * _dragScale(node);
    final ratio = pixelRatio.clamp(1.0, 4.0);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)..scale(ratio);
    paintDrag(canvas, ui.Offset(size.width / 2, size.height - 8), source);
    final picture = recorder.endRecording();
    _dragPictures++;
    try {
      final image = await picture.toImage((size.width * ratio).ceil(), (size.height * ratio).ceil());
      _dragImages++;
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data?.buffer.asUint8List();
      } finally {
        image.dispose();
        _dragImages--;
      }
    } finally {
      picture.dispose();
      _dragPictures--;
    }
  }

  /// Flutter may finish the current picture to paint a widget or a backdrop.
  /// The caller supplies a fresh scene-local canvas after each such boundary.
  void paintWithChildren(
    ui.Canvas Function() canvas,
    Set<int> childIds,
    void Function(SceneNode, double) paintChild, {
    void Function(SceneNode)? paintBackdrop,
    void Function(SceneNode, GlassSurface)? paintGlass,
    bool recordControls = false,
    VoidCallback? splitSheet,
    List<Object?>? Function()? backdropInputs,
    ui.Size? viewport,
    ui.Color? background,
  }) {
    final initial = canvas();
    final backdrop = hasGlassSheets ? paintBackdrop : null;
    final glass = hasGlassSurfaces ? paintGlass : null;
    _draw(initial, childIds.isEmpty && backdrop == null && splitSheet == null && glass == null
        ? null : _EmbeddedChildren(canvas, childIds, paintChild, backdrop, splitSheet, paintGlass: glass), backdropInputs, viewport, background, recordControls);
  }

  void _draw(ui.Canvas canvas, _EmbeddedChildren? embedded, [List<Object?>? Function()? inputs,
      ui.Size? viewport, ui.Color? background, bool recordControls = false]) {
    _glassFrame = recordControls ? _placeControls() : _composeGlass();
    if (embedded != null) {
      for (final node in _scrolls) {
        node._indicatorUnderGlass = recordControls && !(sharesControlBackdrop && _indicatorMissesControls(node));
      }
    }
    // Paint the lifted branch last up to its scroll viewport. Keep the scene's
    // child order intact for accessibility, hit testing and the next frame.
    final lifted = _movingRows.isEmpty ? null : <SceneNode, SceneNode>{};
    for (final row in _movingRows) {
      var child = row;
      while (child.parent != null) {
        final parent = child.parent!;
        lifted![parent] = child;
        if (parent.kind == NodeKind.scroll) break;
        child = parent;
      }
    }
    final program = _plusDarkerNodes.isEmpty ? null : _shaderPrograms.lookup(ShaderPrograms.plusDarker);
    if (program != null && embedded == null) {
      final size = viewport ?? root.children.fold<ui.Size>(ui.Size.zero, (size, child) =>
        ui.Size(math.max(size.width, child.frame.right), math.max(size.height, child.frame.bottom)));
      if (PlusDarkerSurface.canCapture(size, pixelRatio)) {
        final surface = PlusDarkerSurface(program, size, pixelRatio);
        if (background != null && background.a == 1) {
          surface.canvas.drawRect(ui.Offset.zero & size, ui.Paint()..color = background);
        }
        final compositor = _EmbeddedChildren(() => surface.canvas, const {}, (_, _) {}, null, null, surface: surface);
        _paint(surface.canvas, root, 1, ui.Offset.zero, lifted, compositor, inputs);
        surface.paint(canvas);
        _glassFrame = const {};
        return;
      }
    }
    _paint(canvas, root, 1, ui.Offset.zero, lifted, embedded, inputs);
    _glassFrame = const {};
  }

  double _edge(double value) {
    final pixels = value * pixelRatio;
    // Frames arrive as Float32. Recover half pixels lost to the wire conversion.
    final error = math.min(0.001, pixels.abs() / 16777216);
    return (pixels + 0.5 + error).floorToDouble() / pixelRatio;
  }

  (ui.Offset, ui.Size) _snap(ui.Offset origin, ui.Size size) {
    final left = _edge(origin.dx), top = _edge(origin.dy);
    final shift = ui.Offset(left, top) - origin;
    return (shift, ui.Size(_edge(origin.dx + size.width) - left, _edge(origin.dy + size.height) - top));
  }

  // Destination-in clears everything outside the source and leaves the
  // opaque part alone. Clear overflow on the completed destination and
  // limit the source layer to the remaining edge. A recording canvas can
  // have an unbounded clip. Use only proven bounds of simple filled leaves.
  (ui.Rect, ui.Rect)? _maskEdge(SceneNode mask, ui.Offset origin) {
    if (mask.totalOpacity != 1 || mask.isTransformed || mask.frame.topLeft != ui.Offset.zero ||
        mask.offsetX != 0 || mask.offsetY != 0 || mask.transferRoles & 4 != 0) return null;
    ui.Rect? bounds, solid;
    for (final child in mask.children) {
      if (child.children.isNotEmpty || child.isTransformed || child.shadow != null ||
          child.layer != null || child.shaderEffects.isNotEmpty || child.clip != null) return null;
      final color = child.color;
      if (child.kind == NodeKind.color) {
        if (color!.a == 0) continue;
      } else if (child.kind == NodeKind.shape) {
        final shape = child.shape!;
        if (shape.usesShader || shape.stroke != null || shape.pathSize.isEmpty) return null;
        final path = shape.path.getBounds();
        if (path.left < 0 || path.top < 0 || path.right > shape.pathSize.width || path.bottom > shape.pathSize.height) return null;
      } else {
        return null;
      }
      final position = child.frame.topLeft + ui.Offset(child.offsetX, child.offsetY);
      final (shift, size) = _snap(origin + position, child.frame.size);
      if (size.isEmpty) continue;
      final rect = (position + shift) & size;
      bounds = bounds?.expandToInclude(rect) ?? rect;
      if (child.kind == NodeKind.color && color!.a == 1 && child.totalOpacity == 1 && child.transferRoles & 4 == 0) {
        solid = rect;
      }
    }
    if (solid == null || bounds == null) return null;
    // Keep a physical pixel of overlap for rounding at the join.
    final edge = 1 / pixelRatio;
    if (solid.left == bounds.left && solid.right == bounds.right && solid.height > edge) {
      if (solid.top == bounds.top) return (bounds, ui.Rect.fromLTRB(bounds.left, solid.bottom - edge, bounds.right, bounds.bottom));
      if (solid.bottom == bounds.bottom) return (bounds, ui.Rect.fromLTRB(bounds.left, bounds.top, bounds.right, solid.top + edge));
    }
    if (solid.top == bounds.top && solid.bottom == bounds.bottom && solid.width > edge) {
      if (solid.left == bounds.left) return (bounds, ui.Rect.fromLTRB(solid.right - edge, bounds.top, bounds.right, bounds.bottom));
      if (solid.right == bounds.right) return (bounds, ui.Rect.fromLTRB(bounds.left, bounds.top, solid.left + edge, bounds.bottom));
    }
    return null;
  }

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

  /// Flutter makes a layer only as large as it believes the content to be, also when it is given a larger area. For the glyphs of a
  /// variable font that is up to a point too small, and their tops are cut off. This rectangle makes the layer large enough. Its opacity
  /// is far below the smallest step of a pixel; Flutter leaves out one with no opacity at all.
  static void _keepGlyphs(ui.Canvas canvas, ui.Rect area) =>
      canvas.drawRect(area, ui.Paint()..color = const ui.Color.from(alpha: 1e-4, red: 0, green: 0, blue: 0));

  /// `around` is the opacity of everything around the node. Like SwiftUI, an opacity fades each part of what is in it by itself, so
  /// where two of them overlap the lower one shines through the upper one.
  ui.Canvas _paint(ui.Canvas canvas, SceneNode node, double around, ui.Offset? parentOrigin,
      Map<SceneNode, SceneNode>? lifted, _EmbeddedChildren? embedded, List<Object?>? Function()? inputs,
      {bool preview = false, bool isPlusDarkerSource = false, _MaskClip? colorMask}) {
    if (!preview && node.transferRoles & 4 != 0) return canvas;
    final isHeld = node.dimsWhenHeld && node.takesTap && identical(node, heldButton.value);
    final inheritedOpacity = around * node.totalOpacity * (isHeld ? node.heldOpacity : 1);
    // A fully transparent mask must still erase its destination.
    if (inheritedOpacity <= 0 && !node.isMaskSource) return canvas;
    if (node.layer?.plusDarker == true && !isPlusDarkerSource) {
      if (embedded?.canComposite == true) {
        return embedded!.composite(canvas, (source) {
          _paint(source, node, around, parentOrigin, lifted, null, inputs, isPlusDarkerSource: true);
        });
      }
      if (_shaderPrograms.lookup(ShaderPrograms.plusDarker) != null) {
        _shaderPrograms.report('blendMode plusDarker: requires a scene-owned backdrop without embedded widgets or isolated ancestor effects');
      }
    }
    final shaderFilters = node.shaderEffects.isEmpty ? const <(WireShaderEffect, ui.ImageFilter)>[] :
        WireShaderEffect.prepare(node.shaderEffects, node.frame.size);
    if (_glassFrame[node.id] case final glass?) {
      final drawGlass = glass.effect.reduceTransparency ? null : embedded?.paintGlass;
      if (drawGlass != null && embedded!.canSplitEffects) {
        canvas = embedded.paint(canvas, () => drawGlass(node, glass));
      } else {
        inputs?.call()?.add(glass);
        if (drawGlass != null) {
          _reportRenderingError('${glass.effect.isMaterial ? 'Material' : 'glassEffect'}: backdrop cannot cross an isolated effect', onDrawingError);
        }
        final parent = node.parent;
        final inverse = parent == null ? null : Matrix4.tryInvert(parent.childrenToScene);
        if (parent == null || inverse != null) glass.paint(canvas, inverse == null ? glass.path : glass.path.transform(inverse.storage));
      }
    }
    final split = node.kind == NodeKind.sheet ? embedded?.splitSheet : null;
    if (split == null && embedded != null && node.sheetGlassRadius != null && !node.frame.isEmpty) {
      final backdrop = embedded.paintBackdrop;
      if (backdrop != null) canvas = embedded.paint(canvas, () => backdrop(node));
    }
    if (split != null) canvas = embedded!.paint(canvas, split);
    // Record the card at rest. Its layer supplies the presentation offset.
    final position = node.frame.topLeft + ui.Offset(node.offsetX, split == null ? node.offsetY : 0);
    // Snap the two edges in scene coordinates, once. A fractional parent must
    // not move all its descendants. Rotated or scaled subtrees keep their transform.
    final origin = parentOrigin == null || node.isTransformed ? null : parentOrigin + position;
    final (shift, size) = _paintPlacement(node, origin);
    final mask = node.layer?.kind == LayerKind.mask && node.children.lastOrNull?.isMaskSource == true ? node.children.last : null;
    final maskClip = mask == null ? null : _maskClip(node, mask, origin, inheritedOpacity);
    // When a color fills a shape, draw that outline directly inside the
    // color's rectangle. Circles then use drawCircle without a stencil pass.
    final fill = maskClip?.shape != null && node.children.length == 2 &&
        node.children.first.kind == NodeKind.color && !node.children.first.isTransformed ? maskClip : null;
    final edge = mask != null && maskClip == null && origin != null ? _maskEdge(mask, origin) : null;
    final useLayer = node.layer?.active == true && (maskClip == null || maskClip.group);
    final layerCount = (useLayer ? 1 : 0) + shaderFilters.length;
    final isolated = layerCount > 0;
    final opacity = isolated ? 1.0 : inheritedOpacity;
    if (isolated) profile?.effectLayers += layerCount;
    void begin(ui.Canvas target) {
      target.save();
      if (node.isTransformed) {
        target.transform(node.toParent.storage);
      } else {
        target.translate(position.dx + shift.dx, position.dy + shift.dy);
      }
      if (node.isMaskSource && profile != null) {
        final visible = target.getLocalClipBounds().intersect(ui.Offset.zero & size);
        if (!visible.isEmpty) {
          profile!.maskPixels += (visible.width * pixelRatio).round() * (visible.height * pixelRatio).round();
        }
      }
      if (maskClip != null && fill == null) {
        final rect = maskClip.rect;
        if (maskClip.shape case final shape?) {
          target.clipPath(shape.outlineAt(rect.size).path.shift(rect.topLeft));
        } else {
          target.clipRect(rect, doAntiAlias: origin == null);
        }
      }
      if (useLayer) {
        // dstIn must also erase transparent gaps. Its clip is the completed
        // destination, already bounded in the parent's coordinates.
        final area = node.isMaskSource ? target.getLocalClipBounds() :
            layerArea(target, size, _localBounds(node, origin)?.shift(-shift));
        node.layer!.begin(target, size, inheritedOpacity, area);
      }
      if (shaderFilters.isNotEmpty) WireShaderEffect.beginAll(target, shaderFilters, size, inheritedOpacity);
    }
    begin(canvas);
    // In paint order, including lifted rows, shadow sources and masks.
    // A sheet samples the prefix before its own geometry is appended.
    // Layout-only ancestors of the sheet move too. Only retain geometry
    // where it affects a drawing operation, clip or compositing group.
    final symbolFrame = _symbolFrames.isEmpty || (node.symbol == null && node.drawing == null && node.text?.symbols.isNotEmpty != true)
        ? null : _symbolFrame(node);
    final trace = inputs?.call();
    final front = lifted?[node];
    final contributes = trace != null && (node.drawsItself || node._clip != null || node.backgroundExtension != null || isolated || maskClip != null ||
        node.shadow != null || node.scroll?.clips == true || front?.gesture?.isMoving == true);
    if (contributes) {
      trace.add((node.kind, size, inheritedOpacity, node._clip, node.shadow, node.layer,
          node.scroll?.clips, front?.frame, origin == null ? node.toScene : origin + shift));
      if (maskClip != null) trace.add(maskClip);
      if (node.backgroundExtension != null || node.scrollEdges != null) {
        trace.add((node.backgroundExtension, node.scrollEdges, node.scrollOffset));
      }
      if (node.shaderEffects.isNotEmpty || node.shape?.usesShader == true || node.drawing != null || node.textPaint != null || node._needsClipMask) {
        trace.add((node.shaderEffects, _shaderRevision));
      }
      if (node.drawsItself) {
        trace.add((node.color, node.text, node.textPaint, node.shape, node.drawing, node.symbol, node.unsupported));
        if (node.text != null || node.drawing != null) trace.add(_fontGeneration);
        if (symbolFrame != null) trace.add(symbolFrame);
        if (node._textSelection != null) trace.add(node._textSelection);
        if (node._digits != null) trace.add(node._digits!.progress);
        if (node.image case final picture?) {
          trace.add((picture, picture.tile, picture.caps, node.shownImage?.scale,
              picture.id == null ? node.shownImage?.image : encodedImage(picture.id!)));
        }
        if (node.shape case final shape?) trace.addAll(shape.paintedImages);
        if (node.textPaint?.paintedImage case final image?) trace.add(image);
        if (node.drawing case final drawing?) trace.addAll(drawing.paintedImages);
      }
    }
    if (node.shadow case final shadow? when !node.innerShadow && shadow.color.a > 0) {
      final child = node.children.length == 1 ? node.children.single : null;
      final source = node.kind == NodeKind.shape ? node : child;
      canvas..save()..translate(shadow.offset.dx, shadow.offset.dy);
      // A simple path can cast its own shadow without a texture.
      if (source != null && source.children.isEmpty && (identical(source, node) || !source.isTransformed) &&
          (source.kind == NodeKind.shape || source.kind == NodeKind.color)) {
        final own = identical(source, node);
        final (delta, extent) = own ? (ui.Offset.zero, size) : source._placement;
        if (!own) {
          canvas.translate(source.frame.left + source.offsetX + delta.dx, source.frame.top + source.offsetY + delta.dy);
        }
        final alpha = own ? opacity : opacity * source.totalOpacity;
        if (source.kind == NodeKind.shape) {
          source.shape!.paint(canvas, extent, shadow: shadow, opacity: alpha, pixelRatio: pixelRatio);
        } else {
          final paint = ui.Paint()..color = source.color!;
          shadow.apply(paint, alpha);
          canvas.drawRect(ui.Offset.zero & extent, paint);
        }
      } else {
        final sourceBounds = _childrenBounds(node, origin);
        final area = layerArea(canvas, size, sourceBounds?.inflate(3 * shadow.radius));
        paintLayer(canvas, area, shadow.layerPaint, () {
          for (final child in node.children) {
            _paint(canvas, child, opacity, origin, lifted, null, inputs);
          }
        });
      }
      canvas.restore();
    }
    // The stationary row clip encloses the moving gesture node. Cast the
    // shadow before clipping the contents, still inside the scroll viewport.
    final backgroundCopies = node.backgroundExtension;
    if (backgroundCopies != null && !backgroundCopies.paint(canvas, size, pixelRatio, (local) {
      for (final child in node.children) {
        _paint(local, child, opacity, origin, lifted, null, null);
      }
    })) {
      _reportRenderingError('backgroundExtensionEffect: view exceeds the capture size limit', onDrawingError);
    }
    final outline = backgroundCopies == null ? node._clip?.inSize(node.frame.size, size).path : (ui.Path()..addRect(ui.Offset.zero & size));
    if (front?.gesture?.isMoving == true) {
      final paint = ui.Paint()
        ..color = ui.Color.fromRGBO(0, 0, 0, 0.18 * opacity)
        ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 4);
      const drop = ui.Offset(0, 2);
      if (outline == null) {
        canvas.drawRect(front!.frame.shift(drop), paint);
      } else {
        canvas.drawPath(outline.shift(drop), paint);
      }
    }
    // Impeller antialiases a path clip even when doAntiAlias is false.
    // Build an alpha mask around the children. A split around an embedded
    // control finishes that mask and starts a new one on the new canvas.
    final coverage = node._needsClipMask && node.children.isNotEmpty ? _shaderPrograms.coverageFilter : null;
    ui.Rect? clipArea;
    if (outline != null && coverage != null) {
      final area = outline.getBounds().inflate(2);
      final transform = Matrix4.fromFloat64List(canvas.getTransform());
      final visible = MatrixUtils.transformRect(transform, area).intersect(canvas.getDestinationClipBounds());
      if (PlusDarkerSurface.canCapture(visible.size, pixelRatio)) {
        clipArea = area;
      } else if (!visible.isEmpty) {
        _shaderPrograms.report('clipShape: hard edge exceeds the coverage capture size limit');
      }
    }
    void clip(ui.Canvas target) {
      if (outline == null) return;
      if (clipArea != null) {
        target
          ..clipRect(clipArea, doAntiAlias: false)
          ..saveLayer(clipArea, ui.Paint());
      } else if (node._rectangularClip) {
        target.clipRect(outline.getBounds(), doAntiAlias: false);
      } else {
        target.clipPath(outline, doAntiAlias: !node._hardClip);
      }
    }
    clip(canvas);
    final isFaded = opacity < 1 && node.drawsItself && !node.singleDraw;
    if (isFaded) {
      final area = layerArea(canvas, size, _leafBounds(node, size));
      canvas
        ..save()
        ..clipRect(area, doAntiAlias: false)
        ..saveLayer(area, ui.Paint()..color = ui.Color.fromRGBO(0, 0, 0, opacity));
      if (node.kind == NodeKind.text) _keepGlyphs(canvas, area);
      if (node.kind == NodeKind.symbol) _keepGlyphs(canvas, (ui.Offset.zero & size).inflate(size.shortestSide / 2));
    }
    switch (node.kind) {
      case NodeKind.text:
        if (node._textSelection case final selection? when
            node.text!.isSelectable && selection.text == node.text!.string) {
          final highlight = ui.Paint()..color = selection.color;
          for (final rect in node.painting!.selectionLayout(pixelRatio).boxes(selection.range)) {
            canvas.drawRect(rect.intersect(ui.Offset.zero & size), highlight);
          }
        }
        if (node.textRendererPadding != null) {
          node.drawing!.paint(canvas, size, pixelRatio, clip: node.drawingClip(size), symbolFrame: symbolFrame);
          break;
        }
        final target = node.painting!;
        final digits = node._digits;
        final painted = node.textPaint?.paintMasked(canvas, ui.Offset.zero & size, target.text.font.size,
            () => target.paint(canvas, pixelRatio, symbolFrame)) ?? false;
        if (!painted && (digits == null || !digits.paint(canvas, pixelRatio, target, size.height))) {
          if (digits != null) {
            _reportRenderingError(
              'Text: numericText needs one untruncated line of up to ${NumericTransition.maxColumns} measurable clusters '
              'and ${NumericTransition.maxCodeUnits} UTF-16 units',
              onNumericTextError,
            );
          }
          target.paint(canvas, pixelRatio, symbolFrame);
        }
      case NodeKind.color:
        final color = node.color!;
        final paint = ui.Paint()..color = opacity < 1 ? color.withValues(alpha: color.a * opacity) : color;
        if (colorMask == null) {
          canvas.drawRect(ui.Offset.zero & size, paint);
        } else {
          final offset = colorMask.rect.topLeft - position - shift;
          canvas
            ..clipRect(ui.Offset.zero & size, doAntiAlias: origin == null)
            ..translate(offset.dx, offset.dy);
          colorMask.shape!.outlineAt(colorMask.rect.size).draw(canvas, paint);
        }
      case NodeKind.unsupported:
        // Swift has logged it. A release build shows nothing.
        if (kDebugMode) _paintUnsupported(canvas, node);
      case NodeKind.shape:
        if (node.innerShadow) {
          node.shape!.paintWithInnerShadow(canvas, size, node.shadow!, pixelRatio: pixelRatio);
        } else {
          node.shape!.paint(canvas, size, opacity: isFaded ? 1 : opacity, pixelRatio: pixelRatio);
        }
      case NodeKind.drawing:
        node.drawing!.paint(canvas, size, pixelRatio, symbolFrame: symbolFrame);
      case NodeKind.image:
        final picture = node.image!;
        final image = picture.id == null ? node.shownImage?.image : encodedImage(picture.id!);
        if (image != null) picture.paint(canvas, size, image, scale: node.shownImage?.scale ?? picture.scale, opacity: isFaded ? 1 : opacity);
      case NodeKind.symbol:
        node.symbol!.paint(canvas, size, symbolFrame);
      case NodeKind.container:
        if (node.glass case final material? when material.isMaterial && node.inMaskSource) {
          if (!material.reduceTransparency) {
            _reportRenderingError('Material: masks use the tint alpha without live backdrop blur', onDrawingError);
          }
          final outline = material.path.inSize(material.pathSize, size).path;
          GlassSurface(outline, material, opacity, false).paint(canvas, outline);
        }
      case NodeKind.transform || NodeKind.projection:
      case NodeKind.texture || NodeKind.textField || NodeKind.button || NodeKind.opacity || NodeKind.clip || NodeKind.untouchable || NodeKind.contentShape || NodeKind.gesture || NodeKind.sheet:
        break;
      case NodeKind.scroll:
        if (node.scroll!.clips) canvas.clipRect(ui.Offset.zero & size);
        canvas.translate(-node.scrollOffset.dx, -node.scrollOffset.dy);
    }
    if (isFaded) canvas..restore()..restore();
    if (node.children.isNotEmpty) {
      if (shift != ui.Offset.zero) canvas.translate(-shift.dx, -shift.dy);
      final childOrigin = origin == null ? null : origin - node.scrollOffset;
      // Each picture of a masked subtree must end with its own alpha source.
      // The source is ordinary scene drawing, even when the content includes a widget.
      void finish(ui.Canvas target) {
        if (mask != null && maskClip == null) {
          if (edge != null) {
            // Let shadows, filters and antialiased transforms finish drawing
            // before clearing the transparent area of the isolated layer.
            target..save()
              ..clipRect(edge.$1, clipOp: ui.ClipOp.difference, doAntiAlias: false)
              ..drawColor(const ui.Color(0), ui.BlendMode.clear)
              ..restore()
              ..save()
              ..clipRect(edge.$2, doAntiAlias: false);
          }
          _paint(target, mask, opacity, childOrigin, lifted, null, inputs);
          if (edge != null) target.restore();
        }
        if (clipArea != null) {
          if (shift != ui.Offset.zero) target.translate(shift.dx, shift.dy);
          ShaderPrograms.maskCoverage(target, clipArea, coverage!, outline!, ui.Paint());
          target.restore();
        }
        for (var i = 0; i < layerCount; i++) { target.restore(); }
        target.restore();
      }
      if (embedded != null) {
        void resume(ui.Canvas target) {
          begin(target);
          clip(target);
          if (node.scroll?.clips == true) target.clipRect(ui.Offset.zero & size);
          target.translate(-node.scrollOffset.dx - shift.dx, -node.scrollOffset.dy - shift.dy);
        }
        embedded.ancestors.add((resume: resume, finish: finish, isolated: isolated || clipArea != null));
      }
      for (final child in node.children) {
        if (child != front && child != mask) {
          canvas = _paint(canvas, child, opacity, childOrigin, lifted, embedded, inputs, colorMask: fill);
        }
      }
      if (front != null && front != mask) canvas = _paint(canvas, front, opacity, childOrigin, lifted, embedded, inputs);
      if (node.scrollEdges case final edges? when node.scroll != null) {
        final extent = node.scroll!.extent;
        final scrollable = ui.Size(math.max(0, extent.width - size.width), math.max(0, extent.height - size.height));
        canvas.save();
        canvas.translate(node.scrollOffset.dx + shift.dx, node.scrollOffset.dy + shift.dy);
        edges.paint(canvas, size, node.scrollOffset, scrollable, (local) {
          local.save();
          local.translate(-node.scrollOffset.dx - shift.dx, -node.scrollOffset.dy - shift.dy);
          for (final child in node.children) {
            _paint(local, child, opacity, childOrigin, lifted, null, null);
          }
          local.restore();
        });
        canvas.restore();
      }
      embedded?.ancestors.removeLast();
      finish(canvas);
    } else {
      for (var i = 0; i < layerCount; i++) { canvas.restore(); }
      canvas.restore();
    }
    if (node.kind == NodeKind.scroll && node.paintsIndicatorInScene && node.visibleIndicators.isNotEmpty) {
      trace?.add((node.id, indicatorChanges.value));
      begin(canvas);
      if (opacity < 1) {
        final viewport = ui.Offset.zero & size;
        canvas
          ..clipRect(viewport, doAntiAlias: false)
          ..saveLayer(viewport, ui.Paint()..color = ui.Color.fromRGBO(0, 0, 0, opacity));
      }
      for (final axis in node.visibleIndicators) {
        node.indicatorPainters[axis]?.call(canvas, size);
      }
      if (opacity < 1) canvas.restore();
      canvas.restore();
    }
    // Distinguish a child from a sibling with the same local geometry.
    if (contributes) trace.add(null);
    if (split != null) canvas = embedded!.paint(canvas, split);
    if (embedded != null && embedded.ids.contains(node.id)) {
      // A recorded or masked thumb still needs its mounted scrollable for
      // touch. Only split for the widget if it actually needs to paint.
      if (node.scroll != null && node.paintsIndicatorInScene && !node._pullingRefresh) return canvas;
      for (var ancestor = node.parent; ancestor != null; ancestor = ancestor.parent) {
        if (ancestor._needsClipMask) {
          _shaderPrograms.report('clipShape: an embedded widget uses the native hard clip and may retain edge smoothing');
          break;
        }
      }
      // The widget already applies visibleOpacity. Only a held button can
      // further dim it, even when a layer has reset the drawing opacity.
      var visible = node.visibleOpacity;
      for (SceneNode? ancestor = node; ancestor != null; ancestor = ancestor.parent) {
        if (identical(ancestor, heldButton.value) && ancestor.takesTap) {
          visible *= ancestor.heldOpacity;
          break;
        }
      }
      return embedded.paint(canvas, () => embedded.paintChild(node, visible));
    }
    return canvas;
  }
}

class _EmbeddedChildren {
  _EmbeddedChildren(this.canvasForScene, this.ids, this.paintChild, this.paintBackdrop, this.splitSheet, {this.surface, this.paintGlass});
  final VoidCallback? splitSheet;
  final ui.Canvas Function() canvasForScene;
  final Set<int> ids;
  final void Function(SceneNode, double) paintChild;
  final void Function(SceneNode)? paintBackdrop;
  final void Function(SceneNode, GlassSurface)? paintGlass;
  final PlusDarkerSurface? surface;
  final ancestors = <({void Function(ui.Canvas) resume, void Function(ui.Canvas) finish, bool isolated})>[];

  bool get canSplitEffects => !ancestors.any((ancestor) => ancestor.isolated);
  bool get canComposite => surface != null && canSplitEffects;

  ui.Canvas composite(ui.Canvas previous, void Function(ui.Canvas) draw) => paint(previous, () {
    surface!.composite((source) {
      for (final ancestor in ancestors) {
        ancestor.resume(source);
      }
      draw(source);
      for (final ancestor in ancestors.reversed) {
        ancestor.finish(source);
      }
    });
  });

  ui.Canvas paint(ui.Canvas previous, void Function() draw) {
    // End all ancestor saves before handing the picture back to Flutter.
    for (final ancestor in ancestors.reversed) {
      ancestor.finish(previous);
    }
    draw();
    final canvas = canvasForScene();
    for (final ancestor in ancestors) {
      ancestor.resume(canvas);
    }
    return canvas;
  }
}
