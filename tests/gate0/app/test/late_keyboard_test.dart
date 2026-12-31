import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/gate.dart';
import 'package:gate0/late_keyboard.dart';
import 'package:swift_host/swift_host.dart';

void main() {
  testWidgets('initial and incoming links focus the actual Swift editor once each', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    const url = 'gate-view://late-keyboard';
    tester.platformDispatcher.defaultRouteNameTestValue = url;
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    addTearDown(gate.close);
    const channel = MethodChannel('gate0');
    final focused = <(String, int)>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      focused.add((call.method, call.arguments as int));
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> present() async {
      for (var i = 0; i < 4; i++) {
        gate.host.frame();
        await tester.pump();
      }
    }

    await tester.pumpWidget(const TestView());
    final start = lateKeyboard();
    await present();
    await start;
    expect(focused, [('keyboardFocus', 1)]);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(gate.host.focusedNode, gate.host.scene.fields.single.id);

    gate.press('End editing');
    await present();
    expect(gate.shows('Idle'), isTrue);
    expect(gate.host.focusedNode, isNull);
    expect(tester.testTextInput.isVisible, isFalse);
    await messenger.handlePlatformMessage(
      SystemChannels.navigation.name,
      SystemChannels.navigation.codec.encodeMethodCall(const MethodCall('pushRouteInformation', {'location': url})),
      (_) {},
    );
    await present();
    expect(focused, [('keyboardFocus', 1), ('keyboardFocus', 2)]);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(gate.host.scene.reports, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android), skip: Platform.environment['GATE0_LIBRARY'] == null);
}
