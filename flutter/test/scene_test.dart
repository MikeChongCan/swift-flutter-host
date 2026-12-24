import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

/// Writes batches as Swift does.
class Writer {
  final _body = BytesBuilder();
  int _count = 0;
  void u8(int value) => _body.addByte(value);
  void i32(int value) => _body.add((ByteData(4)..setInt32(0, value, Endian.little)).buffer.asUint8List());
  void f32(double value) => _body.add((ByteData(4)..setFloat32(0, value, Endian.little)).buffer.asUint8List());
  void string(String value) {
    final bytes = utf8.encode(value);
    i32(bytes.length);
    _body.add(bytes);
  }

  void op(int code, int id) {
    _count++;
    u8(code);
    i32(id);
  }

  Uint8List batch({int major = 1}) {
    final body = _body.takeBytes();
    final header = ByteData(24)
      ..setUint32(0, 0x31424653, Endian.little)
      ..setUint16(4, major, Endian.little)
      ..setInt32(8, 1, Endian.little)
      ..setUint32(16, 24 + body.length, Endian.little)
      ..setUint32(20, _count, Endian.little);
    _count = 0;
    return Uint8List.fromList([...header.buffer.asUint8List(), ...body]);
  }
}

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

  test('another major version, a wrong length and an unknown node are errors', () {
    expect(() => Scene().apply(twoButtons(Writer())..[4] = 2), throwsFormatException);
    expect(() => Scene().apply(twoButtons(Writer())..[16] += 1), throwsFormatException);
    final writer = Writer()..op(3, 9);
    for (var i = 0; i < 4; i++) {
      writer.f32(0);
    }
    expect(() => Scene().apply(writer.batch()), throwsFormatException);
  });
}
