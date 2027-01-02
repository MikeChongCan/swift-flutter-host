import 'dart:async';
import 'dart:ffi' show nullptr;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kDebugMode, listEquals;
import 'package:flutter/gestures.dart';
// Use the controls bundled with the pinned Flutter SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show AdaptiveTextSelectionToolbar, MaterialLocalizations, materialTextSelectionHandleControls;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/rendering.dart' show BackdropFilterLayer, BoxHitTestResult, BoxParentData, ContainerLayer, Layer, LayerHandle, OffsetLayer, PictureLayer, PipelineOwner, RenderProxyBox, RenderShiftedBox, RenderStack;
import 'package:flutter/services.dart' show LogicalKeyboardKey, SystemUiOverlayStyle, TextCapitalization, TextInputAction;
import 'package:flutter/widgets.dart';

import 'capture.dart';
import 'editor.dart';
import 'glass.dart';
import 'host.dart';
import 'hover.dart';
import 'live_resources.dart';
import 'platform.dart';
import 'row_gestures.dart';
import 'sheet_gestures.dart';
import 'scene.dart';
import 'scroll.dart';
import 'semantics.dart';
import 'system_gestures.dart';
import 'text.dart' show clearMeasurementCache, paintedBaseline;
import 'text_selection.dart';

/// Shows the host's scene, including its scroll views and text fields.
class SwiftView extends StatefulWidget {
  const SwiftView(this.host, {this.background = const Color(0xFFFFFFFF), super.key});
  final SwiftHost host;

  /// What is behind the scene. The default window follows the colour scheme. Null: what is behind this widget.
  final Color? background;

  @override
  State<SwiftView> createState() => _SwiftViewState();
}

class _SwiftViewState extends State<SwiftView> with WidgetsBindingObserver {
  ValueNotifier<SceneNode?>? _focusedButton;

  void _buttonFocusChanged(SceneNode node, bool focused) {
    // A previous button can lose focus after its successor has gained it.
    if (focused || _focusedButton?.value == node) _focusedButton?.value = focused ? node : null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  void _fontsChanged() {
    clearMeasurementCache();
    final host = widget.host;
    host.scene.fontsChanged();
    // Session.Event.fontsChanged. Use the host queue even if the binding
    // reports a new font while applying a batch.
    host.perform((session) => host.native.event(session, 0, -77, 0, 0, 0, nullptr, 0));
    setState(() {});
  }

  @override
  void didChangeMetrics() => clearMeasurementCache();

  @override
  void didChangeTextScaleFactor() => clearMeasurementCache();

  @override
  void didChangeLocales(List<Locale>? locales) {
    clearMeasurementCache();
    // The window's fallback Directionality and Localizations wrap the scene listener.
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.host.setStandaloneView(ModalRoute.of(context) == null, owner: this);
  }

  @override
  void didUpdateWidget(SwiftView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.host != oldWidget.host) {
      oldWidget.host.setStandaloneView(false, owner: this);
      widget.host.setStandaloneView(ModalRoute.of(context) == null, owner: this);
    }
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    WidgetsBinding.instance.removeObserver(this);
    widget.host.setStandaloneView(false, owner: this);
    _focusedButton?.dispose();
    _focusedButton = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = MediaQuery.maybeOf(context);
    if (query != null) return _buildScene(context, query);
    // RawView leaves the MediaQuery to us. The editor also needs it as an ancestor.
    return MediaQuery.fromView(
      view: View.of(context),
      child: Builder(builder: (context) => _buildScene(context, MediaQuery.of(context))),
    );
  }

  /// Navigation keeps previous levels mounted, excluding their subtrees from
  /// both interaction and accessibility. Either modifier alone is also used
  /// by live editors, including during their entrance transition.
  static bool _inInactivePage(SceneNode field) {
    var hidden = false, untouchable = false;
    for (SceneNode? node = field; node != null; node = node.parent) {
      if (node.accessibility?.isHidden == true) hidden = true;
      if (node.kind == NodeKind.untouchable) untouchable = true;
      if (hidden && untouchable) return true;
    }
    return false;
  }

