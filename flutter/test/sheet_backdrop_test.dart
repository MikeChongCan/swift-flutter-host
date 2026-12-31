import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show BackdropFilterLayer, RenderRepaintBoundary;
import 'package:flutter/services.dart' show CachingAssetBundle, FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart' show WireFont;
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

const _size = Size(360, 360);
const _black = 0xFF000000, _white = 0xFFFFFFFF;

class _MemoryFiles extends CachingAssetBundle {
  _MemoryFiles(this.files);

  final Map<String, Uint8List> files;

  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(files[key] ?? (throw StateError('no file $key')));
}

Future<Uint8List> _splitPng() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawRect(const ui.Rect.fromLTWH(0, 0, 50, 80), ui.Paint()..color = const ui.Color(red))
    ..drawRect(const ui.Rect.fromLTWH(50, 0, 50, 80), ui.Paint()..color = const ui.Color(blue));
  final picture = recorder.endRecording();
  final image = await picture.toImage(100, 80);
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  image.dispose();
  picture.dispose();
  return Uint8List.fromList(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
}

void _text(Writer writer, int id, List<double> frame, String value) {
  writer.node(id, 1, frame, () {
    writer
      ..f32(24)
      ..u16(700)
      ..u8(0)
      ..u8(0)
      ..u8(0)
      ..u32(_black)
      ..i32(0)
      ..u8(0)
      ..f32(0)
      ..f32(0)
      ..string(value);
  });
}

void _filledShape(Writer writer, int id, List<double> frame, double width, double height, int color) {
  writer.node(id, 5, frame, () {
    writer
      ..rectangle(0, 0, width, height)
      ..f32s([width, height])
      ..color(color)
      ..color(null)
      ..line(0);
  });
}

/// Read the composited result, including any live filter layers.
Future<int Function(int x, int y)> _pixels(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('scene')));
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final width = image.width;
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    image.dispose();
    return (int x, int y) => bytes.getUint32(4 * (y * width + x));
  }))!;
}

int _red(int pixel) => pixel >> 24 & 255;
int _green(int pixel) => pixel >> 16 & 255;
int _blue(int pixel) => pixel >> 8 & 255;

int _difference(int Function(int, int) a, int Function(int, int) b, Rect area) {
  var result = 0;
  for (var y = area.top.toInt(); y < area.bottom.toInt(); y++) {
    for (var x = area.left.toInt(); x < area.right.toInt(); x++) {
      final first = a(x, y), second = b(x, y);
      for (final shift in [24, 16, 8, 0]) {
        result += ((first >> shift & 255) - (second >> shift & 255)).abs();
      }
    }
  }
  return result;
}

