import 'dart:io';
import 'dart:math';
import 'dart:ui' show Color, Path, Rect;

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

void main() {
  Uint8List twoButtons(Writer writer) {
    for (final id in [1, 2]) {
      writer
        ..op(1, id)
        ..op(2, id)
        ..u8(4)
        ..u8(1)
        ..op(3, id);
      for (final value in [10.0 * id, 0.0, 50.0, 40.0]) {
        writer.f32(value);
      }
    }
    writer
      ..op(4, 0)
      ..i32(2)
      ..i32(1)
      ..i32(2);
    return writer.batch();
  }

  test('several batches in one record are applied in order', () {
    final writer = Writer(), scene = Scene();
    final first = twoButtons(writer);
    writer
      ..op(5, 1)
      ..op(4, 0)
      ..i32(1)
      ..i32(2);
    scene.apply(Uint8List.fromList([...first, ...writer.batch()]));
    expect(scene.nodes.keys, [0, 2]);
    expect(scene.root.children.single.id, 2);
  });

  test('the front node gets the tap', () {
    final scene = Scene()..apply(twoButtons(Writer()));
    expect(scene.buttonAt(const Offset(30, 10))?.id, 2);
    expect(scene.buttonAt(const Offset(12, 10))?.id, 1);
    expect(scene.buttonAt(const Offset(200, 10)), isNull);
  });

  test('a clipped or untouchable label leaves its outer control tappable', () {
    final scene = Scene();
    final writer = Writer();
    writer
      ..node(1, 4, [0, 0, 44, 44], () => writer.u8(1))
      ..node(2, 7, [8, 8, 28, 28], () => writer.rectangle(0, 0, 28, 28))
      ..node(3, 13, [0, 50, 44, 44], () => writer.u8(4))
      ..node(4, 11, [0, 0, 44, 44], () {})
      ..children(1, [2])
      ..children(3, [4])
      ..children(0, [1, 3]);
    scene.apply(writer.batch());
    scene.nodes[2]!.clip = Path()..addOval(const Rect.fromLTWH(0, 0, 28, 28));
    expect(scene.buttonAt(const Offset(9, 9))?.id, 1);
    expect(scene.gesturesAt(const Offset(22, 72)).single.id, 3);
    expect(scene.buttonAt(const Offset(45, 22)), isNull);
  });

  test('an explicit content shape still restricts the wrapped control', () {
    final writer = Writer();
    writer
      ..node(1, 4, [0, 0, 44, 44], () => writer.u8(1))
      ..node(2, 12, [8, 8, 28, 28], () {
        writer.rectangle(0, 0, 28, 28);
        writer.u8(0);
      })
      ..children(1, [2])
      ..children(0, [1]);
    final scene = Scene()..apply(writer.batch());
    expect(scene.buttonAt(const Offset(4, 4)), isNull);
    expect(scene.buttonAt(const Offset(22, 22))?.id, 1);
  });

  test('transformed content shapes extend buttons and gestures past their layout frames', () {
    for (final kind in [4, 0x90]) {
      final w = Writer();
      const frame = [0.0, 0.0, 100.0, 100.0];
      w
        ..node(1, kind, frame, () {
          w.u8(kind == 4 ? 1 : 8);
          if (kind == 0x90) w.f32s([-1, -1, 10]);
        })
        ..node(2, 0x60, frame, () => w.f32s([0, 0, 2, 2, 0, .5, .5]))
        ..node(3, 12, frame, () {
          w.rectangle(0, 0, 100, 100);
          w.u8(0);
        })
        ..children(0, [1])
        ..children(1, [2])
        ..children(2, [3]);
      final scene = Scene()..apply(w.batch(minor: 2));
      scene.nodes[3]!.hitPath = Path()..addOval(const Rect.fromLTWH(0, 0, 100, 100));
      bool hits(Offset point) => kind == 4 ? scene.buttonAt(point)?.id == 1 : scene.gesturesAt(point).any((node) => node.id == 1);
      expect(hits(const Offset(140, 50)), isTrue);
      expect(hits(const Offset(140, 0)), isFalse);
      scene.apply((Writer()..op(2, 2)..u8(0x61)..f32s([1, 0, 0, 0, 1, 0, 90, 0, 1])).batch(minor: 2));
      expect(hits(const Offset(140, 50)), isTrue);
      expect(hits(const Offset(10, 50)), isFalse);
      scene.apply((Writer()..op(2, 2)..u8(0x60)..f32s([0, 0, 1, 1, 45, .5, .5])).batch(minor: 2));
      scene.nodes[3]!.hitPath = Path()..addRect(const Rect.fromLTWH(0, 0, 100, 100));
      expect(hits(const Offset(110, 50)), isTrue);
      expect(hits(const Offset(110, 70)), isFalse);
    }
  });

  test('empty modal space blocks the page but keeps the sheet interactive', () {
    final writer = Writer();
    writer
      ..node(1, 10, [0, 0, 100, 100], () => writer.scroll([100, 200]))
      ..node(2, 13, [0, 0, 100, 100], () => writer.u8(40))
      ..node(3, 0, [0, 0, 100, 100], () {})
      ..op(8, 3)
      ..u8(0)
      ..i32(0)
      ..i32(1 << 14)
      ..i32(0)
      ..u8(0)
      ..u8(0)
      ..u8(0)
      ..f32(0)
      ..i32(0)
      ..node(4, 10, [0, 50, 100, 50], () => writer.scroll([100, 200]))
      ..node(5, 13, [0, 0, 100, 50], () => writer.u8(4))
      ..children(1, [2])
      ..children(3, [4])
      ..children(4, [5])
      ..children(0, [1, 3]);
    final scene = Scene()..apply(writer.batch());
    const empty = Offset(20, 20), inside = Offset(20, 70);
    expect(scene.scrollsAt(empty), isEmpty);
    expect(scene.gesturesAt(empty), isEmpty);
    expect(scene.scrollsAt(inside).single.id, 4);
    expect(scene.gesturesAt(inside).single.id, 5);
    expect(scene.openRowAt(empty), isNull);
    expect(scene.openRowAt(inside), isNull);
    scene.apply((Writer()..op(2, 5)..u8(13)..u8(40)).batch());
    expect(scene.openRowAt(inside)?.id, 5);
    expect(scene.openRowAt(empty)?.id, 5);
    scene.apply((Writer()..children(0, [1])).batch());
    expect(scene.openRowAt(inside)?.id, 2);
    expect(scene.scrollsAt(empty).single.id, 1);
    expect(scene.gesturesAt(empty).single.id, 2);
  });

  test('an overlay takes its own taps while other taps still close the row', () {
    final writer = Writer();
    writer
      ..node(1, 10, [0, 0, 100, 100], () => writer.scroll([100, 200]))
      ..node(2, 13, [0, 0, 100, 40], () => writer.u8(40))
      ..node(3, 4, [0, 0, 50, 50], () => writer.u8(1))
      ..node(4, 13, [0, 40, 100, 40], () => writer.u8(32))
      ..children(1, [2, 4])
      ..children(0, [1, 3]);
    final scene = Scene()..apply(writer.batch());
    expect(scene.openRowAt(const Offset(10, 10)), isNull);
    expect(scene.openRowAt(const Offset(10, 45)), isNull);
    expect(scene.openRowAt(const Offset(80, 10))?.id, 2);
    expect(scene.openRowAt(const Offset(80, 60))?.id, 2);
    expect(scene.openRowAt(const Offset(110, 60))?.id, 2);
  });

  test('a translucent scrim blends over the page color at the status bar', () {
    final writer = Writer();
    writer
      ..node(1, 2, [0, 0, 100, 100], () => writer.u32(0xFF000000))
      ..node(2, 6, [0, 0, 100, 100], () => writer.f32(0.3))
      ..node(3, 2, [0, 0, 100, 100], () => writer.u32(0xFF000000))
      ..children(2, [3])
      ..children(0, [1, 2]);
    final scene = Scene()..apply(writer.batch());
    expect(scene.barColorAt(const Offset(50, 10)), const Color(0xFF000000));
    scene.apply((Writer()..children(0, [2])).batch());
    expect(scene.barColorAt(const Offset(50, 10))!.a, closeTo(0.3, 0.001));
  });

  test('the status bar samples the filled path of a header', () async {
    final writer = Writer();
    writer
      ..node(1, 2, [0, 0, 100, 100], () => writer.u32(blue))
      ..node(2, 5, [0, 0, 100, 40], () {
        writer
          ..rectangle(10, 0, 40, 20)
          ..f32s([50, 20])
          ..color(0x80FF0000)
          ..color(null)
          ..line(0);
      })
      ..children(0, [1, 2]);
    final scene = Scene()..apply(writer.batch());
    final painted = await pixels(scene);
    expect(scene.barColorAt(const Offset(50, 10))!.toARGB32(), near(painted(50, 10)));
    expect(scene.barColorAt(const Offset(5, 10))!.toARGB32(), blue);
  });

  test('a turned and scaled button gets the tap where it is painted', () {
    final writer = Writer(), scene = Scene();
    scene.apply(twoButtons(writer));
    // Button 1 is 50 x 40 at 10, 0. Turned by 90 degrees about its middle (35, 20) and twice as large, it covers -5...75 by -30...70.
    void present(double opacity) {
      writer.op(6, 1);
      for (final value in [opacity, 2.0, 2.0, 0.5, 0.5, 0.0, 0.0, 90.0]) {
        writer.f32(value);
      }
      scene.apply(writer.batch());
    }

    present(1);
    expect(scene.buttonAt(const Offset(-3, 60))?.id, 1);
    expect(scene.buttonAt(const Offset(-8, 20)), isNull);
    present(0);
    expect(scene.buttonAt(const Offset(-3, 60)), isNull);
  });

  test('the way of a node to the scene is the one of the painter, from the root on', () {
    final writer = Writer(), scene = Scene();
    scene.apply(twoButtons(writer));
    writer.op(3, 0);
    for (final value in [5.0, 7.0, 300.0, 300.0]) {
      writer.f32(value);
    }
    writer.op(6, 1);
    // Turned by 90 degrees about its middle (25, 20) and twice as large, moved by 1, 2.
    for (final value in [0.5, 2.0, 2.0, 0.5, 0.5, 1.0, 2.0, 90.0]) {
      writer.f32(value);
    }
    scene.apply(writer.batch());
    final node = scene.nodes[1]!, corner = MatrixUtils.transformPoint(node.toScene, Offset.zero);
    // 5 + 10 + 1 + 25 + 40, 7 + 0 + 2 + 20 - 50
    expect(corner, within(distance: 0.001, from: const Offset(81, -21)));
    expect(node.visibleOpacity, 0.5);
    expect(MatrixUtils.transformPoint(scene.root.toScene, Offset.zero), const Offset(5, 7));
  });

  test('another major version, a wrong length and an unknown node are errors', () {
    expect(() => Scene().apply(twoButtons(Writer())..[4] = 1), throwsFormatException);
    expect(() => Scene().apply(twoButtons(Writer())..[16] += 1), throwsFormatException);
    final writer = Writer()..op(3, 9);
    for (var i = 0; i < 4; i++) {
      writer.f32(0);
    }
    expect(() => Scene().apply(writer.batch()), throwsFormatException);
  });

  testWidgets('changing content releases old resources and button state', (tester) async {
    final w = Writer();
    const frame = [0.0, 0.0, 100.0, 50.0];
    w
      ..node(1, 4, frame, () => w.u8(6))
      ..node(2, 9, frame, () {
        w..string('star')..u8(0)..u16(400)..f32(16)..u8(0)..u32(red);
      })
      ..node(3, 1, frame, () {
        w..f32(16)..u16(400)..u8(0)..u8(0)..u8(0)..u32(red)..i32(0)..u8(0)..f32s([0, 0])..string('Hi');
      })
      ..children(0, [1, 2, 3]);
    final scene = Scene()..apply(w.batch());
    expect(scene.nodes[3]!.paragraph, isNotNull);
    for (final id in [1, 2, 3]) {
      w..op(2, id)..u8(0);
    }
    scene.apply(w.batch());
    final old = scene.nodes[1]!;
    expect((old.isEnabled, old.hearsPress, old.heldOpacity, scene.nodes[2]!.symbol, scene.nodes[3]!.paragraph),
        (true, false, 1.0, null, null));
  });

  testWidgets('a text is painted with the lines that were measured', (tester) async {
    // The font of tests has only whole widths.
    final font = File('${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts/Roboto-Regular.ttf');
    await tester.runAsync(() => (FontLoader('monospace')..addFont(font.readAsBytes().then(ByteData.sublistView))).load());
    const words = ['a', 'to', 'the', 'with', 'longer', 'illustrate', 'wrapping,', 'i', 'W.', 'MMM', 'ffi', '1234'];
    final random = Random(1);
    var otherLines = 0, logicalDifferences = 0;
    for (var i = 0; i < 6000; i++) {
      final ratio = const [1.0, 1.25, 1.5, 2.0, 2.625, 3.5][random.nextInt(6)], isUnlimited = random.nextInt(4) == 0;
      final string = List.generate(1 + random.nextInt(14), (_) => words[random.nextInt(words.length)]).join(random.nextInt(9) == 0 ? '\n' : ' ');
      final writer = Writer()
        ..op(1, 1)
        ..op(2, 1)
        ..u8(1);
      final content = Writer()
        ..f32(11 + random.nextInt(240) / 10)
        ..u8(400 & 0xff)
        ..u8(400 >> 8)
        ..u8(0)
        ..u8(0)
        ..u8(1)
        ..i32(0)
        ..i32(random.nextInt(4))
        ..u8(random.nextInt(3))
        ..f32(random.nextInt(3) == 0 ? 0.37 : 0)
        ..f32(0)
        ..string(string);
      final bytes = content.body();
      final text = WireText.read(WireReader(bytes));
      final measured = text.layout(isUnlimited ? double.infinity : 30 + random.nextDouble() * 300);
      // Also check the logical height Swift sends, which can differ from the native paragraph height.
      final logicalHeight = (text.lines!.paragraphHeight(measured) * ratio - 0.001).ceil() / ratio;
      final logical = text.layout((measured.longestLine * ratio).ceil() / ratio + 0.01, height: logicalHeight);
      if (logical.numberOfLines != measured.numberOfLines || logical.didExceedMaxLines != measured.didExceedMaxLines) logicalDifferences++;
      logical.dispose();
      writer
        ..bytes(bytes)
        ..op(3, 1);
      for (final value in [0.0, 0.0, (measured.longestLine * ratio).ceil() / ratio, measured.height]) {
        writer.f32(value);
      }
      final painted = (Scene()..apply(writer.batch())).nodes[1]!.paragraph!;
      expect(painted.height, lessThan(measured.height + 0.01), reason: string);
      if (painted.height < measured.height - 0.01 || painted.didExceedMaxLines != measured.didExceedMaxLines) otherLines++;
    }
    // The part of a pixel that Swift adds can hold one more letter. Painting the measured paragraph itself ends that (gate 2).
    expect(otherLines, lessThan(6));
    expect(logicalDifferences, lessThan(6));
  });
}
