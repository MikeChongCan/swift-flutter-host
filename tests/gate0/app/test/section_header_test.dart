import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/gate.dart' show TestScene;
import 'package:swift_host/swift_host.dart';

void main() {
  final path = Platform.environment['GATE0_LIBRARY'];
  testWidgets('sidebar headers share one disclosure target and keep the custom button', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    final library = DynamicLibrary.open(path!);
    final native = NativeLibrary(library);
    expect(native.checkThreads(), 3);
    library.lookupFunction<Void Function(), void Function()>('gate0_setup')();
    final host = SwiftHost.attach(native, scene: TestScene.sectionHeader.index);
    addTearDown(host.close);
    addTearDown(tester.view.reset);
    tester.view
      ..devicePixelRatio = 3
      ..physicalSize = const Size(1206, 2622);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host)));

    Future<void> draw() async {
      host.frame();
      await tester.pump();
    }
    await draw();
    await draw();
    final nodes = host.scene.nodes.values;
    Rect bounds(SceneNode node) => MatrixUtils.transformRect(node.toScene, Offset.zero & node.frame.size);
    Rect text(String title) => bounds(nodes.singleWhere((node) => node.text?.string == title));
    bool shows(String title) => nodes.any((node) => node.text?.string == title);
    Future<void> tap(Offset point, String expected) async {
      await tester.tapAt(point);
      await draw();
      expect(shows(expected), isTrue, reason: 'tap at $point should show $expected');
    }

    final title = text('Done 2');
    final chevron = nodes.where((node) => node.kind == NodeKind.symbol).map(bounds).firstWhere(
      (rect) => (rect.center.dy - title.center.dy).abs() < 2,
    );
    final middle = Offset(220, title.center.dy);
    expect(title.right, lessThan(middle.dx));
    expect(chevron.left, greaterThan(middle.dx));
    await tap(title.center, 'Closed');
    await tap(middle, 'Open');
    await tap(chevron.center, 'Closed');

    Iterable<SemanticsNode> descendants(SemanticsNode node) sync* {
      yield node;
      for (final child in node.debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)) {
        yield* descendants(child);
      }
    }

    Iterable<SemanticsNode> spoken() => descendants(tester.getSemantics(find.byType(SwiftView)));
    SemanticsNode header(String name) {
      expect(spoken().map((n) => n.label), contains(name));
      final node = spoken().singleWhere((n) => n.label == name);
      final data = node.getSemanticsData();
      expect(node.label, name);
      expect(data.identifier, name == 'Waiting' ? 'waiting-header' : 'done-header');
      expect(data.flagsCollection.isHeader, isTrue);
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(node.rect.height, greaterThanOrEqualTo(44));
      expect(node.rect.width, closeTo(370, 1));
      return node;
    }

    final disclosure = header('Done 2');
    disclosure.owner!.performAction(disclosure.id, SemanticsAction.tap);
    await draw();
    expect(shows('Open'), isTrue);
    header('Done 2');
    expect(spoken().any((node) => node.label == 'Expand' || node.label == 'Collapse'), isFalse);

    await tap(Offset(middle.dx, title.center.dy - 21), 'Closed');
    await tap(Offset(middle.dx, title.center.dy + 21), 'Open');
    await tap(text('Pin').center, 'Pins 1');
    expect(shows('Visible'), isTrue);
    final custom = header('Waiting');
    final action = custom.getSemanticsData().customSemanticsActionIds!.single;
    expect(CustomSemanticsAction.getAction(action)!.label, 'Pin');
    custom.owner!.performAction(custom.id, SemanticsAction.customAction, action);
    await draw();
    expect(shows('Pins 2'), isTrue);
    expect(shows('Visible'), isTrue);
    final add = spoken().singleWhere((n) => n.getSemanticsData().identifier == 'add-action');
    expect(add.label, 'Add');
    expect(add.getSemanticsData().flagsCollection.isHeader, isFalse);
    add.owner!.performAction(add.id, SemanticsAction.tap);
    await draw();
    expect(shows('Visible'), isTrue);
    header('Done 3');
    final rebuilt = spoken().singleWhere((n) => n.getSemanticsData().identifier == 'done-header');
    rebuilt.owner!.performAction(rebuilt.id, SemanticsAction.tap);
    await draw();
    expect(shows('Closed'), isTrue);
    header('Done 3');
    await tap(text('Waiting').center, 'Hidden');
    expect(shows('Pins 2'), isTrue);
    expect(host.scene.reports, isEmpty);
    semantics.dispose();
  }, skip: path == null);
}