  Widget _buildScene(BuildContext context, MediaQueryData query) {
    final host = widget.host;
    final windows = isWindowsHost && ModalRoute.of(context) == null;
    final direction = Directionality.maybeOf(context) ?? host.platformDirection;
    bool dark() => host.scene.dark ?? query.platformBrightness == Brightness.dark;
    Color? background() => dark() && widget.background == const Color(0xFFFFFFFF) ? const Color(0xFF000000) : widget.background;
    Widget semantics(Widget child) {
      if (!windows) return SceneSemantics(host, child: child);
      return ValueListenableBuilder<SceneNode?>(
        valueListenable: _focusedButton ??= ValueNotifier<SceneNode?>(null),
        child: child,
        builder: (_, button, child) => SceneSemantics(host, keyboard: true, focusedButton: button, child: child!),
      );
    }

    final scene = ListenableBuilder(
      // Another host counts its nodes from 1 again: nothing of the old one may be used for them.
      key: ObjectKey(host),
      listenable: host,
      builder: (context, _) => ColoredBox(
        color: background() ?? const Color(0x00000000),
        child: PopScope<Object?>(
          canPop: !host.canGoBack,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) host.handleBack();
          },
          child: semantics(
            _SceneCanvas(
              host,
              background(),
              children: [
                _SceneButtons(host, child: const SizedBox.expand()),
                if (host.scene.selectableTexts.isNotEmpty) TextSelectionSurfaces(host.scene),
                for (final node in host.scene.scrolls)
                  _Placed(host.scene, node, key: ValueKey(node.id), accepts: (position) => host.scene.scrollsAt(position).contains(node), child: SceneScroll(host, node)),
                if (host.scene.hasGestures) Positioned.fill(child: RowGestures(host)),
                if (host.scene.hasSheets) Positioned.fill(child: SheetGestures(host)),
                for (final node in host.scene.focusable)
                  Positioned.fill(key: ValueKey(node.id), child: _Focusable(host, node, node.wantsFocus!)),
                for (final node in host.scene.nodes.values)
                  if (node.kind == NodeKind.texture && node.textureId >= 0 && !node.inMaskSource)
                    _Placed(host.scene, node, key: ValueKey(node.id), accepts: (_) => false,
                      child: CaptureTexture(node.textureId, fill: node.textureFill)),
                for (final node in host.scene.fields)
                  _Placed(
                    host.scene, node,
                    key: ValueKey(node.id),
                    accepts: (position) => host.scene.fieldAt(node, position),
                    child: IgnorePointer(
                      ignoring: !node.isTouchable,
                      child: ExcludeFocus(
                        excluding: _inInactivePage(node) || host.scene.isCoveredByModal(node) || (windows && !node.field!.isEnabled),
                        child: FieldSemantics(host, node, child: SwiftTextField(host, node, node.field!)),
                      ),
                    ),
                  ),
                if (windows) IgnorePointer(
                  child: Stack(children: [
                    for (final stop in host.scene.keyboardButtons)
                      Positioned.fromRect(key: ObjectKey(stop.node), rect: stop.rect, child: _KeyboardButton(host, stop, _buttonFocusChanged)),
                  ]),
                ),
                // A release build only has the log.
                if (kDebugMode && host.scene.reports.isNotEmpty) Align(alignment: Alignment.bottomRight, child: UnsupportedBanner(host.scene.reports)),
              ],
            ),
          ),
        ),
      ),
    );
    Widget content = Directionality(
      textDirection: direction,
      child: SceneHover(host, key: ObjectKey(host), child: scene),
    );
    if (windows) {
      // A bare runApp lacks WidgetsApp's traversal shortcuts and actions.
      // Swift's early key handler and the editor's own shortcuts go first.
      content = Shortcuts(
        shortcuts: WidgetsApp.defaultShortcuts,
        child: Actions(
          actions: {
            ...WidgetsApp.defaultActions,
            DismissIntent: CallbackAction<DismissIntent>(onInvoke: (_) => host.handleBack()),
          },
          child: FocusTraversalGroup(child: FocusScope(autofocus: true, includeSemantics: false, child: content)),
        ),
      );
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      content = ListenableBuilder(
        listenable: host,
        child: content,
        builder: (context, child) {
          final base = background() ?? (dark() ? const Color(0xFF000000) : const Color(0xFFFFFFFF));
          Brightness icons(Offset position) {
            final bar = host.scene.barColorAt(position);
            final visible = bar == null ? base : Color.alphaBlend(bar, base);
            return visible.computeLuminance() < 0.179 ? Brightness.light : Brightness.dark;
          }
          // Only SwiftScreenActivity puts the Swift surface behind the navigation
          // bar. In other windows that area can belong to the app's native theme.
          final size = query.size;
          final padding = query.viewPadding;
          Offset? navigation;
          if (host.scene.screenReply != null) {
            if (padding.bottom > 0) {
              navigation = Offset(size.width / 2, size.height - padding.bottom / 2);
            } else if (padding.right > padding.left) {
              navigation = Offset(size.width - padding.right / 2, size.height / 2);
            } else if (padding.left > padding.right) {
              navigation = Offset(padding.left / 2, size.height / 2);
            }
          }
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              statusBarColor: const Color(0x00000000),
              statusBarIconBrightness: icons(Offset(size.width / 2, padding.top / 2)),
              systemNavigationBarColor: navigation == null ? null : const Color(0x00000000),
              systemNavigationBarIconBrightness: navigation == null ? null : icons(navigation),
            ),
            child: child!,
          );
        },
      );
    }
    // In a bare runApp there is no WidgetsApp to provide editing shortcuts,
    // localized clipboard commands or a place for the selection handles.
    if (Overlay.maybeOf(context) == null) content = Overlay.wrap(child: content);
    if (Localizations.of<MaterialLocalizations>(context, MaterialLocalizations) == null) {
      final requested = Localizations.maybeLocaleOf(context) ?? View.of(context).platformDispatcher.locale;
      // ignore: deprecated_member_use
      final locale = GlobalMaterialLocalizations.delegate.isSupported(requested) ? requested : const Locale('en');
      // ignore: deprecated_member_use
      content = Localizations(locale: locale, delegates: GlobalMaterialLocalizations.delegates, child: content);
    }
    return _ViewBounds(host, query, direction, View.of(context), ModalRoute.isCurrentOf(context) != false, child: content);
  }
}

/// The final global position is known at paint, including a parent's alignment or offset.
class _ViewBounds extends SingleChildRenderObjectWidget {
  const _ViewBounds(this.host, this.query, this.direction, this.view, this.isCurrentRoute, {required super.child});
  final SwiftHost host;
  final MediaQueryData query;
  final TextDirection direction;
  final ui.FlutterView view;
  final bool isCurrentRoute;

  @override
  _RenderViewBounds createRenderObject(BuildContext context) => _RenderViewBounds(host, query, direction, view, isCurrentRoute);

  @override
  void updateRenderObject(BuildContext context, _RenderViewBounds renderObject) {
    renderObject
      ..host = host
      ..query = query
      ..direction = direction
      ..view = view
      ..isCurrentRoute = isCurrentRoute
      ..markNeedsPaint();
  }
}

class _RenderViewBounds extends RenderProxyBox {
  _RenderViewBounds(this._host, this.query, this.direction, this.view, this.isCurrentRoute);
  SwiftHost _host;
  MediaQueryData query;
  TextDirection direction;
  ui.FlutterView view;
  bool isCurrentRoute;

  set host(SwiftHost value) {
    if (_host == value) return;
    if (attached) _host.systemGestures.untrack(this);
    _host = value;
    if (attached) _host.systemGestures.track(this, _gestureGeometry);
  }

  GestureGeometry? _gestureGeometry(void Function(String) report) => isCurrentRoute ? readGestureGeometry(this, view, report) : null;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _host.systemGestures.track(this, _gestureGeometry);
  }

  @override
  void detach() {
    _host.systemGestures.untrack(this);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _host.updateView(query, localToGlobal(Offset.zero) & size, direction);
    super.paint(context, offset);
  }
}

/// Flutter lays out and hit-tests the children as a stack. Swift's tree decides
/// when to paint each embedded widget, independently of the gesture order.
class _SceneCanvas extends MultiChildRenderObjectWidget {
  const _SceneCanvas(this.host, this.background, {required super.children});
  final SwiftHost host;

  final Color? background;

  @override
  _RenderSceneCanvas createRenderObject(BuildContext context) => _RenderSceneCanvas(host.scene, background);

  @override
  void updateRenderObject(BuildContext context, _RenderSceneCanvas renderObject) => renderObject.updateScene(background);
}

class _RenderSceneCanvas extends RenderStack {
  _RenderSceneCanvas(this.scene, this.background) : _hasGlass = scene.hasGlassSheets, _hasGlassViews = scene.hasGlassSurfaces,
    _slide = scene.movingSheet, super(alignment: Alignment.topLeft, fit: StackFit.expand);
  final Scene scene;
  bool _hasGlass;
  bool _hasGlassViews;
  late final _repaint = Listenable.merge([
    scene.loadedImages, scene.heldButton, scene.localDrag, scene.indicatorChanges, scene.textSelectionChanges,
  ]);

  // Measured across a black to white edge behind an iOS partial sheet.
  static final _sheetBlur = ui.ImageFilter.blur(sigmaX: 15, sigmaY: 15);

  Color? background;
  final _glass = <SceneNode, _GlassImage>{};

