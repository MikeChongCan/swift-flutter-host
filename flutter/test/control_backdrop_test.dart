import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show BackdropFilterLayer, RenderRepaintBoundary;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

const _key = ValueKey('scene');
const _size = Size(320, 240);
const _black = 0xff000000, _white = 0xffffffff;

void _control(Writer w, int id, Rect rect, {int variant = 0, int flags = 0, int color = 0, int container = 0}) {
  w.node(id, 0x6d, [rect.left, rect.top, rect.width, rect.height], () => w
    ..rectangle(0, 0, rect.width, rect.height)
    ..f32s([rect.width, rect.height])
    ..u8(variant)..i32(container)..f32(0)..i32(1)..i32(0)..u8(flags)..u32(color));
}

Future<Uint8List> _pixels(WidgetTester tester, double ratio) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_key));
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: ratio);
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return Uint8List.sublistView(rgba!);
  }))!;
}

double _difference(Uint8List a, Uint8List b, Rect area, double ratio) {
  final stride = (_size.width * ratio).round();
  var difference = 0, count = 0;
  for (var y = (area.top * ratio).round(); y < (area.bottom * ratio).round(); y++) {
    for (var x = (area.left * ratio).round(); x < (area.right * ratio).round(); x++) {
      final offset = 4 * (y * stride + x);
      for (var i = offset; i < offset + 3; i++) {
        difference += (a[i] - b[i]).abs();
        count++;
      }
    }
  }
  return difference / count;
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late SwiftHost host;
  late FakeLibrary library;
  late SceneProfile stats;

  // The transparent variant samples Flutter's identical white background
  // through a real BackdropFilterLayer. Use it as a full-resolution reference.
  Widget view({bool live = false}) => Directionality(
    textDirection: TextDirection.ltr,
    child: RepaintBoundary(
      key: _key,
      child: ColoredBox(color: const Color(_white), child: SwiftView(host, background: live ? null : const Color(_white))),
    ),
  );

  Future<void> show(WidgetTester tester, Writer w, {double ratio = 1}) async {
    tester.view..devicePixelRatio = ratio..physicalSize = _size * ratio;
    addTearDown(tester.view.reset);
    library = FakeLibrary(w.batch(minor: 12));
    host = SwiftHost.attach(library);
    addTearDown(host.close);
    host.scene.profile = stats = SceneProfile();
    await tester.pumpWidget(view());
    await tester.pump();
  }

  // Mean absolute RGB channel error, out of 255, in each control separately.
  // Flutter and the recorded path round the filter support differently.
  Future<Uint8List> compare(WidgetTester tester, List<Rect> areas, int filters,
      {double ratio = 1, int liveFilters = 0}) async {
    expect(tester.layers.whereType<BackdropFilterLayer>(), hasLength(liveFilters));
    final actual = await _pixels(tester, ratio);
    await tester.pumpWidget(view(live: true));
    expect(tester.layers.whereType<BackdropFilterLayer>(), hasLength(filters));
    final reference = await _pixels(tester, ratio);
    for (final area in areas) {
      expect(_difference(reference, actual, area, ratio), lessThan(2), reason: '$area at $ratio×');
    }
    await tester.pumpWidget(view());
    return actual;
  }

  for (final ratio in [1.0, 3.5]) {
    testWidgets('controls resample moving text and edges on the same frame at $ratio×', (tester) async {
      final w = Writer();
      w.node(1, 10, [0, 0, 320, 240], () => w.scroll([320, 640], flags: 0x32));
      w.node(2, 2, [0, 0, 320, 136], () => w.u32(_black));
      w.node(3, 2, [0, 136, 320, 240], () => w.u32(_white));
      w.node(4, 1, [12, 93, 220, 30], () => w
        ..f32(24)..u16(700)..u8(0)..u8(0)..u8(0)..u32(_white)..i32(0)..u8(0)..f32(0)..f32(0)..string('Moving text'));
      const left = Rect.fromLTWH(0, 72, 80, 80), right = Rect.fromLTWH(240, 72, 80, 80);
      const bar = Rect.fromLTWH(80, 192, 160, 48);
      _control(w, 5, left);
      _control(w, 6, right, flags: 8);
      _control(w, 7, bar, variant: 0x85, color: 0x55ffffff);
      w..children(1, [2, 3, 4])..children(0, [1, 5, 6, 7]);
      await show(tester, w, ratio: ratio);
      Uint8List? before;
      for (final offset in [0.0, 32.5, 80.0, 3.0]) {
        host.scene.nodes[1]!.jumpVertically!(offset);
        host.frame();
        await tester.pumpWidget(view());
        final pixels = await compare(tester, [left, right, bar], 3, ratio: ratio);
        if (before != null) expect(_difference(before, pixels, left, ratio), greaterThan(15));
        before = pixels;
      }
    });
  }

  testWidgets('a later blur includes overlapping glass and intervening paint', (tester) async {
    final w = Writer();
    _control(w, 1, const Rect.fromLTWH(20, 30, 100, 80), variant: 0x82, color: 0xf0000000);
    const above = Rect.fromLTWH(80, 30, 110, 80);
    _control(w, 2, above, variant: 0x82);
    w.node(3, 2, [234, 30, 50, 80], () => w.u32(blue));
    const third = Rect.fromLTWH(224, 30, 72, 80);
    _control(w, 4, third, variant: 0x82);
    w.children(0, [1, 2, 3, 4]);
    await show(tester, w);
    final pixels = await compare(tester, [above, third], 3);
    expect(pixels[4 * (65 * 320 + 90)], lessThan(80));
    expect(pixels[4 * (65 * 320 + 250)], lessThan(80));
  });

  testWidgets('an overflowing foreground prevents sharing between adjacent buttons', (tester) async {
    final w = Writer();
    for (final (i, x) in [(1, 0.0), (2, 240.0)]) {
      w.node(i, 4, [x, 72, 80, 80], () => w.u8(1));
      _control(w, i + 2, const Rect.fromLTWH(0, 0, 80, 80));
    }
    w.node(5, 2, [230, 0, 100, 80], () => w.u32(_black));
    w..children(1, [3, 5])..children(2, [4])..children(0, [1, 2]);
    await show(tester, w);
    final rgba = await compare(tester, [const Rect.fromLTWH(240, 72, 80, 80)], 2);
    expect(rgba[4 * (110 * 320 + 270)], lessThan(150));
  });

  testWidgets('a button label can extend under a later control', (tester) async {
    final w = Writer();
    const second = Rect.fromLTWH(170, 60, 92, 60);
    w.node(1, 4, [0, 60, 100, 60], () => w.u8(1));
    _control(w, 2, const Rect.fromLTWH(0, 0, 90, 60));
    w.node(3, 1, [130, 12, 170, 36], () => w
      ..f32(28)..u16(700)..u8(0)..u8(0)..u8(0)..u32(_black)..i32(0)..u8(0)..f32(0)..f32(0)..string('Label'));
    _control(w, 4, second, variant: 0x82);
    w..children(0, [1, 4])..children(1, [2, 3]);
    await show(tester, w);
    final withLabel = await compare(tester, [second], 2);
    w..op(3, 3)..f32s([10, 12, 80, 36]);
    library.batch(w.batch(minor: 12));
    host.frame();
    await tester.pump();
    final withoutLabel = await compare(tester, [second], 2);
    expect(_difference(withLabel, withoutLabel, second, 1), greaterThan(25));
  });

  testWidgets('a label can move its shadow under a later control', (tester) async {
    final w = Writer();
    const first = Rect.fromLTWH(8, 60, 64, 64), second = Rect.fromLTWH(200, 60, 64, 64);
    w.node(1, 4, [0, 0, 80, 140], () => w.u8(1));
    _control(w, 2, first);
    w.node(3, 0x62, [8, 60, 64, 64], () => w..u32(_black)..f32s([3, 0, 0]));
    w.node(4, 2, [0, 0, 64, 64], () => w.u32(blue));
    _control(w, 5, second);
    w..children(0, [1, 5])..children(1, [2, 3])..children(3, [4]);
    await show(tester, w);
    final before = await compare(tester, [first, second], 2);
    w..op(2, 3)..u8(0x62)..u32(_black)..f32s([3, 192, 0]);
    library.batch(w.batch(minor: 12));
    host.frame();
    await tester.pump();
    final after = await compare(tester, [first, second], 2);
    expect(_difference(before, after, second, 1), greaterThan(60));
  });

  testWidgets('a joined glass outline includes both members behind the next material', (tester) async {
    final w = Writer();
    w.node(1, 2, [0, 0, 164, 240], () => w.u32(_black));
    const left = Rect.fromLTWH(56, 64, 96, 72), right = Rect.fromLTWH(128, 64, 92, 72);
    const top = Rect.fromLTWH(176, 72, 80, 64);
    _control(w, 2, left, color: blue, container: 17);
    _control(w, 3, right, color: blue, container: 17);
    _control(w, 4, top, variant: 0x82);
    w.children(0, [1, 2, 3, 4]);
    await show(tester, w, ratio: 2);
    await compare(tester, [left, right, top], 2, ratio: 2);
  });

  testWidgets('reordering updates the foreground used by a dark control', (tester) async {
    final w = Writer();
    const left = Rect.fromLTWH(12, 52, 56, 68), right = Rect.fromLTWH(220, 52, 56, 68);
    _control(w, 1, left, flags: 8);
    _control(w, 2, right, flags: 8);
    w.node(3, 2, [216, 48, 64, 76], () => w.u32(_black));
    w.children(0, [1, 2, 3]);
    await show(tester, w);
    await compare(tester, [left, right], 2);
    w.children(0, [1, 3, 2]);
    library.batch(w.batch(minor: 12));
    host.frame();
    await tester.pump();
    final under = await compare(tester, [left, right], 2);
    w.children(0, [3, 1, 2]);
    library.batch(w.batch(minor: 12));
    host.frame();
    await tester.pump();
    final first = await compare(tester, [left, right], 2);
    expect(_difference(first, under, right, 1), lessThan(1));
  });

  testWidgets('a moving thumb enters the backdrop, fades there, and can leave it again', (tester) async {
    final w = Writer();
    w.node(1, 10, [0, 0, 320, 240], () => w.scroll([320, 2000]));
    w.node(2, 2, [0, 0, 320, 2000], () => w.u32(_black));
    const area = Rect.fromLTWH(280, 154, 40, 86), thumb = Rect.fromLTWH(310, 202, 10, 28);
    _control(w, 3, area, variant: 0x80);
    w..children(1, [2])..children(0, [1, 3]);
    await show(tester, w, ratio: 2);
    final scroll = host.scene.scrolls.single;
    Future<Uint8List> move(double y) async {
      scroll.jumpVertically!(y);
      host.frame();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(scroll.visibleIndicators, contains(Axis.vertical));
      return compare(tester, [thumb, area], 1, ratio: 2);
    }
    final distant = await move(80);
    final near = await move(1750);
    expect(_difference(near, distant, thumb, 2), greaterThan(5));
    await tester.pump(const Duration(milliseconds: 480));
    await tester.pump(const Duration(milliseconds: 110));
    final fading = await compare(tester, [thumb], 1, ratio: 2);
    expect(_difference(near, fading, thumb, 2), greaterThan(1));
    await tester.pumpAndSettle();
    expect(scroll.visibleIndicators, isEmpty);
    expect(_difference(distant, await _pixels(tester, 2), thumb, 2), lessThan(1));

    await move(1755);
    await move(90);
    final elapsed = stats.recording.elapsedMicroseconds;
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(scroll.visibleIndicators, isEmpty);
    expect(stats.recording.elapsedMicroseconds, elapsed);
  });

  testWidgets('reduced transparency draws an opaque control without a blur', (tester) async {
    final w = Writer();
    const rect = Rect.fromLTWH(40, 20, 120, 120);
    w.node(1, 2, [0, 0, 100, 240], () => w.u32(_black));
    _control(w, 2, rect, flags: 16);
    w.children(0, [1, 2]);
    await show(tester, w);
    expect(stats.controlBlurs, 0);
    final pixels = await compare(tester, [rect], 0);
    final left = pixels[4 * (80 * 320 + 60)], right = pixels[4 * (80 * 320 + 140)];
    expect(left, greaterThan(230));
    expect(left, right);
  });

  testWidgets('a long stack of coincident filters stops replaying nested blurs', (tester) async {
    final w = Writer();
    const rect = Rect.fromLTWH(40, 40, 36, 36);
    final ids = List.generate(32, (i) => i + 1);
    for (final id in ids) {
      _control(w, id, rect, color: id.isOdd ? red : blue);
    }
    w.children(0, ids);
    await show(tester, w);
    expect(stats.controlBlurs, inInclusiveRange(2, 8));
    await compare(tester, [rect], ids.length, liveFilters: ids.length - stats.controlBlurs);
    expect(host.scene.reports, isEmpty);
  });

  testWidgets('a wide window draws two clipped controls without creating images', (tester) async {
    final onCreate = ui.Image.onCreate;
    var created = 0;
    ui.Image.onCreate = (image) {
      created++;
      onCreate?.call(image);
    };
    addTearDown(() => ui.Image.onCreate = onCreate);
    final w = Writer();
    _control(w, 1, const Rect.fromLTWH(0, 0, 48, 48));
    _control(w, 2, const Rect.fromLTWH(2352, 0, 48, 48));
    w.children(0, [1, 2]);
    await show(tester, w);
    tester.view.physicalSize = const Size(2400, 600);
    await tester.pumpWidget(view());
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    expect(stats.controlBlurs, 2);
    expect(created, 0);
  });

  testWidgets('a sheet samples controls below it and releases the retained image on dismissal', (tester) async {
    final w = Writer();
    w.node(1, 2, [0, 0, 320, 240], () => w.u32(_black));
    _control(w, 2, const Rect.fromLTWH(20, 40, 98, 88));
    w.node(3, 0x96, [0, 0, 320, 240], () => w.f32s([200, 18, 18]));
    w.children(0, [1, 2, 3]);
    await show(tester, w);
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    expect(stats.glassBytes, 160 * 120 * 4);
    expect(stats.liveBlurs, 0);
    const center = 4 * (84 * 320 + 68);
    final initial = await compare(tester, [const Rect.fromLTWH(56, 68, 30, 28)], 2);
    expect(initial[center], inInclusiveRange(85, 135));
    w..op(2, 1)..u8(2)..u32(_white);
    library.batch(w.batch(minor: 12));
    host.frame();
    await tester.pump();
    expect((await _pixels(tester, 1))[center], greaterThan(240));
    w..children(0, [1, 2])..op(5, 3);
    library.batch(w.batch(minor: 12));
    host.frame();
    await tester.pump();
    expect(stats.glassBytes, 0);
    expect(host.debugMetrics.images, 0);
  });

  testWidgets('a scaled Flutter parent uses live glass', (tester) async {
    final w = Writer();
    _control(w, 1, const Rect.fromLTWH(0, 0, 48, 48));
    w.children(0, [1]);
    await show(tester, w);
    await tester.pumpWidget(Transform.scale(scale: 1.5, child: view()));
    expect(tester.layers.whereType<BackdropFilterLayer>(), hasLength(1));
  });

  void field(Writer w, int id) {
    w.node(id, 3, [0, 12, 160, 44], () => w
      ..u8(1)..string('Input')..i32(0)..i32(0)..string('')
      ..f32(16)..u16(400)..u8(0)..u8(0)..u8(0)..u32(_black)
      ..u8(1)..u8(0)..u8(0)..u8(0));
  }

  testWidgets('an editor ends replay until the next complete recording', (tester) async {
    final w = Writer();
    const left = Rect.fromLTWH(6, 16, 96, 56), right = Rect.fromLTWH(204, 16, 96, 56);
    _control(w, 1, right);
    field(w, 2);
    _control(w, 3, left);
    w.children(0, [1, 2, 3]);
    await show(tester, w);
    expect(stats.controlBlurs, 1);
    await compare(tester, [left, right], 2, liveFilters: 1);
    w..children(0, [1, 3])..op(5, 2);
    library.batch(w.batch(minor: 12));
    host.frame();
    await tester.pump();
    expect(stats.controlBlurs, 2);
    await compare(tester, [left, right], 2);
  });

  for (final source in ['editor', 'texture', 'transform']) {
    testWidgets('$source keeps a live filter and all dependent backdrops live', (tester) async {
      final w = Writer();
      const frame = [0.0, 12.0, 160.0, 44.0];
      switch (source) {
        case 'editor':
          field(w, 1);
        case 'texture':
          const capture = MethodChannel('dev.swift_host/capture');
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(capture, (_) async => [160, 44, 0]);
          addTearDown(() => messenger.setMockMethodCallHandler(capture, null));
          w.node(1, 0x79, frame, () => w..i32(1)..u8(1));
        case 'transform':
          w.node(1, 0, frame, () {});
      }
      _control(w, 2, const Rect.fromLTWH(20, 20, 80, 56));
      _control(w, 3, const Rect.fromLTWH(60, 32, 80, 56));
      if (source == 'transform') w..op(6, 2)..f32s([1, 1, 1, .5, .5, 0, 0, 12]);
      w.children(0, [1, 2, 3]);
      await show(tester, w);
      expect(tester.layers.whereType<BackdropFilterLayer>(), hasLength(2));
      expect(stats.controlBlurs, 0);
      if (source == 'editor') {
        await compare(tester, [const Rect.fromLTWH(20, 20, 120, 68)], 2, liveFilters: 2);
      }
    });
  }
}
