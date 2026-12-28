import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  testWidgets('preview uses the registered texture, aspect fill and current rotation', (tester) async {
    const channel = MethodChannel('dev.swift_host/capture');
    final messenger = tester.binding.defaultBinaryMessenger;
    var turns = 1;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'geometry');
      expect(call.arguments, 17);
      return [1280, 960, turns];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final writer = Writer();
    writer
      ..node(1, 0x79, [10, 20, 200, 320], () { writer..i32(17)..u8(1); })
      ..children(0, [1]);
    final host = SwiftHost.attach(FakeLibrary(writer.batch(minor: 1)));
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
    await tester.pumpAndSettle();
    expect(tester.widget<Texture>(find.byType(Texture)).textureId, 17);
    expect(tester.widget<FittedBox>(find.byType(FittedBox)).fit, BoxFit.cover);
    expect(tester.getSize(find.byType(FittedBox)), const Size(200, 320));
    expect(tester.widget<RotatedBox>(find.byType(RotatedBox)).quarterTurns, 1);
    turns = 0;
    tester.binding.handleMetricsChanged();
    await tester.pumpAndSettle();
    expect(tester.widget<RotatedBox>(find.byType(RotatedBox)).quarterTurns, 0);
  });
}
