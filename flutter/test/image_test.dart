import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/image.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

/// Files in memory.
class _Files extends CachingAssetBundle {
  _Files(this.files);
  final Map<String, Uint8List> files;

  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(files[key] ?? (throw StateError('no file $key')));
}

/// The left half in one colour, the right half in another.
Future<Uint8List> _png(int width, int height, int left, int right) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawRect(ui.Rect.fromLTWH(0, 0, width / 2, height.toDouble()), ui.Paint()..color = ui.Color(left))
    ..drawRect(ui.Rect.fromLTWH(width / 2, 0, width / 2, height.toDouble()), ui.Paint()..color = ui.Color(right));
  final image = await recorder.endRecording().toImage(width, height);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

const green = 0xFF00FF00;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a symbol', () {
    setUpAll(() async {
      final font = File('fonts/MaterialSymbolsOutlined.ttf').readAsBytesSync();
      await (FontLoader(WireSymbol.fontFamily)..addFont(Future.value(ByteData.sublistView(font)))).load();
    });

    Scene symbol(String glyph, {
      bool isFilled = false, bool isResizable = false, bool mirror = false,
      double size = 80, List<double> frame = const [10, 10, 80, 80], List<double>? metrics,
    }) {
      final writer = Writer();
      writer.node(1, 9, frame, () {
        writer
          ..string(glyph)
          ..u8(isFilled ? 1 : 0)
          ..u16(metrics == null ? 400 : 0x8000 | 400)
          ..f32(size)
          ..u8(isResizable ? 1 : 0)
          ..u32(red);
        if (metrics != null) {
          writer
            ..f32s(metrics)
            ..u8(mirror ? 1 : 0);
        }
      });
      writer.children(0, [1]);
      final scene = Scene()..apply(writer.batch());
      addTearDown(scene.dispose);
      return scene;
    }

    /// What is painted of the scene of 100 x 100.
    ui.Rect painted(int Function(int, int) at) {
      ui.Rect? result;
      for (var y = 0; y < 100; y++) {
        for (var x = 0; x < 100; x++) {
          if (at(x, y) >>> 24 < 128) continue;
          final pixel = ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1);
          result = result?.expandToInclude(pixel) ?? pixel;
        }
      }
      return result ?? ui.Rect.zero;
    }

    test('is one glyph as large as its size, in the middle of its node', () async {
      final scene = symbol('star'), area = painted(await pixels(scene));
      expect(scene.nodes[1]!.symbol!.paragraph.longestLine, moreOrLessEquals(80, epsilon: 0.5));
      expect(area.center.dx, moreOrLessEquals(50, epsilon: 2));
      expect(area.width, inInclusiveRange(50, 80));
      expect(area.height, inInclusiveRange(50, 80));
    });

    test('is filled only if Swift says so', () async {
      expect((await pixels(symbol('star')))(50, 52), clear);
      expect((await pixels(symbol('star', isFilled: true)))(50, 52), red);
    });

    // UIImage, iOS 27.3 at 3x, 17 pt regular. Target the ink, including its asymmetric insets.
    test('a measured chevron follows the ink centre and mirrors about its box', () async {
      Future<ui.Rect> area(bool mirror) async {
        final scene = symbol('chevron_right', size: 20.4, mirror: mirror,
          frame: [10, 5, 38 / 3, 52 / 3], metrics: [38 / 3, 52 / 3, 44 / 3, mirror ? 1.0 : 10 / 3, 4 / 3, 25 / 3, 44 / 3])
          ..pixelRatio = 3;
        final glyph = scene.nodes[1]!.symbol!;
        expect(glyph.box.width, closeTo(38 / 3, 0.001));
        expect(glyph.baseline, closeTo(44 / 3, 0.001));
        final at = await pixels(scene, scale: 3), result = painted(at);
        final tip = [for (var x = 0; x < 100; x++) if (at(x, 41) >>> 24 >= 128) x];
        expect(tip, isNotEmpty);
        expect(mirror ? tip.last : tip.first, mirror ? lessThan(result.center.dx) : greaterThan(result.center.dx));
        return result;
      }

      final right = await area(false), left = await area(true);
      expect(right.center.dx, closeTo(52.5, 1));
      expect(left.center.dx, closeTo(45.5, 1));
      expect(right.center.dy, closeTo(41, 2));
      expect(right.width, closeTo(25, 2));
      expect(right.height, inInclusiveRange(37, 45));
    });

    test('fitting a plus keeps its stroke, and a resizable one takes the shape of its node', () async {
      const metrics = [18.0, 50 / 3, 43 / 3, 2.0, 4 / 3, 41 / 3, 14.0];
      Future<double> stroke(List<double>? data) async {
        final scene = symbol('add', size: 20.4, frame: [6, 6, 18, 50 / 3], metrics: data)..pixelRatio = 3;
        final at = await pixels(scene, scale: 3);
        return [for (var y = 0; y < 100; y++) at(35, y) >>> 24].reduce((a, b) => a + b) / 255;
      }

      final original = await stroke(null);
      expect(original, closeTo(5.1, 1));
      expect(await stroke(metrics), closeTo(original, 0.7));
      // For a resizable symbol Swift sends the ink as the box.
      const ink = [41 / 3, 14.0, 14.0, 0.0, 0.0, 41 / 3, 14.0];
      final resized = symbol('add', size: 20.4, isResizable: true, frame: [0, 30, 100, 40], metrics: ink);
      final area = painted(await pixels(resized));
      final paragraph = resized.nodes[1]!.symbol!.paragraph;
      await pixels(resized);
      expect(resized.nodes[1]!.symbol!.paragraph, same(paragraph));
      expect(area.height, closeTo(39, 2));
      expect(area.width, closeTo(99, 2));
      expect(area.center.dx, closeTo(50, 1));
    });

    test('that is resizable takes the shape of its node', () async {
      final area = painted(await pixels(symbol('crop_square', isResizable: true, size: 20, frame: [0, 30, 100, 40])));
      expect(area.width, inInclusiveRange(60, 100));
      expect(area.height, inInclusiveRange(24, 40));
      expect(area.center.dy, moreOrLessEquals(50, epsilon: 2));
    });
  });

  group('a picture', () {
    late _Files files;
    setUp(() async {
      files = _Files({
        'pictures/index.json': utf8.encode(jsonEncode({
          'version': 1,
          'images': {
            'flag': {'width': 20, 'height': 10, 'template': false, 'files': {'3': 'flag@3x.png', '1': 'flag@1x.png'}},
          },
        })),
        'pictures/flag@1x.png': await _png(20, 10, red, blue),
        'pictures/flag@3x.png': await _png(60, 30, green, clear),
      });
    });

    void write(Writer writer, String name, {int? tint}) {
      writer
        ..string(name)
        ..u8(tint == null ? 0 : 1);
      if (tint != null) writer.u32(tint);
    }

    /// A scene that shows the picture, when its file is there.
    Future<Scene> shown({double pixelRatio = 1, int? tint}) async {
      final scene = Scene(images: await ImageCatalog.load(folder: 'pictures', bundle: files))..pixelRatio = pixelRatio;
      addTearDown(scene.dispose);
      final writer = Writer();
      writer
        ..node(1, 8, [0, 0, 100, 50], () => write(writer, 'flag', tint: tint))
        ..children(0, [1]);
      await _loaded(scene, () => scene.apply(writer.batch()));
      return scene;
    }

    test('fills its node', () async {
      final at = await pixels(await shown());
      expect(at(10, 25), red);
      expect(at(90, 25), blue);
      expect(at(50, 60), clear);
    });

    test('a resizable picture starts on a whole pixel at a half-pixel origin', () async {
      final scene = await shown(pixelRatio: 3);
      final writer = Writer()
        ..op(3, 1)
        ..f32s([5.5, 5.5, 20, 10]);
      scene.apply(writer.batch());
      final at = await pixels(scene, scale: 3);
      expect(at(16, 22), clear);
      expect(at(17, 22), green);
      expect(at(22, 16), clear);
      expect(at(22, 17), green);
    });

    test('comes from the file for the screen, also when that changes', () async {
      final scene = await shown(pixelRatio: 2);
      expect((await pixels(scene))(10, 25), green);
      await _loaded(scene, () => scene.pixelRatio = 1);
      expect((await pixels(scene))(10, 25), red);
      await _loaded(scene, () => scene.pixelRatio = 4);
      expect((await pixels(scene))(10, 25), green, reason: 'the largest there is');
    });

    test('takes a colour, keeps its opacity, and is not loaded again for another colour', () async {
      final scene = await shown(pixelRatio: 3, tint: blue), file = scene.nodes[1]!.shownImage;
      var at = await pixels(scene);
      expect(at(10, 25), blue);
      expect(at(90, 25), clear);
      final writer = Writer()
        ..op(2, 1)
        ..u8(8);
      write(writer, 'flag', tint: red);
      scene.apply(writer.batch());
      expect(scene.nodes[1]!.shownImage, same(file));
      at = await pixels(scene);
      expect(at(10, 25), red);
    });

    test('goes away with the kind of its node', () async {
      final scene = await shown();
      scene.apply((Writer()
            ..op(2, 1)
            ..u8(0))
          .batch());
      expect(scene.nodes[1]!.shownImage, isNull);
      expect((await pixels(scene))(10, 25), clear);
    });

    test('list of another version is refused', () async {
      files.files['pictures/index.json'] = utf8.encode('{"version":2,"images":{}}');
      await expectLater(ImageCatalog.load(folder: 'pictures', bundle: files), throwsFormatException);
    });
  });
}

/// Until the picture that `change` asks for has been loaded.
Future<void> _loaded(Scene scene, void Function() change) async {
  final done = Completer<void>();
  void listener() {
    if (!done.isCompleted) done.complete();
  }

  scene.loadedImages.addListener(listener);
  change();
  await done.future.timeout(const Duration(seconds: 10));
  scene.loadedImages.removeListener(listener);
}
