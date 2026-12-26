import 'dart:io';
import 'dart:math';

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart';
import 'package:swift_host/swift_host.dart';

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
    expect(() => Scene().apply(twoButtons(Writer())..[4] = 2), throwsFormatException);
    expect(() => Scene().apply(twoButtons(Writer())..[16] += 1), throwsFormatException);
    final writer = Writer()..op(3, 9);
    for (var i = 0; i < 4; i++) {
      writer.f32(0);
    }
    expect(() => Scene().apply(writer.batch()), throwsFormatException);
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
