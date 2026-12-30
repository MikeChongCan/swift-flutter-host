import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:flutter/services.dart' show MethodCall;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/gate.dart' show TestScene;
import 'package:swift_host/swift_host.dart';

void main() {
  final path = Platform.environment['GATE0_LIBRARY'];
  testWidgets('Flutter lifts a Swift selection, paints a preview and delivers an Android clip', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    final library = DynamicLibrary.open(path!);
    final native = NativeLibrary(library);
    expect(native.checkThreads(), 3);
    library.lookupFunction<Void Function(), void Function()>('gate0_setup')();
    final host = SwiftHost.attach(native, scene: TestScene.transfers.index);
    addTearDown(host.close);
    Future<void> frame() async {
      host.frame();
      await tester.pump();
    }
    Future<bool> send(String verb, Map<String, Object> fields) =>
        host.transfers.receive(MethodCall(verb, {'token': 'foreign', ...fields}));
    final pair = {
      'items': [
        {'mime': 'text/plain', 'text': 'First'},
        {'mime': 'text/plain', 'text': 'Second'},
      ],
    };
    expect(await send('share', pair), isTrue);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
    await frame();
    await frame();

    SceneNode? label(String text) => host.scene.nodes.values.where((n) => n.text?.string == text).firstOrNull;
    Offset center(String text) {
      final node = label(text)!;
      return MatrixUtils.transformPoint(node.toScene, node.frame.size.center(Offset.zero));
    }
    expect(label('Received 2 shared items'), isNotNull);
    final preview = await tester.startGesture(center('Drag this preview'));
    await tester.pump(const Duration(milliseconds: 550));
    await frame();
    expect(label('Lifted note'), isNotNull);
    expect(host.scene.nodes.values.where((n) => n.transferRoles & 4 != 0), hasLength(1));
    await preview.cancel();
    await frame();
    expect(label('Lifted note'), isNull);

    final finger = await tester.startGesture(center('Two'));
    await tester.pump(const Duration(milliseconds: 550));
    await finger.moveTo(center('Four'));
    await frame();
    expect(host.scene.localDrag.value?.$2, isNotNull);
    await finger.up();
    await frame();
    expect(label('One, Two, Four'), isNotNull);
    expect(label('One'), isNull);
    expect(label('Three'), isNotNull);
    expect(host.scene.localDrag.value, isNull);

    final point = center('Drop here') * host.scene.pixelRatio;
    final at = {'x': point.dx, 'y': point.dy};
    expect(await send('start', {'items': [{'mime': 'text/plain'}]}), isTrue);
    expect(await send('hover', at), isTrue);
    expect(await send('pending', at), isTrue);
    expect(await send('drop', {...pair, ...at}), isTrue);
    expect(await send('end', {'accepted': true}), isFalse);
    await frame();
    expect(label('Received 2'), isNotNull);
    expect(host.scene.reports, isEmpty);
  }, skip: path == null);
}