  // A slide moves retained layers every vsync. Keep that paint local to
  // the canvas, including the first step when scrollbars settle. updateScene
  // marks compositing bits dirty when the sheet enters or leaves this mode.
  @override
  bool get isRepaintBoundary => _slide != null;

  @override
  bool get alwaysNeedsCompositing => _hasGlass || _hasGlassViews || _slide != null;

  SceneNode? _slide;
  final _slices = <LayerHandle<OffsetLayer>>[];
  ui.Image? _backdrop;
  bool _recorded = false;

  void _clearSlices() {
    for (final handle in _slices) {
      handle.layer = null;
    }
    _slices.clear();
    _backdrop = null;
    _recorded = false;
  }

  @override
  void markNeedsPaint() {
    _recorded = false;
    super.markNeedsPaint();
  }

  void _move() {
    _positionChildren();
    markNeedsSemanticsUpdate();
    // Bypass invalidation only for the translation of the same card.
    super.markNeedsPaint();
  }

  @override
  void performLayout() {
    super.performLayout();
    _positionChildren();
    _recorded = false;
  }

  void _positionChildren() {
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (child is _RenderPlaced) {
        (child.parentData! as BoxParentData).offset = _sheetShift(scene.nodes[child.id], _slide);
      }
    }
  }

  void updateScene(Color? color) {
    background = color;
    final hasGlass = scene.hasGlassSheets;
    final hasGlassViews = scene.hasGlassSurfaces;
    final slide = scene.movingSheet;
    if (hasGlass != _hasGlass || hasGlassViews != _hasGlassViews || slide != _slide) {
      _slide = slide;
      markNeedsLayout();
      _hasGlass = hasGlass;
      _hasGlassViews = hasGlassViews;
      markNeedsCompositingBitsUpdate();
    }
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _repaint.addListener(markNeedsPaint);
    scene.sheetMotion.addListener(_move);
    scene.renderResourceReaders.add(_readResources);
  }

  @override
  void detach() {
    scene.renderResourceReaders.remove(_readResources);
    scene.sheetMotion.removeListener(_move);
    _clearSlices();
    _discardUnused({});
    _repaint.removeListener(markNeedsPaint);
    super.detach();
  }

  void _readResources(LiveResources live) {
    for (final glass in _glass.values) {
      if (glass._image case final image?) live.images.add(image);
    }
    void visit(Layer layer) {
      if (layer is PictureLayer) {
        if (layer.picture case final picture?) live.pictures.add(picture);
      } else if (layer is ContainerLayer) {
        for (var child = layer.firstChild; child != null; child = child.nextSibling) {
          visit(child);
        }
      }
    }
    for (final slice in _slices) {
      if (slice.layer case final layer?) visit(layer);
    }
  }

  @override
  void paintStack(PaintingContext context, Offset offset) {
    final slide = _slide;
    if (!_recorded) {
      _clearSlices();
      final stats = scene.profile;
      stats?.recording.start();
      try {
        _record(context, offset, slide);
      } finally {
        stats?.recording.stop();
      }
    }
    for (var i = 0; i < _slices.length; i++) {
      final layer = _slices[i].layer!;
      if (i == 1 && slide != null) {
        if (slide.sheetGlassRadius != null) _paintMovingGlass(context, offset, slide);
        layer.offset = offset + Offset(0, slide.offsetY);
      } else {
        layer.offset = offset;
      }
      context.addLayer(layer);
    }
    // The gesture surfaces and debug banner stay outside the scene.
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (child is! _RenderPlaced) context.paintChild(child, offset);
    }
  }

  void _record(PaintingContext context, Offset offset, SceneNode? slide) {
    void nextSlice() {
      final layer = OffsetLayer();
      _slices.add(LayerHandle(layer));
      context = _SliceContext(layer, Offset.zero & size);
      offset = Offset.zero;
    }
    if (slide != null) nextSlice();
    final embedded = <int, RenderBox>{};
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (child is _RenderPlaced) embedded[child.id] = child;
    }

    // A transparent host also needs pixels from its Flutter parent.
    final used = <SceneNode>{};
    var remaining = _hasGlass ? scene.glassSheetCount : 0;
    final opaque = background?.a == 1;
    final controls = opaque && _hasGlassViews && scene.needsControlBlur && MatrixUtils.getAsTranslation(getTransformTo(null)) != null;
    final page = opaque && (_hasGlass || controls) ? _GlassPage(size, background!, scene.pixelRatio) : null;
    scene.profile?.controlBlurs = 0;
    Canvas canvas() {
      if (page != null && page.recording) return page.begin();
      return context.canvas..save()..translate(offset.dx, offset.dy);
    }
    void finish() {
      if (page != null && page.recording) {
        page.end(context.canvas, offset);
      } else {
        context.canvas.restore();
      }
    }
    scene.paintWithChildren(
      canvas,
      embedded.keys.toSet(),
      (node, opacity) {
        finish();
        if (node.needsLiveBackdrop) page?.useLiveBackdrop();
        final child = embedded[node.id]!;
        // The widget already has the ancestor opacities. A held button can
        // dim it further without rebuilding the widget tree.
        if (opacity < node.visibleOpacity) {
          context.pushOpacity(
            offset,
            (255 * opacity / node.visibleOpacity).round(),
            (context, offset) => context.paintChild(child, offset),
          );
        } else {
          context.paintChild(child, offset);
        }
      },
      viewport: size,
      background: background,
      splitSheet: slide == null ? null : () {
        finish();
        // The stationary page ends exactly at the moving card. Capture
        // before splitting so the ancestor clips need only be restored once.
        if (slide.sheetGlassRadius != null && !slide.frame.isEmpty && page != null && page.recording) {
          used.add(slide);
          _backdrop = (_glass[slide] ??= _GlassImage()).resolve(page);
          page.useLiveBackdrop();
        }
        (context as _SliceContext).end();
        nextSlice();
      },
      // Only sheets retain images between frames and need the input trace.
      backdropInputs: page == null || !_hasGlass ? null : () => page.recording ? page.inputs : null,
      recordControls: controls,
      paintGlass: !_hasGlassViews ? null : (node, surface) {
        finish();
        final shift = _sheetShift(node, slide);
        if (controls && shift == Offset.zero && !surface.bounds.overlaps(Offset.zero & size)) return;
        final shared = scene.sharesControlBackdrop;
        if (controls && page != null && shift == Offset.zero &&
            (shared || MatrixUtils.getAsTranslation(node.toScene) != null) &&
            page.drawControl(context.canvas, offset, surface, shared)) {
          scene.profile?.controlBlurs++;
          return;
        }
        // No later control or sheet can reconstruct a live Flutter layer.
        page?.useLiveBackdrop();
        _viewGlass(context, offset, surface, shift);
      },
      paintBackdrop: !_hasGlass ? null : (node) {
        finish();
        remaining--;
        final clip = _glassClip(node);
        if (clip == null) return;
        if (page != null && page.recording) {
          used.add(node);
          final glass = _glass[node] ??= _GlassImage();
          final image = glass.resolve(page);
          // Include the lower sheet's glass and shadow in the next sheet's input.
          if (remaining == 0 && !controls) page.useLiveBackdrop();
          page.inputs.add(clip);
          _drawGlass(canvas(), clip, image, Offset.zero);
          finish();
        } else {
          _liveGlass(context, offset, clip);
        }
      },
    );
    finish();
    page?.dispose();
    _discardUnused(used);
    final drag = scene.localDrag.value;
    if (drag != null) {
      final (point, target, source) = drag;
      if (target != null) {
        final box = MatrixUtils.transformRect(target.toScene, Offset.zero & target.frame.size);
        if (box.isFinite) context.canvas.drawRect(box.shift(offset), ui.Paint()..color = const Color(0x330078FF));
      }
      if (source != null) scene.paintDrag(context.canvas, offset + point, source);
    }

    if (slide != null) {
      (context as _SliceContext).end();
      _recorded = true;
    }
  }

  ui.RRect? _glassClip(SceneNode node) {
    final bounds = MatrixUtils.transformRect(node.toScene, Offset.zero & node.frame.size);
    if (!node.hasFiniteBounds(bounds) || bounds.isEmpty || !bounds.overlaps(Offset.zero & size)) return null;
    final top = ui.Radius.circular(node.sheetGlassRadius!);
    final bottom = ui.Radius.circular(node.sheetGlassBottomRadius ?? node.sheetGlassRadius!);
    return ui.RRect.fromRectAndCorners(bounds, topLeft: top, topRight: top, bottomLeft: bottom, bottomRight: bottom);
  }

  void _paintMovingGlass(PaintingContext context, Offset offset, SceneNode node) {
    final clip = _glassClip(node);
    if (clip == null) return;
    if (_backdrop case final image?) {
      _drawGlass(context.canvas, clip.shift(offset), image, offset);
    } else {
      _liveGlass(context, offset, clip);
    }
  }

  void _drawGlass(Canvas canvas, ui.RRect clip, ui.Image image, Offset offset) {
    _shadow(canvas, clip, offset);
    canvas
      ..save()
      ..clipRRect(clip)
      ..drawImageRect(image, Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
          offset & size, ui.Paint()..filterQuality = ui.FilterQuality.low)
      ..restore();
  }

  void _liveGlass(PaintingContext context, Offset offset, ui.RRect clip) {
    scene.profile?.liveBlurs++;
    _shadow(context.canvas, clip.shift(offset), offset);
    context.pushClipRRect(true, offset, clip.outerRect, clip, (context, offset) {
      context.pushLayer(BackdropFilterLayer(filter: _sheetBlur), (_, _) {}, offset);
    });
  }

  void _viewGlass(PaintingContext context, Offset offset, GlassSurface surface, Offset slide) {
    final path = surface.path.shift(-slide);
    if (surface.sigma > .05) {
      scene.profile?.liveBlurs++;
      final filter = ui.ImageFilter.blur(sigmaX: surface.sigma, sigmaY: surface.sigma, tileMode: ui.TileMode.clamp);
      context.pushClipPath(true, offset, path.getBounds(), path, (context, offset) {
        context.pushLayer(BackdropFilterLayer(filter: filter), (_, _) {}, offset);
      });
    }
    surface.paint(context.canvas, path.shift(offset));
  }

  void _discardUnused(Set<SceneNode> used) {
    _glass.removeWhere((node, glass) {
      if (used.contains(node)) return false;
      glass.dispose();
      return true;
    });
    scene.profile?.glassBytes = _glass.values.fold<int>(0, (sum, glass) {
      final image = glass._image;
      return image == null ? sum : sum + image.width * image.height * 4;
    });
  }

  void _shadow(Canvas canvas, ui.RRect card, Offset offset) {
    // Keep the shadow outside the translucent fill.
    canvas
      ..save()
      ..clipPath(ui.Path()
        ..fillType = ui.PathFillType.evenOdd
        ..addRect(offset & size)
        ..addRRect(card))
      ..drawRRect(
        card.shift(const Offset(0, 5)),
        ui.Paint()
          ..color = const Color(0x1F000000)
          ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 15),
      )
      ..restore();
  }
}

