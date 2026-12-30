import 'dart:ui' show Tristate;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

extension on Writer {
  void say(int id, {String? label, String? value, String? identifier, int grouping = 0, bool menu = false}) {
    op(8, id);
    u8(0);
    for (final part in [label, value, null, identifier]) {
      u8(part == null ? 0 : 1);
      if (part != null) string(part);
    }
    i32(0);
    i32(0);
    u8(0);
    u8(grouping);
    u8(0);
    f32(0);
    i32(menu ? 1 : 0);
    if (menu) {
      u8(4); // Show menu
      string('');
    }
  }

  void menu({bool combine = false}) {
    node(1, 13, [10, 20, 240, 44], () => u8(4));
    say(1, grouping: combine ? 3 : 0, menu: true);
    children(0, [1]);
  }

  void button(int id, double x, String title, {bool enabled = true, String? value}) {
    node(id, 4, [x, 0, 80, 44], () => u8(enabled ? 3 : 2));
    say(id, label: title, value: value, identifier: 'control-$id');
  }
}

Iterable<SemanticsNode> _nodes(SemanticsNode node) sync* {
  yield node;
  for (final child in node.debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)) {
    yield* _nodes(child);
  }
}

void main() {
  setUp(SwiftHostBinding.acceptTestBinding);
  late FakeLibrary library;
  Future<List<SemanticsNode>> show(WidgetTester tester, Writer writer) async {
    library = FakeLibrary(writer.batch());
    final host = SwiftHost.attach(library);
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));
    return _nodes(tester.getSemantics(find.byType(SwiftView))).where((node) => node.label.isNotEmpty).toList();
  }

  Writer panel({bool combine = false}) => Writer()
    ..menu(combine: combine)
    ..button(2, 0, 'Previous')
    ..node(3, 0, [80, 0, 80, 44], () {})
    ..button(4, 0, 'Play')
    ..button(5, 160, 'Next', enabled: false)
    ..children(3, [4])
    ..children(1, [2, 3, 5]);

  testWidgets('a context menu keeps independent buttons and their bounds', (tester) async {
    final nodes = await show(tester, panel());
    expect(nodes.map((node) => node.label), ['Previous', 'Play', 'Next']);
    final all = _nodes(tester.getSemantics(find.byType(SwiftView)));
    expect(all.where((n) => n.label.isEmpty && n.getSemanticsData().hasAction(SemanticsAction.longPress)), isEmpty);
    for (final (index, node) in nodes.indexed) {
      final id = [2, 4, 5][index], data = node.getSemanticsData();
      expect(data.identifier, 'control-$id');
      expect(data.flagsCollection.isButton, isTrue);
      expect(node.rect, Rect.fromLTWH(10.0 + index * 80.0, 20, 80, 44));
      if (id == 5) {
        expect(data.flagsCollection.isEnabled, Tristate.isFalse);
        expect(data.hasAction(SemanticsAction.tap), isFalse);
        expect(data.hasAction(SemanticsAction.longPress), isFalse);
        continue;
      }
      await tester.tapAt(node.rect.center);
      expect(library.events.last, 'primary $id');
      node.owner!.performAction(node.id, SemanticsAction.tap);
      expect(library.events.last, 'primary $id');
      node.owner!.performAction(node.id, SemanticsAction.longPress);
      expect(library.events.last, 'accessibilityAction 1 0.0');
    }
    expect(library.events.where((e) => e.startsWith('primary ')), ['primary 2', 'primary 2', 'primary 4', 'primary 4']);
  });

  testWidgets('an explicit combine still delegates to the first button', (tester) async {
    final node = (await show(tester, panel(combine: true))).single;
    expect(node.label, 'Previous, Play, Next');
    node.owner!.performAction(node.id, SemanticsAction.tap);
    expect(library.events.last, 'primary 2');
    final actions = node.getSemanticsData().customSemanticsActionIds!;
    expect(CustomSemanticsAction.getAction(actions.single)!.label, 'Play');
    node.owner!.performAction(node.id, SemanticsAction.customAction, actions.single);
    expect(library.events.last, 'primary 4');
  });

  testWidgets('a single named button keeps its title and opens its context menu', (tester) async {
    final writer = Writer()..menu();
    writer
      ..button(2, 0, 'Audio output', value: 'Headphones')
      ..node(3, 0, [0, 0, 32, 44], () {})
      ..say(3, label: 'Speaker', grouping: 1)
      ..node(4, 0, [32, 0, 48, 44], () {})
      ..say(4, label: 'Indicator', grouping: 1)
      ..children(2, [3, 4])
      ..children(1, [2]);
    final node = (await show(tester, writer)).single;
    final data = node.getSemanticsData();
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.identifier, 'control-2');
    expect((data.label, data.value), defaultTargetPlatform == TargetPlatform.android
        ? ('Audio output, Headphones', '')
        : ('Audio output', 'Headphones'));
    node.owner!.performAction(node.id, SemanticsAction.tap);
    expect(library.events.last, 'primary 2');
    node.owner!.performAction(node.id, SemanticsAction.longPress);
    expect(library.events.last, 'accessibilityAction 1 0.0');
  });

  testWidgets('a menu around a plain label still has one named stop', (tester) async {
    final writer = Writer()
      ..menu()
      ..node(2, 0, [0, 0, 140, 44], () {})
      ..say(2, label: 'Output', grouping: 1)
      ..children(1, [2]);
    final node = (await show(tester, writer)).single;
    expect(node.label, 'Output');
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
    node.owner!.performAction(node.id, SemanticsAction.longPress);
    expect(library.events.last, 'accessibilityAction 1 0.0');
  });
}
