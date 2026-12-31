import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show BackdropFilterLayer, ClipRRectLayer, PictureLayer, RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void _field(Writer writer, int id, List<double> frame, {String text = 'text', String hint = '', int flags = 0, bool secure = false, bool enabled = true, bool dark = false, double size = 16}) {
  writer.node(id, 3, frame, () {
    writer
      ..u8(1)
      ..string(text)
      ..i32(text.isEmpty ? 0 : 2)
      ..i32(text.isEmpty ? 0 : 2)
      ..string(hint)
      ..f32(size)
      ..u16(400)
      ..u8(0)
      ..u8(0)
      ..u8(0)
      ..u32(dark ? 0xFFFFFFFF : 0xFF000000)
      ..u8(enabled ? 1 : 0)
      ..u8(secure ? 1 : 0)
      ..u8(flags)
      ..u8(0);
  });
}

void _cover(Writer writer, int id) {
  writer.node(id, 5, [0, 0, 200, 160], () {
    writer
      ..rectangle(0, 0, 200, 160)
      ..f32s([200, 160])
      ..color(red)
      ..color(null)
      ..line(0);
  });
}

/// Include the Flutter editor layers in the picture, as on screen.
Future<int Function(int x, int y)> _pixel(WidgetTester tester, {double ratio = 1}) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('scene')));
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: ratio);
    final width = image.width;
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    image.dispose();
    return (int x, int y) => bytes.getUint32(4 * (y * width + x));
  }))!;
}