// Split before and after the card, retaining embedded widget layers in
// paint order. The glass samples the stationary page between the first two.
class _SliceContext extends PaintingContext {
  _SliceContext(super.containerLayer, super.estimatedBounds);
  void end() => stopRecordingIfNeeded();
}

Offset _sheetShift(SceneNode? node, SceneNode? sheet) {
  if (sheet == null) return Offset.zero;
  for (; node != null; node = node.parent) {
    if (node == sheet) return Offset(0, sheet.offsetY);
  }
  return Offset.zero;
}

enum _BackdropSource { recording, shared, live }

/// Pictures last for one frame. A growing prefix includes all earlier
/// drawing in paint order. A verified independent set stops recording at
/// its first control. A live widget or filter ends replay for this frame.
class _GlassPage {
  _GlassPage(this.size, this.color, this.ratio) : inputs = [size, color, ratio];
  final Size size;
  final Color color;
  final double ratio;
  final List<Object?> inputs;
  final pictures = <({ui.Picture picture, Rect? bounds, int blurs})>[];
  var _source = _BackdropSource.recording;
  static const _maxNestedBlurs = 32;
  int _replays = 0;

  bool get recording => _source == _BackdropSource.recording;
  void useLiveBackdrop() => _source = _BackdropSource.live;

  late ui.PictureRecorder _recorder;

  Canvas begin() {
    _recorder = ui.PictureRecorder();
    return Canvas(_recorder, Offset.zero & size);
  }

  void end(Canvas screen, Offset offset, {Rect? bounds, int blurs = 0}) {
    final picture = _recorder.endRecording();
    pictures.add((picture: picture, bounds: bounds, blurs: blurs));
    screen..save()..translate(offset.dx, offset.dy)..drawPicture(picture)..restore();
  }

