import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/gate.dart';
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
  testWidgets('a moving Swift progress row is quiet until the button label changes', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    addTearDown(gate.close);
    addTearDown(tester.view.reset);
    tester.view..devicePixelRatio = 3..physicalSize = const Size(1206, 2622);
    // Give Swift increasing frame times even on a fast test machine.
    await tester.pump(Duration(seconds: gate.native.monotonicTime().ceil() + 1));
    await tester.pumpWidget(const TestView());
    final opening = gate.show(TestScene.semanticsIdle);
    await tester.pump();
    await tester.pump();
    final host = await opening;
    const tick = Duration(microseconds: 16667);
    await tester.pump(tick);

    final scene = host.scene;
    final first = scene.spoken;
    final target = tester.getSemantics(find.byType(SwiftView));
    Iterable<SemanticsNode> button(SemanticsNode node) sync* {
      if (node.identifier == 'change-label') yield node;
      for (final child in node.debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)) {
        yield* button(child);
      }
    }
    final label = button(target).single;
    expect(label.label, 'Change label');
    final owner = label.owner!;
    var updates = 0;
    void count() => updates++;
    owner.addListener(count);
    final arcs = <Rect>{}, turns = <double>{};
    for (var i = 0; i < 60; i++) {
      await tester.pump(tick);
      arcs.add(scene.nodes.values.singleWhere((n) => n.shape?.stroke != null).shape!.path.getBounds());
      turns.add(scene.nodes.values.singleWhere((n) => n.kind == NodeKind.symbol).toScene.entry(0, 0));
    }
    expect(arcs.length, greaterThan(20));
    expect(turns.length, greaterThan(20));
    expect(updates, 0);
    expect(scene.spoken, same(first));
    owner.performAction(label.id, SemanticsAction.tap);
    await tester.pump(tick);
    expect(label.label, 'Updated');
    await tester.pump(tick);
    owner.removeListener(count);
    expect(updates, 1);
    expect(scene.reports, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android), skip: Platform.environment['GATE0_LIBRARY'] == null);
}
