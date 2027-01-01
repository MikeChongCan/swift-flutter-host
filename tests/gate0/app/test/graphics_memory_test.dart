import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/gate.dart';
import 'package:gate0/phone_probes.dart';
import 'package:swift_host/swift_host.dart';

class _Binding extends AutomatedTestWidgetsFlutterBinding {
  @override
  void drawFrame() {
    SwiftHostBinding.host?.frame();
    super.drawFrame();
    SwiftHostBinding.host?.frameSubmitted();
  }
}

void main() {
  _Binding();
  testWidgets('mem-after-blank holds the empty page before showing the same list', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    addTearDown(gate.close);
    await tester.pumpWidget(const TestView());
    final start = phoneProbes['mem-after-blank'];
    expect(start, isNotNull);
    var done = false;
    final run = start!().whenComplete(() => done = true);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done, isFalse);
    expect(gate.result.value, isEmpty);
    expect(gate.host.scene.scrolls, isEmpty);
    expect(gate.host.scene.nodes.values.any((n) => n.kind == NodeKind.color && n.frame.width > 0), isTrue);
    for (var i = 0; i < 80 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done, isTrue);
    await run;
    expect(gate.shows('Card 0'), isTrue);
    expect(gate.host.scene.scrolls.single.scrollOffset, Offset.zero);
    expect(gate.host.scene.profile!.liveBlurs, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android), skip: Platform.environment['GATE0_LIBRARY'] == null);

  for (final page in graphicsPages.entries) {
    testWidgets('${page.key} settles with the intended layers', (tester) async {
      SwiftHostBinding.acceptTestBinding();
      addTearDown(gate.close);
      addTearDown(tester.view.reset);
      const padding = FakeViewPadding(top: 100, bottom: 84);
      tester.view..devicePixelRatio = 3.5..physicalSize = const Size(1440, 2960)..viewPadding = padding..padding = padding;
      await tester.pump(Duration(seconds: gate.native.monotonicTime().ceil() + 1));
      await tester.pumpWidget(const TestView());
      const tick = Duration(microseconds: 16667);
      final opening = gate.show(page.value, profile: SceneProfile());
      await tester.pump(tick);
      await tester.pump(tick);
      final host = await opening;
      final results = <String, bool>{};
      final run = checkGraphicsPage(page.value, host, (step, ok, details) {
        results[step] = ok;
        printOnFailure('$step $ok $details');
      });
      for (var i = 0; i < 250 && results.isEmpty; i++) {
        await tester.pump(tick);
      }
      await run;
      expect(results, {'content': true, 'backdrop': true, 'layers': true, 'settled': true});
      final expected = switch (page.value) {
        TestScene.memoryMaterial || TestScene.memoryBottom || TestScene.memoryLiveSheet => 1,
        TestScene.memoryGlass => 2,
        TestScene.memoryCombined => 3,
        _ => 0,
      };
      expect(tester.layers.whereType<BackdropFilterLayer>(), hasLength(expected));
      final stats = host.scene.profile!;
      final paints = stats.recording.elapsedMicroseconds;
      await tester.pump(const Duration(seconds: 1));
      expect(stats.recording.elapsedMicroseconds, paints);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.android), skip: Platform.environment['GATE0_LIBRARY'] == null);
  }
}