  bool drawControl(Canvas screen, Offset offset, GlassSurface surface, bool shared) {
    if (_source == _BackdropSource.live) return false;
    final area = surface.sampleBounds.intersect(Offset.zero & size);

    // For overlapping controls a later blur must replay earlier blurs
    // recursively. Bound that work even for a stack of coincident controls.
    // Plain pictures and independent controls do not spend this budget.
    var nested = 0;
    if (shared) {
      _source = _BackdropSource.shared;
    } else {
      for (final part in pictures) {
        if (part.bounds?.overlaps(area) == true) nested += part.blurs;
      }
      _replays += nested;
      if (_replays > _maxNestedBlurs) return false;
    }

    final canvas = shared ? (screen..save()..translate(offset.dx, offset.dy)) : begin();
    final filter = ui.ImageFilter.blur(sigmaX: surface.sigma, sigmaY: surface.sigma, tileMode: ui.TileMode.clamp);
    canvas
      ..save()
      ..clipPath(surface.path)
      ..saveLayer(area.inflate(1), ui.Paint()..imageFilter = filter)
      // Impeller resets the cull rectangle on entry to a filtered layer.
      // Limit the input there, in addition to clipping the output above.
      ..clipRect(area, doAntiAlias: false)
      ..drawRect(area, ui.Paint()..color = color);
    for (final part in pictures) {
      if (part.bounds?.overlaps(area) != false) canvas.drawPicture(part.picture);
    }
    canvas..restore()..restore();
    surface.paint(canvas, surface.path);
    if (shared) {
      screen.restore();
    } else {
      // Keep the clipped glass separate from its label and shadow. Those
      // can extend beyond the outline and must always remain in order.
      end(screen, offset, bounds: surface.bounds.inflate(1 / ratio), blurs: 1 + nested);
      inputs.add(surface);
    }
    return true;
  }

  void dispose() {
    for (final part in pictures) {
      part.picture.dispose();
    }
  }
}

class _GlassImage {
  List<Object?>? _inputs;
  ui.Image? _image;

  ui.Image resolve(_GlassPage page) {
    if (listEquals(_inputs, page.inputs)) return _image!;
    // About one eighth of the device resolution. Preserve at least one
    // sample per two points even at low device pixel ratios.
    final scale = math.max(0.5, page.ratio / 8);
    final width = (page.size.width * scale).ceil(), height = (page.size.height * scale).ceil();
    final sx = width / page.size.width, sy = height / page.size.height;
    final recorder = ui.PictureRecorder();
    final bounds = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    final pageBounds = Offset.zero & page.size;
    // Keep one transform from saveLayer through restore. Applying the scale
    // inside the layer makes Impeller scale an already reduced blur twice.
    final canvas = Canvas(recorder, bounds)
      ..scale(sx, sy)
      ..clipRect(pageBounds, doAntiAlias: false)
      ..saveLayer(pageBounds, ui.Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 15, sigmaY: 15, tileMode: ui.TileMode.clamp))
      ..drawRect(pageBounds, ui.Paint()..color = page.color);
    for (final part in page.pictures) {
      canvas.drawPicture(part.picture);
    }
    canvas.restore();
    final picture = recorder.endRecording();
    try {
      final next = picture.toImageSync(width, height);
      _image?.dispose();
      _inputs = List.of(page.inputs);
      return _image = next;
    } finally {
      picture.dispose();
    }
  }

  void dispose() => _image?.dispose();
}

/// The same widgets stay mounted as their node moves, clips or fades.
class _Placed extends SingleChildRenderObjectWidget {
  factory _Placed(Scene scene, SceneNode node, {Key? key, required bool Function(Offset) accepts, required Widget child}) {
    final sheet = scene.movingSheet;
    final shift = _sheetShift(node, sheet);
    final areas = node.widgetClips;
    // Both clip slots stay present so an editor keeps its state when a
    // clip appears or disappears. Neither depends on the widget context.
    Widget clipped(Path? path, Clip mode, Widget child) {
      final clipper = path == null ? null : _Area(shift == Offset.zero ? path : path.shift(-shift));
      return ClipPath(clipper: clipper, clipBehavior: path == null ? Clip.none : mode, child: child);
    }
    final box = CustomSingleChildLayout(
      delegate: _NodeSize(node.frame.size),
      child: Transform(
        transform: shift == Offset.zero ? node.toScene : (Matrix4.translationValues(0, -shift.dy, 0)..multiply(node.toScene)),
        child: Opacity(opacity: node.visibleOpacity, child: child),
      ),
    );
    return _Placed._(
      node.id,
      (point) => accepts(point + _sheetShift(node, sheet)),
      key: key,
      child: clipped(areas.$1, Clip.antiAlias, clipped(areas.$2, Clip.hardEdge, box)),
    );
  }

  const _Placed._(this.id, this.accepts, {super.key, required super.child});
  final int id;
  final bool Function(Offset) accepts;

  @override
  _RenderPlaced createRenderObject(BuildContext context) => _RenderPlaced(id, accepts);

  @override
  void updateRenderObject(BuildContext context, _RenderPlaced renderObject) => renderObject.accepts = accepts;
}

/// The viewport stays full size. The transform places one fixed-size child.
class _NodeSize extends SingleChildLayoutDelegate {
  const _NodeSize(this.size);
  final Size size;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints.tight(size);

  @override
  bool shouldRelayout(_NodeSize oldDelegate) => oldDelegate.size != size;
}

class _RenderPlaced extends RenderProxyBox {
  _RenderPlaced(this.id, this.accepts);
  final int id;
  bool Function(Offset) accepts;

  // As in PassOn, let the gesture arena see scrolls behind the editor.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (accepts(position)) super.hitTest(result, position: position);
    return false;
  }
}

/// Sends the taps of the painted buttons to Swift, and shows which one is held.
class _SceneButtons extends StatefulWidget {
  const _SceneButtons(this.host, {required this.child});
  final SwiftHost host;
  final Widget child;

  @override
  State<_SceneButtons> createState() => _SceneButtonsState();
}

class _SceneButtonsState extends State<_SceneButtons> {
  /// Always the same: another host gets another state (see the key above).
  late final host = widget.host;

  void _hold(SceneNode? button) {
    final held = host.scene.heldButton, old = held.value;
    if (identical(old, button)) return;
    held.value = button;
    // Swift may have removed the old one.
    if (old != null && old.hearsPress && identical(host.scene.nodes[old.id], old)) host.send(HostEvent.pressed, old.id, 0);
    if (button != null && button.hearsPress) host.send(HostEvent.pressed, button.id, 1);
  }

  /// Not at once: it can be called while the view goes, when nothing may be built.
  void _letGo() => scheduleMicrotask(() => _hold(null));

  void _touched(Offset position) {
    final button = host.scene.buttonAt(position);
    var hasStopped = false;
    for (var node = button; node != null; node = node.parent) {
      hasStopped |= node.stoppedByTouch.isNotEmpty;
      node.stoppedByTouch.clear();
    }
    _hold(hasStopped ? null : button);
  }

  void _tapped(Offset position) {
    final scene = host.scene, held = scene.heldButton.value;
    _hold(null);
    // Not a button that has come under the finger meanwhile, nor one that was disabled or removed.
    if (held != null && identical(scene.buttonAt(position), held)) host.send(HostEvent.primary, held.id);
  }

  @override
  void dispose() {
    _letGo();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    // The buttons say it themselves.
    excludeFromSemantics: true,
    gestures: {
      TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
        TapGestureRecognizer.new,
        (tap) => tap
          ..onTapDown = ((details) => _touched(details.localPosition))
          ..onTapUp = ((details) => _tapped(details.localPosition))
          ..onTapCancel = _letGo,
      ),
    },
    child: widget.child,
  );
}