bool _allRed(int Function(int, int) pixel, int top) {
  for (var y = top; y < top + 40; y++) {
    for (var x = 20; x < 180; x++) {
      if (pixel(x, y) != 0xFF0000FF) return false;
    }
  }
  return true;
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late FakeLibrary library;
  late SwiftHost host;

  Widget view([List<LayerLink> links = const [], Color? background = const Color(0xFFFFFFFF)]) => Directionality(
    textDirection: TextDirection.ltr,
    child: Stack(children: [
      RepaintBoundary(key: const ValueKey('scene'), child: SwiftView(host, background: background)),
      for (final link in links)
        CompositedTransformFollower(link: link, child: SizedBox(key: ObjectKey(link), width: 1, height: 1)),
    ]),
  );

  Future<void> show(WidgetTester tester, Writer writer, {bool transparent = false, SceneProfile? profile}) async {
    library = FakeLibrary(writer.batch(minor: 1));
    host = SwiftHost.attach(library);
    host.scene.profile = profile;
    addTearDown(host.close);
    await tester.pumpWidget(transparent ? view([], null) : view());
  }

  testWidgets('field typography reaches shaping and applies the requested caret affinity', (tester) async {
    final writer = Writer();
    _field(writer, 1, [20, 20, 200, 50], text: 'مرحبا', flags: 32, size: 14);
    writer..op(0xad, 1)..u8(0)..u8(1)..string('ar')..f32(17)..children(0, [1]);
    await show(tester, writer);
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.textDirection, ui.TextDirection.rtl);
    expect(field.textAlign, ui.TextAlign.left);
    expect(field.style.locale, const ui.Locale('ar'));
    expect(field.style.fontSize, 14);
    expect(field.style.height, greaterThan(1.3));
    expect(field.controller.selection.affinity, ui.TextAffinity.upstream);
    field.controller.selection = const TextSelection.collapsed(offset: 3);
    expect(field.controller.selection, const TextSelection.collapsed(offset: 3, affinity: ui.TextAffinity.upstream));
  });

  for (final dark in [false, true]) {
    testWidgets('field rims, fills and insets match the native styles (dark=$dark)', (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      const rounded = 64, square = 128;
      final writer = Writer();
      _field(writer, 1, [20, 20, 200, 34], flags: rounded, dark: dark);
      _field(writer, 2, [20, 70, 200, 34], flags: rounded, dark: dark, secure: true, enabled: false);
      _field(writer, 3, [20, 120, 200, 24], flags: square, dark: dark);
      _field(writer, 4, [20, 170, 200, 73], flags: rounded, dark: dark, size: 53, text: '', hint: 'Hint');
      writer.children(0, [1, 2, 3, 4]);
      await show(tester, writer);
      await tester.pump();
      final pixel = await _pixel(tester);
      expect(pixel(20, 20), 0xFFFFFFFF);
      expect(pixel(20, 35), dark ? 0x333333FF : 0xCCCCCCFF);
      expect(pixel(21, 35), dark ? 0x000000FF : 0xFFFFFFFF);
      expect(pixel(20, 85), dark ? 0x303030FF : 0xCFCFCFFF);
      expect(pixel(21, 85), dark ? 0x050505FF : 0xFAFAFAFF);
      expect(pixel(19, 130), dark ? 0x171717FF : 0xD9D9D9FF);
      expect(pixel(20, 130), dark ? 0x111111FF : 0xFFFFFFFF);
      expect(pixel(20, 200), dark ? 0x333333FF : 0xCCCCCCFF);
      final editors = find.byType(EditableText);
      expect([for (var i = 0; i < 4; i++) tester.getTopLeft(editors.at(i)).dx], [27, 27, 26, 27]);
      expect(tester.getTopLeft(find.text('Hint')).dx, 27);
      await tester.tapAt(const Offset(22, 35));
      await tester.pump();
      expect(library.events, contains('focusGained 1'));
    });
  }

  testWidgets('the rounded edge stays one physical pixel at 3x', (tester) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetDevicePixelRatio);
    const rounded = 64;
    final writer = Writer();
    _field(writer, 1, [20, 20, 200, 34], flags: rounded, secure: true);
    writer.children(0, [1]);
    await show(tester, writer);
    await tester.pump();
    final pixel = await _pixel(tester, ratio: 3);
    expect(pixel(60, 90), 0xCCCCCCFF);
    expect(pixel(61, 90), 0xFFFFFFFF);
    expect(pixel(110, 60), 0xCCCCCCFF);
    expect(pixel(110, 61), 0xFFFFFFFF);
  });

  testWidgets('field text and prompt align inside the full editable width', (tester) async {
    const center = 8, trailing = 16, rtl = 32;
    final writer = Writer();
    final flags = [0, center, trailing, trailing | rtl, rtl];
    final ids = <int>[];
    for (final bits in flags) {
      for (final empty in [false, true]) {
        final id = ids.length + 1;
        ids.add(id);
        _field(writer, id, [20, id * 45.0, 160, 40], text: empty ? '' : 'ab', hint: 'cd', flags: bits);
      }
    }
    writer.children(0, ids);
    await show(tester, writer);
    await tester.pump();
    final pixel = await _pixel(tester);
    for (final id in ids) {
      final xs = <int>[
        for (var x = 20; x < 180; x++)
          if (List.generate(40, (y) => pixel(x, id * 45 + y)).any((color) => color != 0xffffffff)) x,
      ];
      expect(xs, isNotEmpty, reason: 'field $id');
      final mid = (xs.first + xs.last) / 2;
      switch (flags[(id - 1) ~/ 2]) {
        case center:
          expect(mid, closeTo(100, 4));
        case trailing || rtl:
          expect(mid, greaterThan(145));
        default:
          expect(mid, lessThan(55));
      }
    }
  });

  for (final half in [false, true]) {
    testWidgets('sheet translation retains the page, card and editor (half=$half)', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(240, 400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final writer = Writer();
      void move(double y) {
        writer..op(6, 2)..f32s([1, 1, 1, 0.5, 0.5, 0, y, 0]);
      }
      writer
        ..node(1, 2, [0, 0, 240, 400], () => writer.u32(blue))
        ..node(2, half ? 0x96 : 0x94, [0, 20, 240, half ? 180 : 380],
            () => writer.f32s(half ? [200, 20, 20] : [0]))
        ..node(3, 2, [20, 10, 200, 20], () => writer.u32(red));
      _field(writer, 4, [20, 40, 200, 44]);
      writer..children(0, [1, 2])..children(2, [3, 4]);
      move(200);
      await show(tester, writer);
      await tester.pump();
      final editor = find.byType(EditableText);
      final initial = tester.getTopLeft(editor);
      final elements = tester.allElements.toSet();
      final pictures = tester.layers.whereType<PictureLayer>().toSet();
      final retainedPictures = host.debugMetrics.pictures;
      expect(retainedPictures, greaterThanOrEqualTo(2));
      final previous = debugOnRebuildDirtyWidget;
      var builds = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is SwiftTextField) builds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = previous);
      for (final y in [150.0, 100.0, 50.0, 0.0]) {
        move(y);
        library.batch(writer.batch(minor: 1));
        host.frame();
        await tester.pump(const Duration(milliseconds: 16));
        expect(builds, 0);
        expect(tester.allElements.toSet(), elements);
        expect(tester.layers.whereType<PictureLayer>().where(pictures.contains).length, greaterThanOrEqualTo(2));
        expect(host.debugMetrics.pictures, retainedPictures);
        expect(tester.getTopLeft(editor), initial + Offset(0, y - 200));
        final pixel = await _pixel(tester);
        expect(pixel(80, y.toInt() + 40), 0xFF0000FF);
        // The glass shadow can darken blue just above a resting card.
        expect(pixel(80, 5), inInclusiveRange(0x0000E0FF, 0x0000FFFF));
      }
      // A real change must discard both the recorded picture and its offset.
      writer..op(2, 3)..u8(2)..u32(blue);
      library.batch(writer.batch(minor: 1));
      host.frame();
      await tester.pump();
      expect(host.debugMetrics.pictures, 0);
      expect((await _pixel(tester))(80, 40), 0x0000FFFF);
    });
  }

  testWidgets('glass and shadow are identical during motion and at rest, and only page changes replace the image', (tester) async {
    final writer = Writer();
    writer
      ..node(1, 2, [0, 0, 200, 200], () => writer.u32(0xFF000000))
      ..node(2, 2, [100, 0, 100, 200], () => writer.u32(0xFFFFFFFF))
      ..node(3, 0x96, [20, 20, 160, 120], () => writer.f32s([200, 30, 40]))
      ..node(4, 2, [40, 40, 8, 8], () => writer.u32(red))
      ..node(5, 0, [0, 0, 200, 200], () {})
      ..children(0, [1, 2, 5])
      ..children(5, [3])
      ..children(3, [4]);
    tester.view
      ..devicePixelRatio = 4
      ..physicalSize = const Size(1440, 2960);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final images = <ui.Image>[];
    final previous = ui.Image.onCreate;
    ui.Image.onCreate = (image) {
      previous?.call(image);
      if (image.width == 180 && image.height == 370) images.add(image);
    };
    addTearDown(() => ui.Image.onCreate = previous);
    await show(tester, writer);
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    expect(images, hasLength(1));
    Future<void> update() async {
      library.batch(writer.batch(minor: 3));
      host.frame();
      await tester.pump(const Duration(milliseconds: 16));
    }

    writer..op(3, 5)..f32s([0, 4, 200, 196])..op(3, 3)..f32s([20, 26, 160, 120]);
    await update();
    final moving = await _pixel(tester);
    expect(moving(99, 80) >> 24, inInclusiveRange(70, 180));
    expect(moving(100, 151) >> 24, lessThan(250));
    await tester.pump(const Duration(milliseconds: 150));
    await update();
    final settled = await _pixel(tester);
    for (var y = 0; y < 200; y++) {
      for (var x = 0; x < 200; x++) {
        if (moving(x, y) != settled(x, y)) fail('Changed at ($x, $y)');
      }
    }
    writer..op(2, 4)..u8(2)..u32(blue);
    await update();
    expect(images, hasLength(1));
    writer..op(2, 1)..u8(2)..u32(blue)..op(3, 3)..f32s([20, 10, 160, 140]);
    await update();
    expect(images, hasLength(2));
    expect(images.first.debugDisposed, isTrue);
    final updated = await _pixel(tester);
    expect(updated(99, 80) >> 24, inInclusiveRange(70, 180));
    expect(updated(99, 80) & 0xFFFF, 0xFFFF);
    writer..op(2, 3)..u8(0x94)..f32(0);
    await update();
    expect(images.last.debugDisposed, isTrue);
    writer..op(2, 3)..u8(0x95)..f32s([200, 30]);
    await update();
    expect(images.last.debugDisposed, isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(images.last.debugDisposed, isTrue);
  });

  testWidgets('a live field behind moving glass keeps the clipped backdrop filter', (tester) async {
    final w = Writer();
    _field(w, 1, [20, 30, 160, 40]);
    w..node(2, 0x95, [0, 0, 200, 120], () => w.f32s([100, 22]))..children(0, [1, 2]);
    await show(tester, w);
    for (final top in [10.0, 20.0]) {
      w..op(3, 2)..f32s([0, top, 200, 120]);
      library.batch(w.batch(minor: 1));
      host.frame();
      await tester.pump();
      expect(tester.layers.whereType<BackdropFilterLayer>().single.parent, isA<ClipRRectLayer>());
    }
  });

  testWidgets('a glass sheet blurs the scene only inside its rounded card and behind its content', (tester) async {
    const black = 0x000000FF, white = 0xFFFFFFFF;
    final writer = Writer();
    writer
      ..node(1, 2, [0, 0, 200, 160], () => writer.u32(0xFF000000))
      ..node(2, 2, [26, 0, 174, 160], () => writer.u32(white))
      ..node(3, 0x60, [0, 0, 160, 120], () => writer.f32s([20, 20, 1, 1, 0, 0.5, 0.5]))
      ..node(4, 0x95, [0, 0, 160, 120], () => writer.f32s([200, 30]))
      ..node(5, 2, [70, 40, 8, 8], () => writer.u32(red))
      ..children(0, [1, 2, 3])
      ..children(3, [4])
      ..children(4, [5]);
    await show(tester, writer);

    expect(host.scene.sheetAt(const Offset(24, 60))?.id, 4);
    final pixel = await _pixel(tester);
    expect(pixel(24, 60) >> 24, inInclusiveRange(20, 235));
    expect(pixel(24, 24), black);
    expect(pixel(24, 16), black);
    // The edge stays sharp outside the clip, with a soft shadow below.
    expect(pixel(28, 16) >> 24, greaterThan(240));
    expect(pixel(100, 141) >> 24, inInclusiveRange(230, 245));
    expect(pixel(100, 158) >> 24, greaterThan(pixel(100, 141) >> 24));
    expect(pixel(94, 64), 0xFF0000FF);

    writer..op(2, 4)..u8(0x96)..f32s([200, 10, 60]);
    library.batch(writer.batch(minor: 3));
    host.frame();
    await tester.pump();
    final uneven = await _pixel(tester);
    expect(uneven(24, 26) >> 24, greaterThan(20));
    expect(uneven(24, 128), black);

    writer..op(2, 4)..u8(0x94)..f32(0);
    library.batch(writer.batch(minor: 1));
    host.frame();
    await tester.pump();
    expect(host.scene.hasGlassSheets, isFalse);
    expect((await _pixel(tester))(24, 60), black);
  });

  testWidgets('a shape between two fields covers only the earlier field for paint and touch', (tester) async {
    final writer = Writer();
    _field(writer, 1, [20, 30, 160, 40]);
    _cover(writer, 2);
    _field(writer, 3, [20, 90, 160, 40]);
    writer.children(0, [1, 2, 3]);
    await show(tester, writer);
    final pixel = await _pixel(tester);
    expect(_allRed(pixel, 30), isTrue);
    expect(_allRed(pixel, 90), isFalse);
    await tester.tapAt(const Offset(50, 50));
    await tester.pump();
    expect(library.events, isNot(contains('focusGained 1')));
    await tester.tapAt(const Offset(50, 110));
    await tester.pump();
    expect(library.events, contains('focusGained 3'));
  });

  testWidgets('the live scroll thumb obeys the mask and fades without another Swift update', (tester) async {
    final w = Writer();
    w.node(1, 0x65, [0, 0, 200, 160], () {});
    w.node(2, 10, [0, 0, 200, 160], () => w.scroll([200, 1000]));
    // The 3-point thumb spans x=194...197. Slice it through the middle.
    w.node(3, 0x66, [0, 0, 196, 160], () {});
    w.node(4, 2, [0, 0, 196, 160], () => w.u32(0xFF000000));
    w..children(0, [1])..children(1, [2, 3])..children(3, [4]);
    final stats = SceneProfile();
    await show(tester, w, transparent: true, profile: stats);
    // One masked destination and one source. The gesture surface is
    // transparent and the thumb is drawn in the masked picture itself.
    expect(stats.effectLayers, 2);
    final finger = await tester.startGesture(const Offset(100, 140));
    await finger.moveBy(const Offset(0, -40));
    await finger.moveBy(const Offset(0, -40));
    await tester.pump();
    host.frame();
    await tester.pump(const Duration(milliseconds: 400));
    expect(host.scene.nodes[2]!.scrollOffset.dy, greaterThan(0));
    final pixel = await _pixel(tester);
    final rows = List.generate(160, (y) => y);
    expect(rows.any((y) => pixel(195, y) != clear), isTrue);
    expect(rows.every((y) => pixel(196, y) == clear), isTrue);
    await finger.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final faded = await _pixel(tester);
    expect(rows.every((y) => faded(195, y) == clear), isTrue);
  });

  testWidgets('a masked scroll still paints the refresh indicator during a pull', (tester) async {
    final w = Writer();
    w.node(1, 0x65, [0, 0, 200, 160], () {});
    w.node(2, 10, [0, 0, 200, 160], () => w.scroll([200, 1000], bounce: 4));
    w.node(3, 0x66, [0, 0, 200, 160], () {});
    w.node(4, 2, [0, 0, 200, 160], () => w.u32(0xFF000000));
    w..children(0, [1])..children(1, [2, 3])..children(3, [4]);
    final stats = SceneProfile();
    await show(tester, w, transparent: true, profile: stats);
    expect(stats.effectLayers, 2);
    final finger = await tester.startGesture(const Offset(100, 20));
    await finger.moveBy(const Offset(0, 40));
    await finger.moveBy(const Offset(0, 100));
    await tester.pump();
    host.frame();
    await tester.pump();
    expect(host.scene.nodes[2]!.scrollOffset.dy, lessThan(0));
    final pixel = await _pixel(tester);
    var ink = 0;
    for (var x = 80; x < 120; x++) {
      for (var y = 0; y < 100; y++) {
        if (pixel(x, y) != clear) ink++;
      }
    }
    expect(ink, greaterThan(0));
    await finger.up();
    await tester.pumpAndSettle();
  });

  testWidgets('the mask clips the picture on both sides of a field', (tester) async {
    final w = Writer();
    w.node(1, 0x65, [0, 0, 200, 160], () {});
    w.node(2, 2, [0, 0, 200, 30], () => w.u32(red));
    _field(w, 3, [20, 30, 160, 40]);
    w.node(4, 2, [0, 80, 200, 30], () => w.u32(blue));
    w.node(5, 0x66, [0, 0, 100, 160], () {});
    w.node(6, 2, [0, 0, 100, 160], () => w.u32(0xFF000000));
    w..children(0, [1])..children(1, [2, 3, 4, 5])..children(5, [6]);
    await show(tester, w, transparent: true);
    final pixel = await _pixel(tester);
    expect(pixel(50, 10), 0xFF0000FF);
    expect(pixel(150, 10), clear);
    expect(pixel(50, 90), 0x0000FFFF);
    expect(pixel(150, 90), clear);
  });

  testWidgets('a field and both pictures fade once inside nested layers', (tester) async {
    final w = Writer();
    w.node(1, 6, [0, 0, 200, 160], () => w.f32(.5));
    w.node(2, 0x64, [0, 0, 200, 160], () => w..f32(1)..u8(0));
    w.node(3, 0x67, [0, 0, 200, 160], () {});
    w.node(4, 2, [0, 0, 200, 30], () => w.u32(red));
    _field(w, 5, [20, 30, 160, 40]);
    w.node(6, 2, [0, 80, 200, 30], () => w.u32(red));
    w..children(0, [1])..children(1, [2])..children(2, [3])..children(3, [4, 5, 6]);
    await show(tester, w, transparent: true);
    final pixel = await _pixel(tester);
    expect(pixel(50, 10) & 255, closeTo(128, 2));
    expect(pixel(50, 90) & 255, closeTo(128, 2));
    final fieldAlpha = [
      for (var y = 35; y < 65; y++)
        for (var x = 20; x < 180; x++) pixel(x, y) & 255,
    ];
    expect(fieldAlpha.reduce((a, b) => a > b ? a : b), closeTo(128, 2));
  });

  testWidgets('nested masks survive two editor boundaries', (tester) async {
    final w = Writer();
    w.node(1, 0x65, [0, 0, 200, 160], () {});
    w.node(2, 0x65, [0, 0, 200, 160], () {});
    _field(w, 3, [20, 20, 160, 40]);
    _field(w, 4, [20, 100, 160, 40]);
    for (final (id, y) in [(5, 0), (6, 70), (7, 140)]) {
      w.node(id, 2, [0, y.toDouble(), 200, 20], () => w.u32(red));
    }
    w.node(8, 0x66, [0, 0, 200, 160], () {});
    w.node(9, 2, [30, 0, 170, 160], () => w.u32(0xFF000000));
    w.node(10, 0x66, [0, 0, 200, 160], () {});
    w.node(11, 2, [0, 0, 100, 160], () => w.u32(0xFF000000));
    w..children(0, [1])..children(1, [2, 10])..children(2, [5, 3, 6, 4, 7, 8])
      ..children(8, [9])..children(10, [11]);
    await show(tester, w, transparent: true);
    final pixel = await _pixel(tester);
    for (final y in [10, 80, 150]) {
      expect(pixel(10, y), clear);
      expect(pixel(50, y), 0xFF0000FF);
      expect(pixel(150, y), clear);
    }
  });

  testWidgets('a modal covers the page field and its button receives the tap', (tester) async {
    final writer = Writer();
    _field(writer, 1, [20, 30, 160, 40]);
    _cover(writer, 2);
    writer
      ..node(3, 0, [0, 0, 200, 160], () {})
      ..node(4, 4, [20, 30, 160, 40], () => writer.u8(1))
      ..children(3, [2, 4])
      ..children(0, [1, 3])
      ..op(8, 3)
      ..u8(0)
      ..i32(0)
      ..i32(1 << 14)
      ..i32(0)
      ..u8(0)
      ..u8(0)
      ..u8(0)
      ..f32(0)
      ..i32(0);
    await show(tester, writer);
    expect(_allRed(await _pixel(tester), 30), isTrue);
    await tester.tapAt(const Offset(50, 50));
    await tester.pump();
    expect(library.events, isNot(contains('focusGained 1')));
    expect(library.events, contains('primary 4'));
    final field = tester.state<SwiftTextFieldState>(find.byType(SwiftTextField));
    field.focus.requestFocus();
    await tester.pump();
    expect(field.focus.hasFocus, isFalse);
  });

  testWidgets('a scrolled field keeps the caret and both handle anchors at the text', (tester) async {
    final writer = Writer();
    _cover(writer, 1);
    writer
      ..node(2, 10, [20, 30, 180, 100], () => writer.scroll([180, 400], request: 1, offset: [0, 40]))
      ..op(6, 2)
      ..f32s([1, 1, 1, 0.5, 0.5, 10, 5, 0]);
    _field(writer, 3, [10, 60, 160, 40]);
    writer
      ..children(2, [3])
      ..children(0, [1, 2]);
    await show(tester, writer);
    final field = find.byType(SwiftTextField);
    const origin = Offset(40, 55);
    expect(tester.getTopLeft(field), origin);
    await tester.tapAt(origin + const Offset(25, 15));
    await tester.pump();
    final state = tester.state<SwiftTextFieldState>(field);
    expect(state.focus.hasFocus, isTrue);
    final editable = tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;
    final caret = editable.getLocalRectForCaret(state.controller.selection.extent);
    final position = editable.localToGlobal(caret.center);
    expect((origin & const Size(160, 40)).contains(position), isTrue);
    expect(editable.getPositionForPoint(position).offset, state.controller.selection.extentOffset);

    // Follow the same layer links as the selection handles, without choosing a platform style.
    const selection = TextSelection(baseOffset: 1, extentOffset: 3);
    state.controller.selection = selection;
    final links = [editable.startHandleLayerLink, editable.endHandleLayerLink];
    await tester.pumpWidget(view(links));
    expect(tester.state<SwiftTextFieldState>(field), same(state));
    final endpoints = editable.getEndpointsForSelection(selection);
    for (final (index, link) in links.indexed) {
      expect(tester.getTopLeft(find.byKey(ObjectKey(link))), within(distance: 0.01, from: editable.localToGlobal(endpoints[index].point)));
    }
  });
}