Future<void> _loadFont() async {
  final font = File('fonts/HostUISans.ttf').readAsBytesSync();
  await (FontLoader(WireFont.systemSansFamily)..addFont(Future.value(ByteData.sublistView(font)))).load();
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  setUpAll(_loadFont);

  late FakeLibrary library;
  late SwiftHost host;

  Widget view({bool external = false}) => Directionality(
    textDirection: TextDirection.ltr,
    child: RepaintBoundary(
      key: const ValueKey('scene'),
      child: ColoredBox(
        color: const Color(_white),
        child: SwiftView(host, background: external ? null : const Color(_white)),
      ),
    ),
  );

  Future<void> show(WidgetTester tester, Writer writer, {ImageCatalog images = ImageCatalog.empty}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = _size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    library = FakeLibrary(writer.batch(minor: 3));
    host = SwiftHost.attach(library, images: images);
    addTearDown(host.close);
    await tester.pumpWidget(view());
    await tester.pump();
  }

  Future<void> update(WidgetTester tester, Writer writer) async {
    library.batch(writer.batch(minor: 3));
    host.frame();
    await tester.pump();
  }

  testWidgets('frame counters distinguish cached text, retained glass and live blur', (tester) async {
    final writer = Writer();
    _text(writer, 1, [20, 20, 160, 50], 'Hello');
    writer.children(0, [1]);
    await show(tester, writer);
    final scene = host.scene;
    final stats = scene.profile = SceneProfile();
    expect(scene.dataImageBytes, 0);
    expect(scene.shaderRequests, 0);
    _text(writer, 2, [20, 70, 160, 50], 'World');
    writer
      ..node(3, 0x96, [0, 0, 360, 240], () => writer.f32s([200, 18, 18]))
      ..children(0, [1, 2, 3]);
    await update(tester, writer);
    expect(stats.paragraphs, 1);
    expect(scene.nodes[2]!.paragraph, isNotNull);
    expect(stats.paragraphs, 1);
    expect(stats.glassBytes, 180 * 180 * 4);
    expect(host.debugMetrics.images, 1);
    expect(stats.liveBlurs, 0);
    await tester.pumpWidget(view(external: true));
    expect(stats.liveBlurs, greaterThan(0));
    expect(stats.glassBytes, 0);
    expect(host.debugMetrics.images, 0);
    expect(stats.recording.isRunning || stats.layout.isRunning, isFalse);
  });

  testWidgets('glass blurs real text, a loaded image, a shape, and dimmed content', (tester) async {
    final assets = _MemoryFiles({'split.png': (await tester.runAsync(_splitPng))!});
    await tester.runAsync(() async {
      final loaded = Completer<void>();
      final stream = ExactAssetImage('split.png', bundle: assets).resolve(ImageConfiguration.empty);
      final listener = ImageStreamListener((info, _) {
        info.dispose();
        loaded.complete();
      }, onError: loaded.completeError);
      stream.addListener(listener);
      try {
        await loaded.future.timeout(const Duration(seconds: 10));
      } finally {
        stream.removeListener(listener);
      }
    });
    final catalog = ImageCatalog({
      'split': CatalogImage(size: const Size(100, 80), isTemplate: false, files: const [(1.0, 'split.png')]),
    }, bundle: assets);
    final writer = Writer();
    _text(writer, 1, [20, 20, 160, 50], 'REAL TEXT');
    writer.node(
      2,
      8,
      [220, 20, 100, 80],
      () => writer
        ..string('split')
        ..u8(0),
    );
    writer.node(3, 6, [20, 120, 150, 80], () => writer.f32(0.5));
    _filledShape(writer, 4, [0, 0, 150, 80], 150, 80, red);
    writer
      ..children(3, [4])
      ..children(0, [1, 2, 3]);
    await show(tester, writer, images: catalog);

    final clear = await _pixels(tester);
    var ink = 0;
    for (var y = 20; y < 70; y++) {
      for (var x = 20; x < 180; x++) {
        if (_red(clear(x, y)) < 128 && _green(clear(x, y)) < 128 && _blue(clear(x, y)) < 128) ink++;
      }
    }
    expect(ink, greaterThan(50), reason: 'the source includes painted glyphs');
    expect(clear(265, 60), 0xFF0000FF, reason: 'the loaded asset has a red half');
    expect(_green(clear(100, 160)), inInclusiveRange(115, 145), reason: 'the shape is dimmed over white');

    writer
      ..node(5, 0x96, [0, 0, 360, 240], () => writer.f32s([200, 18, 18]))
      ..children(0, [1, 2, 3, 5]);
    await update(tester, writer);
    final glass = await _pixels(tester);

    expect(_difference(clear, glass, const Rect.fromLTWH(20, 20, 160, 50)), greaterThan(1000), reason: 'glass filters the actual text');
    expect(_red(glass(265, 60)), lessThan(250));
    expect(_blue(glass(265, 60)), greaterThan(5), reason: 'glass mixes pixels from both halves of the loaded image');
    expect(_green(glass(100, 160)), inInclusiveRange(110, 150), reason: 'the filtered shape keeps its half-opacity dimming');
    expect(_green(glass(19, 160)), lessThan(240), reason: 'the shape edge contributes to the blurred backdrop');

    // The same white surface outside the host forces a full-resolution
    // backdrop. Compare each region independently, away from the shadow.
    await tester.pumpWidget(view(external: true));
    expect(tester.layers.whereType<BackdropFilterLayer>(), hasLength(1));
    final reference = await _pixels(tester);
    for (final area in const [Rect.fromLTWH(20, 20, 160, 50), Rect.fromLTWH(220, 20, 100, 80), Rect.fromLTWH(20, 120, 150, 80)]) {
      final mean = _difference(glass, reference, area) / (3 * area.width * area.height);
      expect(mean, lessThan(2), reason: 'mean RGB error over $area');
    }
  });

  testWidgets('glass pixels follow a list as it scrolls underneath the sheet', (tester) async {
    final writer = Writer();
    writer.node(1, 10, [0, 0, 360, 360], () => writer.scroll([360, 1200], flags: 0x3A, request: 1, offset: [0, 60]));
    const rows = [red, 0xFF00FF00, blue, 0xFFFFFF00, 0xFFFF00FF];
    for (var index = 0; index < 20; index++) {
      writer.node(index + 2, 2, [0, index * 60, 360, 60], () => writer.u32(rows[index % rows.length]));
    }
    writer.node(22, 0x96, [0, 80, 360, 280], () => writer.f32s([200, 18, 18]));
    writer
      ..children(1, List.generate(20, (index) => index + 2))
      ..children(0, [1, 22]);
    await show(tester, writer);
    expect(host.scene.nodes[1]!.scrollOffset.dy, 60);
    final before = await _pixels(tester);

    await tester.timedDragFrom(const Offset(180, 50), const Offset(0, -70), const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 16));
    host.frame();
    await tester.pump();
    expect(host.scene.nodes[1]!.scrollOffset.dy, greaterThan(70));

    expect(tester.layers.whereType<BackdropFilterLayer>(), hasLength(1));
    final after = await _pixels(tester);
    expect(before(180, 160), isNot(after(180, 160)));
    expect(_difference(before, after, const Rect.fromLTWH(30, 100, 300, 240)), greaterThan(1000));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    final cached = await _pixels(tester);
    final offset = host.scene.nodes[1]!.scrollOffset.dy;
    writer
      ..op(2, 1)
      ..u8(10)
      ..scroll([360, 1200], flags: 0x32, request: 2, offset: [0, offset + 50]);
    await update(tester, writer);
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    expect((await _pixels(tester))(180, 160), isNot(cached(180, 160)));
  });

  testWidgets('two stacked glass sheets blur a dark scene in order', (tester) async {
    final writer = Writer();
    writer.node(1, 2, [150, 0, 60, 360], () => writer.u32(_white));
    writer
      ..children(0, [1])
      ..op(0x9c, 0)
      ..u8(2);
    await show(tester, writer);
    final dark = await _pixels(tester);
    expect(dark(30, 180), 0x000000FF, reason: 'SwiftView uses its dark window background');
    expect(dark(180, 180), 0xFFFFFFFF, reason: 'the scene retains its bright content over the dark background');

    writer
      ..node(2, 0x96, [0, 0, 360, 360], () => writer.f32s([200, 18, 18]))
      ..children(0, [1, 2]);
    await update(tester, writer);
    final first = await _pixels(tester);
    expect(first(30, 180), 0x000000FF);
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);

    writer
      ..node(3, 0x96, [60, 40, 240, 280], () => writer.f32s([200, 18, 18]))
      ..children(0, [1, 2, 3]);
    await update(tester, writer);
    final stacked = await _pixels(tester);
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    expect(_difference(first, stacked, const Rect.fromLTWH(120, 120, 60, 120)), greaterThan(1000));
  });
}
