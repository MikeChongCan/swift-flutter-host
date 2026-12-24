import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/text.dart';
import 'package:swift_host/swift_host.dart';

/// A text as Swift writes it (ByteWriter.text).
Uint8List _text(String string, {int lineLimit = 0}) {
  final bytes = BytesBuilder(), utf = utf8.encode(string);
  void f32(double value) => bytes.add((ByteData(4)..setFloat32(0, value, Endian.little)).buffer.asUint8List());
  void i32(int value) => bytes.add((ByteData(4)..setInt32(0, value, Endian.little)).buffer.asUint8List());
  f32(16);
  bytes.add([400 & 0xff, 400 >> 8, 0, 0, 0]);
  i32(0);
  i32(lineLimit);
  bytes.addByte(0);
  f32(0);
  f32(0);
  i32(utf.length);
  bytes.add(utf);
  return bytes.takeBytes();
}

List<double> _measure(Uint8List text, double width) {
  final memory = allocate<Uint8>(text.length), result = allocate<Float>(16);
  try {
    memory.asTypedList(text.length).setAll(0, text);
    expect(measureText(memory, text.length, width, result), 0);
    return [...result.asTypedList(4)];
  } finally {
    free(memory);
    free(result);
  }
}

void main() {
  testWidgets('a text has the same sizes when only its width changes', (_) async {
    for (final limit in [0, 1, 2]) {
      final text = _text('some words that need several lines', lineLimit: limit), other = _text('another text');
      const widths = [-1.0, 0.0, 90.0, 300.0, 40.0, -1.0];
      final fresh = [
        for (final width in widths)
          () {
            _measure(other, -1);
            return _measure(text, width);
          }(),
      ];
      _measure(other, -1);
      expect([for (final width in widths) _measure(text, width)], fresh, reason: 'line limit $limit');
      expect(fresh[2][1], limit == 1 ? fresh[0][1] : greaterThan(fresh[0][1]));
    }
  });
}
