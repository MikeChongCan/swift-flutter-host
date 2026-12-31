import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/gate.dart' show TestScene;
import 'package:swift_host/swift_host.dart';

void main() {
  final path = Platform.environment['GATE0_LIBRARY'];
  testWidgets('a startup push reaches the Swift navigation stack after it appears', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    Future<void> push(String url) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.navigation.name,
        SystemChannels.navigation.codec.encodeMethodCall(MethodCall('pushRouteInformation', {'location': url})),
        (_) {},
      );
    }

    await push('gate-view://a');
    final library = DynamicLibrary.open(path!);
    final native = NativeLibrary(library);
    expect(native.checkThreads(), 3);
    library.lookupFunction<Void Function(), void Function()>('gate0_setup')();
    final host = SwiftHost.attach(native, scene: TestScene.restorationEntries.index);
    addTearDown(host.close);

    Future<void> verify(String page, int count) async {
      for (var index = 0; index < 4; ++index) {
        host.frame();
        await tester.pump();
      }
      final labels = host.scene.nodes.values.map((node) => node.text?.string);
      expect(labels, containsAll(['Start 0 0 home', 'Links $count', 'gate-view://$page', 'Page $page']));
    }

    await tester.pumpWidget(SwiftView(host));
    await verify('a', 1);
    await push('gate-view://b');
    await verify('b', 2);
    await tester.pumpWidget(SwiftView(host, key: const ValueKey('replacement')));
    await verify('b', 2);
  }, skip: path == null);
}
