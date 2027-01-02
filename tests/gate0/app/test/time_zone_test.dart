import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/gate.dart' show TestScene;
import 'package:swift_host/swift_host.dart';

void main() {
  final path = Platform.environment['GATE0_LIBRARY'];
  testWidgets('zone view agrees with a fresh default formatter', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    final library = DynamicLibrary.open(path!);
    final native = NativeLibrary(library);
    expect(native.checkThreads(), 3);
    library.lookupFunction<Void Function(), void Function()>('gate0_setup')();
    final host = SwiftHost.attach(native, scene: TestScene.timeZones.index);
    addTearDown(host.close);
    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)),
    );
    host.frame();
    await tester.pump();
    final texts = host.scene.nodes.values.map((node) => node.text?.string ?? '');
    final line = texts.singleWhere((text) => text.startsWith('zone '));
    expect(line, contains(' OK '));
    final expected = Platform.environment['GATE_EXPECTED_ZONE'];
    if (expected != null) expect(line, startsWith('zone $expected OK '));
    final local = texts.singleWhere((text) => text.startsWith('Local '));
    final time = DateTime.parse(local.substring(6));
    expect(time.difference(DateTime.now()).abs(), lessThan(const Duration(seconds: 5)));
    if (expected == 'America/Edmonton') {
      expect(texts, contains('2027-01-15 12:00 UTC = 06:00 -0600'));
    }
  }, skip: path == null);
}
