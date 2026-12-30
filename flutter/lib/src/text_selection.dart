// Use the selection controls bundled with the pinned Flutter SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show SelectionArea;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show CharacterBoundary, ParagraphBoundary;
import 'package:flutter/widgets.dart';

import 'scene.dart';
import 'scroll.dart' show PassOn;
import 'text.dart' show TextSelectionLayout;

/// A selection region for each read-only Text. The scene continues to paint
/// the glyphs and highlight so their transforms, clips and effects stay together.
class TextSelectionSurfaces extends StatelessWidget {
  const TextSelectionSurfaces(this.scene, {super.key});
  final Scene scene;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: scene.sheetMotion,
    builder: (context, _) => Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [for (final node in scene.selectableTexts) _place(node)],
    ),
  );

  Widget _place(SceneNode node) {
    final (shift, size) = node.selectionPlacement;
    final transform = node.toScene..translateByDouble(shift.dx, shift.dy, 0, 1);
    return PassOn(
      key: ObjectKey(node),
      accepts: (point) => scene.selectableTextAt(node, point),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            top: 0,
            width: size.width,
            height: size.height,
            child: Transform(
              transform: transform,
              child: DefaultTextEditingShortcuts(
                // SelectionArea owns the handles and toolbar. Retire them with the string
                // their offsets refer to, even if Swift reuses the same scene node.
                child: SelectionArea(
                  key: ValueKey(node.text!.string),
                  child: _SelectableText(node, scene.pixelRatio),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectableText extends LeafRenderObjectWidget {
  const _SelectableText(this.node, this.scale);
  final SceneNode node;
  final double scale;

  Color _color(BuildContext context) =>
      DefaultSelectionStyle.of(context).selectionColor ?? const Color(0x660078FF);

  @override
  _RenderSelectableText createRenderObject(BuildContext context) =>
      _RenderSelectableText(node, scale, _color(context))..registrar = SelectionContainer.maybeOf(context);

  @override
  void updateRenderObject(BuildContext context, _RenderSelectableText renderObject) {
    renderObject
      ..update(scale, _color(context))
      ..registrar = SelectionContainer.maybeOf(context);
  }
}

class _RenderSelectableText extends RenderBox with Selectable, SelectionRegistrant {
  _RenderSelectableText(this._node, this._scale, this._color) : _text = _node.text!.string;

  final SceneNode _node;
  double _scale;
  Color _color;
  final String _text;
  TextSelection? _selection;
  TextRange? _dragAnchor;
  LayerLink? _start, _end;
  bool _disposed = false;
  final _geometry = ValueNotifier(const SelectionGeometry(status: SelectionStatus.none, hasContent: true));

  void update(double scale, Color color) {
    _scale = scale;
    _color = color;
    markNeedsLayout();
  }

  @override
  SelectionGeometry get value => _geometry.value;

  @override
  void addListener(VoidCallback listener) => _geometry.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _geometry.removeListener(listener);

  @override
  int get contentLength => _text.length;

  @override
  List<Rect> get boundingBoxes => hasSize ? [Offset.zero & size] : const [];

  TextSelectionLayout? get _layout => _node.painting?.selectionLayout(_scale);

  @override
  void performLayout() {
    size = constraints.biggest;
    if (_selection != null) _publish(_layout);
  }

  @override
  bool hitTestSelf(Offset position) => true;

  @override
  SelectedContent? getSelectedContent() {
    final selection = _selection;
    if (selection == null || selection.isCollapsed || _node.text?.string != _text) return null;
    final symbols = _node.text!.symbols;
    if (symbols.isEmpty) return SelectedContent(plainText: selection.textInside(_text));
    final copy = StringBuffer();
    var start = selection.start;
    for (final (offset, _) in symbols) {
      if (offset < start || offset >= selection.end) continue;
      copy.write(_text.substring(start, offset));
      start = offset + 1;
    }
    copy.write(_text.substring(start, selection.end));
    return SelectedContent(plainText: copy.toString());
  }

  @override
  SelectedContentRange? getSelection() => _selection == null ? null :
      SelectedContentRange(startOffset: _selection!.baseOffset, endOffset: _selection!.extentOffset);

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) {
    final layout = _layout;
    if (event is ClearSelectionEvent || layout == null || !layout.hasContent || _node.text?.string != _text) {
      _selection = null;
      _dragAnchor = null;
      _publish(layout);
      return SelectionResult.none;
    }
    switch (event) {
      case SelectAllSelectionEvent():
        _selectRange(TextRange(start: 0, end: contentLength));
      case SelectWordSelectionEvent():
        _selectRange(layout.wordAt(layout.positionAt(globalToLocal(event.globalPosition))));
      case SelectParagraphSelectionEvent():
        final offset = layout.positionAt(globalToLocal(event.globalPosition));
        _selectRange(ParagraphBoundary(_text).getTextBoundaryAt(offset));
      case SelectionEdgeUpdateEvent():
        _drag(layout, event);
      case GranularlyExtendSelectionEvent():
        _extendBy(layout, event);
      case DirectionallyExtendSelectionEvent():
        _extendToLine(layout, event);
    }
    _publish(layout);
    return event is SelectionEdgeUpdateEvent || event is GranularlyExtendSelectionEvent || event is DirectionallyExtendSelectionEvent
        ? SelectionResult.end : SelectionResult.none;
  }

  TextRange _boundary(TextSelectionLayout layout, TextGranularity granularity, int offset) => switch (granularity) {
    TextGranularity.character => CharacterBoundary(_text).getTextBoundaryAt(offset),
    TextGranularity.word => layout.wordAt(offset),
    TextGranularity.paragraph => ParagraphBoundary(_text).getTextBoundaryAt(offset),
    TextGranularity.line => layout.lineAt(offset),
    TextGranularity.document => TextRange(start: 0, end: contentLength),
  };

  void _selectRange(TextRange range) {
    if (!range.isValid) return;
    _dragAnchor = range;
    _selection = TextSelection(baseOffset: range.start, extentOffset: range.end);
  }

  int _edge(bool end, int fallback) => (end ? _selection?.extentOffset : _selection?.baseOffset) ?? fallback;

  void _move(int offset, {required bool end}) {
    final other = _edge(!end, offset);
    _selection = TextSelection(baseOffset: end ? other : offset, extentOffset: end ? offset : other);
  }

  void _drag(TextSelectionLayout layout, SelectionEdgeUpdateEvent event) {
    final offset = layout.positionAt(globalToLocal(event.globalPosition));
    final end = event.type == SelectionEventType.endEdgeUpdate;
    final anchor = _dragAnchor;
    if (event.granularity == TextGranularity.character) {
      _dragAnchor = null;
      _move(offset, end: end);
    } else {
      final range = _boundary(layout, event.granularity, offset);
      final forward = offset >= (anchor?.start ?? _edge(!end, offset));
      final next = !range.isValid ? offset : (forward ? range.end : range.start);
      if (end && anchor != null) {
        _selection = TextSelection(baseOffset: forward ? anchor.start : anchor.end, extentOffset: next);
      } else {
        _move(next, end: end);
      }
    }
  }

  void _extendBy(TextSelectionLayout layout, GranularlyExtendSelectionEvent event) {
    _dragAnchor = null;
    final offset = _edge(event.isEnd, event.forward ? 0 : contentLength);
    final inside = event.forward ? offset : offset - 1;
    if (inside < 0 || inside >= contentLength) return;
    final range = _boundary(layout, event.granularity, inside);
    if (range.isValid) _move(event.forward ? range.end : range.start, end: event.isEnd);
  }

  void _extendToLine(TextSelectionLayout layout, DirectionallyExtendSelectionEvent event) {
    _dragAnchor = null;
    final offset = _edge(event.isEnd, 0);
    final point = layout.pointAt(offset, trailing: false);
    final x = globalToLocal(Offset(event.dx, localToGlobal(point.offset).dy)).dx;
    final next = switch (event.direction) {
      SelectionExtendDirection.previousLine => layout.adjacentLine(offset, x, forward: false),
      SelectionExtendDirection.nextLine => layout.adjacentLine(offset, x, forward: true),
      SelectionExtendDirection.forward || SelectionExtendDirection.backward =>
        layout.positionAt(Offset(x, point.offset.dy - point.height / 2)),
    };
    _move(next, end: event.isEnd);
  }

  void _publish(TextSelectionLayout? layout) {
    final selection = _selection;
    _node.setTextSelection(selection, _color);
    if (selection == null || layout == null || !layout.hasContent) {
      _geometry.value = const SelectionGeometry(status: SelectionStatus.none, hasContent: true);
    } else {
      final reversed = selection.baseOffset > selection.extentOffset;
      SelectionPoint point(int offset, bool trailing) {
        final glyph = layout.pointAt(offset, trailing: trailing);
        return SelectionPoint(
          localPosition: glyph.offset,
          lineHeight: glyph.height,
          handleType: selection.isCollapsed ? TextSelectionHandleType.collapsed :
            (trailing == glyph.rtl ? TextSelectionHandleType.left : TextSelectionHandleType.right),
        );
      }
      _geometry.value = SelectionGeometry(
        status: selection.isCollapsed ? SelectionStatus.collapsed : SelectionStatus.uncollapsed,
        hasContent: true,
        selectionRects: layout.boxes(selection),
        startSelectionPoint: point(selection.baseOffset, reversed),
        endSelectionPoint: point(selection.extentOffset, !reversed),
      );
    }
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _start != null || _end != null;

  @override
  void pushHandleLayers(LayerLink? startHandle, LayerLink? endHandle) {
    if (_disposed || (_start == startHandle && _end == endHandle)) return;
    _start = startHandle;
    _end = endHandle;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_start case final link? when value.startSelectionPoint != null) {
      context.addLayer(LeaderLayer(link: link, offset: offset + value.startSelectionPoint!.localPosition));
    }
    if (_end case final link? when value.endSelectionPoint != null) {
      context.addLayer(LeaderLayer(link: link, offset: offset + value.endSelectionPoint!.localPosition));
    }
  }

  @override
  void dispose() {
    // The container can release its last handle owners during its own disposal.
    _disposed = true;
    registrar = null;
    _node.setTextSelection(null, _color);
    super.dispose();
    _geometry.dispose();
  }
}
