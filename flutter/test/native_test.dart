import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

/// Writes the same numbers into each struct that it gets.
class _Library implements NativeLibrary {
  int next = 0;

  @override
  void Function(Pointer<PumpStats>) get readPumpStats => (stats) => stats.ref
    ..state = 1
    ..outstanding = 0
    ..posted = ++next
    ..answered = next
    ..failed = 0
    ..extra = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

  test('the counters are a copy, and reading them keeps no memory', () {
    final library = _Library(), first = library.pumpStats();
    library.pumpStats();
    expect(first.posted, 1);
    final before = ProcessInfo.currentRss;
    for (var i = 0; i < 2000000; i++) {
      library.pumpStats();
    }
    expect(ProcessInfo.currentRss - before, lessThan(50 << 20));
  });
}
