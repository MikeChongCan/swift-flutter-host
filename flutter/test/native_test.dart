import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

void main() {
  // This process has no Swift library, as one that was loaded before a hot restart lacks what is new.
  test('an older library without sf_prepare opens where that does nothing', () {
    NativeLibrary.prepare(DynamicLibrary.process(), isNeeded: false);
    if (!Platform.isWindows) NativeLibrary(DynamicLibrary.process());
  });

  test('where it is needed the error says what to do', () {
    expect(
      () => NativeLibrary.prepare(DynamicLibrary.process(), isNeeded: true),
      throwsA(isA<SwiftHostException>().having((error) => error.message, 'message', contains('start it again'))),
    );
  });
}