/// Debug builds: how many APIs the app uses that are not supported. A tap shows their names.
class UnsupportedBanner extends StatefulWidget {
  const UnsupportedBanner(this.names, {super.key});
  final List<String> names;

  @override
  State<UnsupportedBanner> createState() => _UnsupportedBannerState();
}

class _UnsupportedBannerState extends State<UnsupportedBanner> {
  bool _isOpen = false;

  void _toggle() => setState(() => _isOpen = !_isOpen);

  @override
  Widget build(BuildContext context) {
    final caption = _isOpen ? 'Not supported:\n${widget.names.join('\n')}' : '${widget.names.length} not supported';
    return Semantics(
      container: true,
      button: true,
      label: caption,
      textDirection: TextDirection.ltr,
      onTap: _toggle,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        child: Container(
          color: const Color(0xFFCC0000),
          padding: const EdgeInsets.all(6),
          child: SingleChildScrollView(
            child: Text(caption, textDirection: TextDirection.ltr, style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 12)),
          ),
        ),
      ),
    );
  }
}

class _Area extends CustomClipper<Path> {
  const _Area(this.path);
  final Path path;

  @override
  Path getClip(Size size) => path;

  @override
  bool shouldReclip(_Area old) => old.path != path;
}

/// Painted buttons have no Flutter widget for the traversal policy to visit.
/// Give each button its actual position without adding a second hit target.
class _KeyboardButton extends StatefulWidget {
  const _KeyboardButton(this.host, this.stop, this.onFocusChange);
  final SwiftHost host;
  final SpokenElement stop;
  final void Function(SceneNode, bool) onFocusChange;

  @override
  State<_KeyboardButton> createState() => _KeyboardButtonState();
}

class _KeyboardButtonState extends State<_KeyboardButton> {
  bool _focused = false;

  @override
  void dispose() {
    // Detaching a FocusNode need not deliver a blur. Don't notify during teardown.
    if (_focused) {
      final button = widget;
      WidgetsBinding.instance.addPostFrameCallback((_) => button.onFocusChange(button.stop.node, false));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
        final (event, id, value) = widget.stop.tap!;
        return widget.host.send(event, id, value);
      }),
    },
    child: Focus(
      // Report focus on the button's existing semantic node.
      includeSemantics: false,
      onFocusChange: (focused) {
        _focused = focused;
        widget.onFocusChange(widget.stop.node, focused);
        if (focused) widget.stop.node.reveal();
      },
      child: Builder(builder: (context) {
        if (!Focus.of(context).hasPrimaryFocus || widget.stop.isScrolledAway) return const SizedBox.expand();
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFF0078D4), width: 2),
            borderRadius: BorderRadius.circular(6),
          ),
        );
      }),
    ),
  );
}

/// The focusable controls share the scene's hit test, including clipping and modal order.
class _Focusable extends StatefulWidget {
  const _Focusable(this.host, this.node, this.wanted);
  final SwiftHost host;
  final SceneNode node;
  final bool wanted;

  @override
  State<_Focusable> createState() => _FocusableState();
}

class _FocusableState extends State<_Focusable> {
  final focus = FocusNode();
  bool _hadFocus = false;

  @override
  void initState() {
    super.initState();
    if (widget.wanted) focus.requestFocus();
  }

  @override
  void didUpdateWidget(_Focusable old) {
    super.didUpdateWidget(old);
    if (widget.wanted != old.wanted) widget.wanted ? focus.requestFocus() : focus.unfocus();
  }

  @override
  void deactivate() {
    _hadFocus = focus.hasFocus;
    if (!widget.host.scene.focusable.contains(widget.node)) focus.unfocus();
    super.deactivate();
  }

  @override
  void dispose() {
    final host = widget.host, id = widget.node.id;
    if (host.focusedNode == id) host.focusedNode = null;
    // The Focus widget has detached before its node can report the loss.
    if (_hadFocus && identical(host.scene.nodes[id], widget.node)) {
      scheduleMicrotask(() => host.send(HostEvent.focusLost, id));
    }
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: focus,
    includeSemantics: false,
    canRequestFocus: widget.host.scene.canFocus(widget.node),
    onFocusChange: (focused) {
      final host = widget.host, id = widget.node.id;
      _hadFocus = focused;
      if (focused) {
        host.focusedNode = id;
      } else if (host.focusedNode == id) {
        host.focusedNode = null;
      }
      host.send(focused ? HostEvent.focusGained : HostEvent.focusLost, id);
    },
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (widget.host.scene.focusAt(event.localPosition) == widget.node) focus.requestFocus();
      },
      child: const SizedBox.expand(),
    ),
  );
}

/// Flutter's own text field, whose text belongs to Swift's binding (plan, rules 19 to 21).
class SwiftTextField extends StatefulWidget {
  const SwiftTextField(this.host, this.node, this.content, {super.key});
  final SwiftHost host;
  final SceneNode node;
  final FieldContent content;

  @override
  State<SwiftTextField> createState() => SwiftTextFieldState();
}

class SwiftTextFieldState extends State<SwiftTextField> implements TextSelectionGestureDetectorBuilderDelegate {
  @override
  final editableTextKey = GlobalKey<EditableTextState>();
  @override
  bool get forcePressEnabled => false;
  @override
  bool get selectionEnabled => widget.content.isEnabled;
  late final _gestures = TextSelectionGestureDetectorBuilder(delegate: this);
  bool _showHandles = false;

  void _selectionChanged(TextSelection selection, SelectionChangedCause? cause) {
    final show = cause != null && cause != SelectionChangedCause.keyboard &&
        (cause == SelectionChangedCause.longPress || cause == SelectionChangedCause.drag || !selection.isCollapsed);
    if (show != _showHandles && mounted) setState(() => _showHandles = show);
  }

  late final controller = EditorController(TextEditingValue(
    text: widget.content.text,
    selection: widget.content.selectionStart < 0
        ? const TextSelection.collapsed(offset: -1)
        : TextSelection(baseOffset: widget.content.selectionStart, extentOffset: widget.content.selectionEnd,
            affinity: widget.content.selectionAffinity ?? TextAffinity.downstream),
  ));
  late final focus = FocusNode();
  /// What Swift knows of this field. The first change is compared with the value that Swift gave.
  late TextEditingValue _known;
  bool _isWriting = false;

  /// How often Swift ended a composition with a value of the app. A transform never does.
  int endedCompositions = 0;

  bool _hadFocus = false;

  int get _id => widget.node.id;
  bool get _isInScene => identical(widget.host.scene.nodes[_id], widget.node);

