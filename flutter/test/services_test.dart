import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'fake_library.dart';
import 'writer.dart';

void main() {
  late FakeLibrary library;
  late SwiftHost host;
  late List<Object?> haptics, spoken;

  /// A batch with services comes with the answer to any call.
  Future<void> send(WidgetTester tester, void Function(Writer) write) async {
    final writer = Writer();
    write(writer);
    library.batch(writer.batch());
    host.drain();
    await tester.pump();
  }

  void haptic(Writer writer, int kind) => writer
    ..op(10, 0)
    ..u8(0)
    ..u8(kind);

  setUp(() {
    SwiftHostBinding.acceptTestBinding();
    haptics = [];
    spoken = [];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments);
      return null;
    });
    messenger.setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (message) async {
      spoken.add(message);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, null);
    });
    library = FakeLibrary(Writer().batch());
    host = SwiftHost.attach(library);
    addTearDown(host.close);
  });

  testWidgets('haptics play in the order of the list in Swift, each once', (tester) async {
    await send(tester, (writer) => [for (var kind = 0; kind < 7; kind++) kind].forEach((kind) => haptic(writer, kind)));
    expect(haptics, [
      for (final name in ['lightImpact', 'mediumImpact', 'heavyImpact', 'selectionClick', 'successNotification', 'warningNotification', 'errorNotification'])
        'HapticFeedbackType.$name',
    ]);
    host.drain();
    await tester.pump();
    expect(haptics.length, 7);
    expect(host.scene.reports, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a replacement in a listener discards the old batch of platform requests', (tester) async {
    late SwiftHost replacement;
    host.addListener(() {
      replacement = SwiftHost.attach(library);
      addTearDown(replacement.close);
    });
    await send(tester, (writer) {
      haptic(writer, 0);
      writer
        ..op(10, 0)
        ..u8(1)
        ..string('Old page');
    });
    expect(SwiftHostBinding.host, same(replacement));
    expect(haptics, isEmpty);
    expect(spoken, isEmpty);
    final fresh = Writer();
    haptic(fresh, 1);
    library.batch(fresh.batch());
    replacement.drain();
    await tester.pump();
    expect(haptics, ['HapticFeedbackType.mediumImpact']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Windows has no haptics: that is reported once', (tester) async {
    await send(tester, (writer) {
      haptic(writer, 0);
      haptic(writer, 1);
    });
    await send(tester, (writer) => haptic(writer, 0));
    expect(haptics, isEmpty);
    expect(host.scene.reports, ['sensoryFeedback']);
    expect(library.logs, ['unsupported sensoryFeedback on windows']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a screen reader gets the announcement', (tester) async {
    await send(tester, (writer) => writer
      ..op(10, 0)
      ..u8(1)
      ..string('h\u{E9}llo'));
    expect(spoken.single, {
      'type': 'announce',
      'data': {'viewId': tester.view.viewId, 'message': 'h\u{E9}llo', 'textDirection': TextDirection.ltr.index},
    });
    expect(host.scene.reports, isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('a platform that fails is written to the log', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async => throw PlatformException(code: 'no'));
    await send(tester, (writer) => haptic(writer, 0));
    expect(library.logs.single, startsWith('error: sensoryFeedback: PlatformException'));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
