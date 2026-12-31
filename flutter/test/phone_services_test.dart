import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);

  testWidgets('a push during startup survives both async setup and the first standalone mount', (tester) async {
    tester.platformDispatcher.defaultRouteNameTestValue = 'demo://initial';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    Future<void> push(String uri) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        SystemChannels.navigation.codec.encodeMethodCall(MethodCall('pushRouteInformation', {'location': uri})),
        (_) {},
      );
    }

    await push('demo://before?c=1#part');
    final library = FakeLibrary(null);
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await push('demo://after');
    await push('demo://after');
    await tester.pumpWidget(SwiftView(host));
    await tester.pump();
    expect(library.events.where((e) => e.startsWith('link ')), [
      'link demo://initial', 'link demo://before?c=1#part', 'link demo://after', 'link demo://after',
    ]);
    expect(library.linkOrigins, [1, 0, 0, 0]);
  });

  testWidgets('an embedded view leaves startup routes to the embedding', (tester) async {
    tester.platformDispatcher.defaultRouteNameTestValue = 'demo://initial';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    final library = FakeLibrary(null);
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    final route = RouteInformation(uri: Uri.parse('demo://during'));
    expect(await host.didPushRouteInformation(route), isFalse);
    await tester.pumpWidget(WidgetsApp(
      color: const Color(0xff123456),
      initialRoute: '/',
      onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => SwiftView(host)),
    ));
    await tester.pump();
    expect(await host.didPushRouteInformation(route), isFalse);
    expect(library.linkOrigins, isEmpty);
    expect(host.openURL(route.uri.toString()), isTrue);
    expect(library.linkOrigins, [0]);
  });

  testWidgets('links keep the full URI and ignore ordinary routes', (tester) async {
    final library = FakeLibrary(null);
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));
    expect(await host.didPushRouteInformation(RouteInformation(uri: Uri.parse('/settings'))), isFalse);
    final link = Uri.parse('demo://host/path?name=A%20B#frag');
    expect(await host.didPushRouteInformation(RouteInformation(uri: link)), isTrue);
    expect(library.events.where((e) => e.startsWith('link ')), ['link $link']);
  });

  testWidgets('hardware keys follow focus and keep the phases', (tester) async {
    final writer = Writer()
      ..node(1, 0, [0, 0, 100, 100], () {})
      ..op(0x9f, 1)
      ..u8(1)
      ..op(0xa0, 1)
      ..u8(1)
      ..children(0, [1]);
    final library = FakeLibrary(writer.batch(minor: 2));
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA, character: 'a');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
    expect(library.events.where((e) => e.startsWith('key ')), ['key 1 97.0 0.0 1.0 a', 'key 1 97.0 0.0 4.0 ']);
  });

  testWidgets('window commands get Control and its release without a focused view', (tester) async {
    final writer = Writer()
      ..op(0x9f, 0)
      ..u8(1);
    final library = FakeLibrary(writer.batch(minor: 2));
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(SwiftView(host));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyG, character: 'g');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyG);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(library.events.where((e) => e.startsWith('key ')), [
      'key 0 -1.0 8.0 1.0 ',
      'key 0 103.0 8.0 1.0 g',
      'key 0 103.0 8.0 4.0 ',
      'key 0 -1.0 0.0 4.0 ',
    ]);
  });
}