  void _activateEditor() {
    if (_isInScene && widget.host.scene.canFocus(widget.node)) {
      editableTextKey.currentState?.requestKeyboard();
    }
  }

  @override
  void initState() {
    super.initState();
    widget.host.fieldWriters[_id] = _write;
    _known = controller.value;
    controller.addListener(_edited);
    focus.addListener(_focusChanged);
    if (widget.content.wantsFocus) focus.requestFocus();
  }

  @override
  void didUpdateWidget(SwiftTextField old) {
    super.didUpdateWidget(old);
    if (identical(old.content, widget.content)) return;
    final content = widget.content;
    if (content.carriesText) _write(content.text, content.selectionStart, content.selectionEnd, fromApp: true);
    if (content.selectionAffinity != old.content.selectionAffinity) _known = _prepareAffinity();
    if (content.wantsFocus != old.content.wantsFocus) content.wantsFocus ? focus.requestFocus() : focus.unfocus();
  }

  /// Before the editor inside goes: that one would give the focus to the field that had it earlier. On iOS no field has it then.
  @override
  void deactivate() {
    _hadFocus = focus.hasFocus;
    if (!_isInScene) focus.unfocus();
    super.deactivate();
  }

  @override
  void dispose() {
    final host = widget.host, id = _id;
    if (host.focusedNode == id) host.focusedNode = null;
    host.fieldWriters.remove(id);
    // Only the view has gone, and nobody listens to the focus any more.
    if (_hadFocus && _isInScene) scheduleMicrotask(() => host.send(HostEvent.focusLost, id));
    controller.dispose();
    focus.dispose();
    super.dispose();
  }

  void _focusChanged() {
    final host = widget.host;
    if (focus.hasFocus) {
      host.focusedNode = _id;
    } else if (host.focusedNode == _id) {
      host.focusedNode = null;
    }
    host.send(focus.hasFocus ? HostEvent.focusGained : HostEvent.focusLost, _id);
  }

  /// The user changed the text, the selection or the composition. Swift gets it in this call and may answer in it.
  void _edited() {
    if (_isWriting) return;
    final value = _prepareAffinity();
    if (value == _known) return;
    _known = value;
    // Flutter clears the composition of a field that has lost the focus. Swift has the text already.
    // A field that Swift has removed stays until the next frame.
    if (focus.hasFocus && _isInScene) widget.host.sendEdit(_id, value);
  }

  TextEditingValue _prepareAffinity() {
    final value = controller.value, affinity = widget.content.selectionAffinity;
    final selection = value.selection;
    if (affinity == null || !selection.isValid || selection.affinity == affinity) return value;
    final updated = value.copyWith(selection: selection.copyWith(affinity: affinity));
    _isWriting = true;
    try {
      controller.value = updated;
    } finally {
      _isWriting = false;
    }
    return updated;
  }

  void _write(String text, int start, int end, {required bool fromApp}) {
    final current = controller.value;
    final hasSelection = start >= 0 && end >= start && end <= text.length;
    final composes = current.isComposingRangeValid && !current.composing.isCollapsed;
    // An equal value never touches the input method, except that a value of the app ends a composition.
    final isEqual = current.text == text && (!hasSelection || (current.selection.start == start && current.selection.end == end));
    if (isEqual && !composes) return;
    if (composes) {
      assert(fromApp, 'Swift keeps a transformed value to itself while the user composes');
      endedCompositions++;
    }
    final selection = hasSelection
        ? TextSelection(baseOffset: start, extentOffset: end, affinity: widget.content.selectionAffinity ?? current.selection.affinity)
        : TextSelection.collapsed(offset: caret(current, text, fromApp: fromApp), affinity: widget.content.selectionAffinity ?? current.selection.affinity);
    _isWriting = true;
    try {
      controller.value = _known = TextEditingValue(text: text, selection: selection);
    } finally {
      _isWriting = false;
    }
  }

