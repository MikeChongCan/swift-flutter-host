import 'dart:convert';
import 'dart:typed_data';

/// Writes batches as Swift does.
class Writer {
  final _body = BytesBuilder();
  int _count = 0;
  void bytes(Uint8List value) => _body.add(value);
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

  /// What has been written, without a batch around it.
  Uint8List body() => _body.takeBytes();

  Uint8List batch({int major = 2, int minor = 0}) {
    final body = _body.takeBytes();
    final header = ByteData(24)
      ..setUint32(0, 0x31424653, Endian.little)
      ..setUint16(4, major, Endian.little)
      ..setUint16(6, minor, Endian.little)
      ..setInt32(8, 1, Endian.little)
      ..setUint32(16, 24 + body.length, Endian.little)
      ..setUint32(20, _count, Endian.little);
    _count = 0;
    return Uint8List.fromList([...header.buffer.asUint8List(), ...body]);
  }
}