  /// Where the caret goes in a text that comes without a selection: to the end of what the app writes; in an edit that the binding has
  /// changed it stays behind the same text, or as far from the end as it was ("1234" becomes "123-4").
  @visibleForTesting
  static int caret(TextEditingValue current, String text, {required bool fromApp}) {
    final old = current.selection.end;
    if (old < 0 || (fromApp && current.text != text)) return text.length;
    if (text.startsWith(current.text.substring(0, old))) return old;
    final at = (text.length - (current.text.length - old)).clamp(0, text.length);
    // Not between the two halves of one character.
    return at > 0 && at < text.length && text.codeUnitAt(at) & 0xFC00 == 0xDC00 ? at + 1 : at;
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.content, font = content.font;
    controller.apply(content.isSecure ? null : content.styles, font);
    final lines = font.lines(nominalSize: content.nominalSize, spacing: content.styles?.spacing ?? 0);
    final ratio = widget.host.scene.pixelRatio;
    // Swift resolves Dynamic Type before laying out both the text and the field.
    final scaler = content.hasResolvedType ? TextScaler.noScaling : MediaQuery.textScalerOf(context);
    final scaledSize = scaler.scale(font.size);
    final style = TextStyle(
      color: content.squareBorder && !content.isEnabled ? content.color.withValues(alpha: 0.3) : content.color,
      fontSize: font.size,
      fontWeight: font.fontWeight,
      fontStyle: font.fontStyle,
      fontFamily: font.family,
      locale: content.locale,
      fontFeatures: font.features,
      fontVariations: font.variations(scaledSize),
      height: lines == null ? null : lines.pitch / scaledSize,
    );
    final strut = lines == null ? null : StrutStyle.fromTextStyle(style, forceStrutHeight: false);
    // Swift resolves the primary label in the field's own environment.
    final dark = content.darkKeyboard ?? switch (content.color) {
      const Color(0xFFFFFFFF) => true,
      const Color(0xFF000000) => false,
      _ => MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    };
    final search = widget.node.accessibility?.adds(Trait.searchField) == true;
    final placeholderColor = search
        ? (dark ? const Color(0xFF6D6D6D) : const Color(0xFF909094))
        : (dark ? const Color(0x4DEBEBF5) : const Color(0x4D3C3C43));
    final editor = EditableText(
      key: editableTextKey,
      rendererIgnoresPointer: true,
      controller: controller,
      focusNode: focus,
      readOnly: !content.isEnabled,
      textAlign: content.textAlign,
      textDirection: content.textDirection,
      obscureText: content.isSecure,
      maxLines: content.isMultiline ? null : 1,
      style: content.isStruckThrough ? style.copyWith(decoration: TextDecoration.lineThrough) : style,
      textScaler: scaler,
      strutStyle: strut,
      cursorHeight: lines == null ? null : (lines.height * ratio).ceil() / ratio,
      cursorColor: const Color(0xFF007AFF),
      backgroundCursorColor: const Color(0xFF8E8E93),
      keyboardAppearance: dark ? Brightness.dark : Brightness.light,
      textInputAction: switch (content.submitLabel) {
        1 => TextInputAction.done,
        2 => TextInputAction.go,
        3 => TextInputAction.send,
        6 => TextInputAction.search,
        7 => TextInputAction.unspecified,
        8 => TextInputAction.next,
        _ => search ? TextInputAction.search : null,
      },
      onSubmitted: (_) => widget.host.send(HostEvent.submit, _id),
      onEditingComplete: () {},
      selectionColor: const Color(0x403387ff),
      selectionControls: content.isEnabled ? materialTextSelectionHandleControls : null,
      contextMenuBuilder: content.isEnabled
          ? (context, state) => AdaptiveTextSelectionToolbar.editableText(editableTextState: state)
          : null,
      showSelectionHandles: _showHandles,
      onSelectionChanged: _selectionChanged,
      autocorrect: !content.disableCorrection && !content.isSecure,
      enableSuggestions: !content.disableCorrection && !content.isSecure,
      enableIMEPersonalizedLearning: !content.isSecure,
      autofillHints: content.autofillHint.isEmpty ? null : [content.autofillHint],
      textCapitalization: switch (content.capitalization) {
        1 => TextCapitalization.words,
        2 => TextCapitalization.sentences,
        3 => TextCapitalization.characters,
        _ => TextCapitalization.none,
      },
      keyboardType: switch (content.keyboard) {
        3 => TextInputType.url,
        4 => TextInputType.number,
        5 => TextInputType.phone,
        7 => TextInputType.emailAddress,
        8 => const TextInputType.numberWithOptions(decimal: true),
        10 => TextInputType.webSearch,
        // Android suppresses the action key for TYPE_TEXT_FLAG_MULTI_LINE.
        _ => content.isMultiline && !content.wrapsWithAction ? TextInputType.multiline : TextInputType.text,
      },
    );
    // Shift the editor itself so taps, selection, composition and the caret follow the glyphs.
    Widget aligned(Widget child) => lines == null
        ? child
        : _FieldLine(lines.baseline(ratio), math.max(0.0, lines.pitch - lines.height), child);

    final bordered = content.roundedBorder || content.squareBorder || content.hasBorderShape;
    Widget input = Stack(
      alignment: bordered && !content.isMultiline ? Alignment.center : AlignmentDirectional.topStart,
      clipBehavior: Clip.none,
      children: [
        ListenableBuilder(
          listenable: controller,
          builder: (_, _) => controller.text.isEmpty
              ? ExcludeSemantics(
                  child: SizedBox(
                    width: double.infinity,
                    child: aligned(Text(
                      content.placeholder,
                      textAlign: content.textAlign,
                      textDirection: content.textDirection,
                      textScaler: scaler,
                      maxLines: 1,
                      strutStyle: strut,
                      // MaterialApp can supply a double yellow underline outside a Material.
                      style: style.copyWith(inherit: false, color: placeholderColor),
                    )),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        aligned(editor),
      ],
    );
    Decoration decoration = const BoxDecoration();
    var insets = EdgeInsets.zero;
    ShapeBorder? contour;
    if (bordered) {
      final square = content.squareBorder;
      final (fill, edge) = switch ((square, dark, content.isEnabled)) {
        (true, false, _) => (0xFFFFFFFF, 0xFFD9D9D9),
        (true, true, _) => (0xFF111111, 0xFF171717),
        (false, false, true) => (0xFFFFFFFF, 0xFFCCCCCC),
        (false, true, true) => (0xFF000000, 0xFF333333),
        (false, false, false) => (0xFFFAFAFA, 0xFFCFCFCF),
        (false, true, false) => (0xFF050505, 0xFF303030),
      };
      // The desktop square style has a 1 pt outer rim and softened corners.
      // The phone rounded style draws one physical pixel inside the field.
      final side = BorderSide(
        color: Color(edge),
        width: square ? 1 : 1 / ratio,
        strokeAlign: square ? BorderSide.strokeAlignOutside : BorderSide.strokeAlignInside,
      );
      contour = content.borderContour(side: side);
      decoration = contour == null
          ? BoxDecoration(color: Color(fill), border: Border.fromBorderSide(side), borderRadius: BorderRadius.circular(square ? 6 : 5))
          : ShapeDecoration(color: Color(fill), shape: contour);
      insets = EdgeInsets.symmetric(horizontal: square ? 6 : 7, vertical: content.isMultiline ? 4 : 0);
    }
    // Keep EditableText in the same subtree when the border changes so the IME and selection stay attached.
    input = DecoratedBox(
      decoration: decoration,
      child: ClipPath(
        clipper: contour == null ? null : ShapeBorderClipper(shape: contour),
        clipBehavior: contour == null ? Clip.none : Clip.antiAlias,
        child: Padding(padding: insets, child: input),
      ),
    );
    return FieldStop(
      widget.host,
      widget.node,
      child: DefaultTextEditingShortcuts(
        child: Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.keyY, control: true): RedoTextIntent(SelectionChangedCause.keyboard),
          },
          child: content.isEnabled
              ? Semantics(
                  // UI Automation SetFocus sends accessibility focus on
                  // Windows. On touch platforms, exploration alone must
                  // leave the keyboard closed until activation.
                  onTap: _activateEditor,
                  onDidGainAccessibilityFocus: isWindowsHost ? _activateEditor : null,
                  child: _gestures.buildGestureDetector(behavior: HitTestBehavior.opaque, child: input),
                )
              : IgnorePointer(child: input),
        ),
      ),
    );
  }
}

/// Flutter includes leading on the outside of the paragraph. Give it that space
/// inside the editor, then position its actual alphabetic baseline in the Swift frame.
class _FieldLine extends SingleChildRenderObjectWidget {
  const _FieldLine(this.baseline, this.leading, Widget child) : super(child: child);
  final double baseline, leading;

  @override
  _RenderFieldLine createRenderObject(BuildContext context) => _RenderFieldLine(baseline, leading);

  @override
  void updateRenderObject(BuildContext context, _RenderFieldLine renderObject) {
    renderObject.update(baseline, leading);
  }
}

class _RenderFieldLine extends RenderShiftedBox {
  _RenderFieldLine(this._baseline, this._leading) : super(null);
  double _baseline, _leading;

  void update(double baseline, double leading) {
    if (_baseline == baseline && _leading == leading) return;
    _baseline = baseline;
    _leading = leading;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final box = child!;
    box.layout(constraints.copyWith(maxHeight: constraints.maxHeight + _leading), parentUsesSize: true);
    size = constraints.constrain(Size(box.size.width, math.max(0.0, box.size.height - _leading)));
    final actual = box.getDistanceToBaseline(TextBaseline.alphabetic)!;
    (box.parentData! as BoxParentData).offset = Offset(0, _baseline - paintedBaseline(actual));
  }
}
